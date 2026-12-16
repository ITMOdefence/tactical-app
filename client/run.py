"""Client Linux launcher: provide GVM's FIFO output and forward termination signals."""
import argparse
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vm', required=True)
    parser.add_argument('--module', type=Path, default=Path(__file__).parent/'build/client.albc')
    parser.add_argument('--data-root', type=Path, required=True)
    parser.add_argument('--assets-root', type=Path, default=Path(__file__).parent/'build/assets')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='gm1-output-') as tmp:
        fifo = Path(tmp)/'output'
        os.mkfifo(fifo, 0o600)
        reader = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        process = None
        def terminate(signum, frame):
            if process and process.poll() is None:
                process.send_signal(signum)
        old = {sig: signal.signal(sig, terminate) for sig in (signal.SIGTERM,signal.SIGINT)}
        ready = False
        buffered = b''
        try:
            process = subprocess.Popen([args.vm,'--app-id','tactical-client',
                '--data-root',str(args.data_root.resolve()),'--assets-root',str(args.assets_root.resolve()),
                '--stdout-path',str(fifo),str(args.module.resolve())])
            while True:
                if select.select([reader],[],[],.1)[0]:
                    chunk = os.read(reader,65536)
                    sys.stdout.buffer.write(chunk); sys.stdout.buffer.flush()
                    buffered = (buffered+chunk)[-4096:]
                    if b'GM1 CLIENT READY\n' in buffered:
                        ready = True
                if process.poll() is not None:
                    return process.returncode if process.returncode else (0 if ready else 1)
        finally:
            if process and process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill(); process.wait()
            os.close(reader)
            for sig, handler in old.items():
                signal.signal(sig,handler)

if __name__ == '__main__':
    raise SystemExit(main())
