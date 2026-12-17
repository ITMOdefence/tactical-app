"""Development viewer for real GVM/PUNos services, not an implementation of GM2.

Only input injection and software-framebuffer export are lab adapters. Client
bytecode, uilib, window policy, compositor, TCP backend and database are real.
"""
import io
import json
import os
from pathlib import Path
import secrets
import signal
import socket
import struct
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = Path('/opt/tactical')
RUN = Path('/run/punos')
WIDTH, HEIGHT = 720, 800


def frame(kind, payload):
    return struct.pack('<II', len(payload), kind) + payload


def read_exact(conn, length):
    data = b''
    while len(data) < length:
        part = conn.recv(length - len(data))
        if not part:
            raise EOFError
        data += part
    return data


def receive(conn):
    length, kind = struct.unpack('<II', read_exact(conn, 8))
    if length > 1048576:
        raise ValueError('IPC frame too large')
    return kind, read_exact(conn, length)


class Lab:
    def __init__(self):
        self.children = []
        self.client = None
        self.window = 0
        self.window_client = None
        self.serial = 0
        self.send_lock = threading.Lock()
        self.input_lock = threading.Lock()
        self.shell_lock = threading.Lock()
        self.shell = None
        self.request = 10
        self.token = secrets.token_hex(32)
        self.log = ROOT / 'client.log'
        self.logfiles = []

    def spawn(self, args, name):
        output = (ROOT / (name + '.log')).open('ab', buffering=0)
        self.logfiles.append(output)
        child = subprocess.Popen([str(x) for x in args], stdout=output, stderr=output,
                                 start_new_session=True)
        self.children.append(child)
        return child

    def wait_socket(self, path, process):
        for _ in range(300):
            if process.poll() is not None:
                raise RuntimeError(f'{path} service exited: {process.returncode}')
            if Path(path).exists():
                return
            time.sleep(.1)
        raise TimeoutError(path)

    def activate(self, window):
        # Use the real windowserv shell authorization rather than changing policy.
        try:
            with self.shell_lock:
                if self.shell is None:
                    self.shell = socket.socket(socket.AF_UNIX)
                    self.shell.settimeout(3)
                    self.shell.connect(str(RUN / 'windowserv-real.sock'))
                    self.shell.sendall(frame(24, struct.pack('<HQ', 1, 1) + bytes.fromhex(self.token)))
                    kind, body = receive(self.shell)
                    if kind != 25 or struct.unpack_from('<I', body)[0]:
                        raise RuntimeError('Shell bind failed')
                self.request += 1
                self.shell.sendall(frame(27, struct.pack('<HQQ', 1, self.request, window)))
                kind, body = receive(self.shell)
                if kind != 14 or struct.unpack_from('<I', body)[0]:
                    raise RuntimeError('Shell activation failed')
        except (OSError, EOFError, ValueError, RuntimeError) as error:
            print('Activation:', error, flush=True)
            if self.shell:
                self.shell.close()
            self.shell = None

    def proxy_connection(self, client):
        server = socket.socket(socket.AF_UNIX)
        try:
            server.connect(str(RUN / 'windowserv-real.sock'))
        except OSError:
            client.close()
            return

        def requests():
            try:
                while True:
                    kind, body = receive(client)
                    server.sendall(frame(kind, body))
                    if kind == 5 and len(body) == 18:  # show -> activate once it has been processed
                        window = struct.unpack_from('<Q', body, 10)[0]
                        def delayed_activate():
                            time.sleep(.15)
                            self.activate(window)
                        threading.Thread(target=delayed_activate, daemon=True).start()
            except (OSError, EOFError, ValueError):
                try:
                    server.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass

        threading.Thread(target=requests, daemon=True).start()
        try:
            while True:
                kind, body = receive(server)
                with self.send_lock:
                    if kind == 2 and len(body) == 20 and struct.unpack_from('<I', body)[0] == 0:
                        self.window = struct.unpack_from('<Q', body, 12)[0]
                        self.window_client = client
                    client.sendall(frame(kind, body))
        except (OSError, EOFError, ValueError):
            pass
        finally:
            with self.send_lock:
                if self.window_client is client:
                    self.window_client = None
                    self.window = 0
            client.close()
            server.close()

    def proxy(self):
        path = RUN / 'windowserv.sock'
        path.unlink(missing_ok=True)
        listener = socket.socket(socket.AF_UNIX)
        listener.bind(str(path))
        listener.listen(8)
        while True:
            client, _ = listener.accept()
            threading.Thread(target=self.proxy_connection, args=(client,), daemon=True).start()

    def emit(self, kind, tail):
        with self.send_lock:
            if not self.window_client or not self.window:
                raise ValueError('Client window is not ready')
            self.serial += 1
            body = struct.pack('<QQQ', self.window, self.serial, int(time.time() * 1000)) + tail
            self.window_client.sendall(frame(kind, body))

    def click(self, x, y):
        if not 0 <= x < WIDTH or not 0 <= y < HEIGHT:
            raise ValueError('Outside viewport')
        for phase in (2, 3):
            self.emit(19, struct.pack('<IBIIii', 1, phase, 1 if phase == 2 else 0, 0, x * 256, y * 256))

    russian_letters = 'йцукенгшщзхъфывапролджэёячсмитьбю'
    russian_keys = "qwertyuiop[]asdfghjkl;'`zxcvbnm,."

    def key_event(self, code, mods):
        for phase in (1, 2):
            self.emit(20, struct.pack('<IBI', code, phase, mods))

    def key(self, key):
        normal = "1234567890-=qwertyuiop[]asdfghjkl;'`\\zxcvbnm,./"
        shifted = '!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:"~|ZXCVBNM<>?'
        codes = [2,3,4,5,6,7,8,9,10,11,12,13,16,17,18,19,20,21,22,23,24,25,26,27,
                 30,31,32,33,34,35,36,37,38,39,40,41,43,44,45,46,47,48,49,50,51,52,53]
        mods = 0
        if key == 'Backspace':
            code = 14
        elif key == ' ':
            code = 57
        elif len(key) == 1 and key.lower() in self.russian_letters:
            latin_key = self.russian_keys[self.russian_letters.index(key.lower())]
            self.key_event(57, 2)  # GUI_MODIFIER_CONTROL switches the GVM layout.
            self.key_event(codes[normal.index(latin_key)], int(key.isupper()))
            self.key_event(57, 2)
            return
        elif len(key) == 1 and key in normal:
            code = codes[normal.index(key)]
        elif len(key) == 1 and key in shifted:
            code = codes[shifted.index(key)]
            mods = 1  # GUI_MODIFIER_SHIFT
        else:
            raise ValueError('Символ не поддерживается')
        self.key_event(code, mods)

    def enter_text(self, text):
        if len(text) > 400 or any(not 32 <= ord(c) <= 126 and c.lower() not in self.russian_letters for c in text):
            raise ValueError('Введите до 400 символов на русской или латинской раскладке')
        for _ in range(512):
            self.key('Backspace')
        for char in text:
            self.key(char)

    def restart(self):
        if self.client and self.client.poll() is None:
            os.killpg(self.client.pid, signal.SIGTERM)
            try:
                self.client.wait(timeout=5)
            except subprocess.TimeoutExpired:
                os.killpg(self.client.pid, signal.SIGKILL)
                self.client.wait()
        self.client = self.spawn(['python3', ROOT / 'app/client/run.py', '--vm', ROOT / 'GVM/build/gon-on-vm',
                                  '--data-root', ROOT / 'data'], 'client')

    def start(self):
        RUN.mkdir(exist_ok=True, parents=True)
        services = ROOT / 'PUNos/System/SystemServices'
        display = self.spawn([services / 'displayserv/build/displayserv', '--presenter-token=' + self.token], 'display')
        self.wait_socket(RUN / 'displayserv.sock', display)
        compositor = self.spawn([services / 'compositorserv/build/compositorserv',
                                 '--presenter-token=' + self.token, '--controller-token=' + self.token], 'compositor')
        self.wait_socket(RUN / 'compositorserv.sock', compositor)
        window = self.spawn([services / 'windowserv/build/windowserv', '--endpoint=' + str(RUN / 'windowserv-real.sock'),
                             '--shell-token=' + self.token, '--controller-token=' + self.token,
                             '--width=720', '--height=800'], 'window')
        self.wait_socket(RUN / 'windowserv-real.sock', window)
        threading.Thread(target=self.proxy, daemon=True).start()
        for _ in range(100):
            if (RUN / 'windowserv.sock').exists():
                break
            time.sleep(.1)
        self.spawn(['python3', ROOT / 'app/server/run.py', '--vm', ROOT / 'GVM/build/gon-on-vm',
                    '--data-root', ROOT / 'data'], 'server')
        for _ in range(100):
            try:
                with socket.create_connection(('127.0.0.1', 5000), timeout=.2):
                    break
            except OSError:
                time.sleep(.1)
        else:
            raise RuntimeError('Backend did not start; see server.log')
        self.restart()

    def stop(self):
        for child in reversed(self.children):
            if child.poll() is None:
                try:
                    os.killpg(child.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        for output in self.logfiles:
            output.close()


class Handler(BaseHTTPRequestHandler):
    lab = None

    def reply(self, body, content_type='text/plain; charset=utf-8', status=200):
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        try:
            if self.path == '/':
                self.reply(Path(__file__).with_name('viewer.html').read_bytes(), 'text/html; charset=utf-8')
            elif self.path.startswith('/frame.png'):
                from PIL import Image
                raw = (RUN / 'tactical-frame.raw').read_bytes()
                if len(raw) != WIDTH * HEIGHT * 4:
                    raise FileNotFoundError
                image = Image.frombytes('RGB', (WIDTH, HEIGHT), raw, 'raw', 'BGRX')
                out = io.BytesIO()
                image.save(out, format='PNG')
                self.reply(out.getvalue(), 'image/png')
            elif self.path == '/status':
                log = self.lab.log.read_text(errors='replace')[-3000:] if self.lab.log.exists() else ''
                self.reply(json.dumps({'window': self.lab.window, 'log': log}).encode(), 'application/json')
            else:
                self.reply(b'Not found', status=404)
        except FileNotFoundError:
            self.reply(b'Waiting for first frame', status=503)

    def do_POST(self):
        # Reject browser requests from unrelated origins; host forwarding is loopback-only.
        if self.headers.get('Origin') not in (None, 'http://127.0.0.1:18080', 'http://localhost:18080'):
            self.reply(b'Origin denied', status=403)
            return
        try:
            if self.path == '/restart':
                with self.lab.input_lock:
                    self.lab.restart()
            elif self.path == '/input':
                length = int(self.headers.get('Content-Length', 0))
                if not 0 < length <= 4096:
                    raise ValueError('Invalid input size')
                message = json.loads(self.rfile.read(length))
                with self.lab.input_lock:
                    if message['kind'] == 'click':
                        self.lab.click(int(message['x']), int(message['y']))
                    elif message['kind'] == 'text':
                        self.lab.enter_text(message['text'])
                    elif message['kind'] == 'key':
                        self.lab.key(message['key'])
                    else:
                        raise ValueError('Unknown input')
            else:
                self.reply(b'Not found', status=404)
                return
            self.reply(b'OK')
        except (ValueError, KeyError, TypeError, OSError) as error:
            self.reply(str(error).encode(), status=400)

    def log_message(self, *_):
        pass


def main():
    lab = Lab()
    Handler.lab = lab
    def terminate(*_):
        raise SystemExit
    signal.signal(signal.SIGTERM, terminate)
    try:
        lab.start()
        print('Tactical viewer ready on port 8080', flush=True)
        ThreadingHTTPServer(('0.0.0.0', 8080), Handler).serve_forever()
    finally:
        lab.stop()


if __name__ == '__main__':
    main()
