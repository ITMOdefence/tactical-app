"""Boot the native test kit with simulated true-north PMAG. Use a disposable disk."""
import argparse
import json
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time

def packet(payload):
    checksum = 0
    for byte in payload.encode():
        checksum ^= byte
    return ('$' + payload + f'*{checksum:02X}\r\n').encode()

def boot(root, output, disk, restore):
    name = 'restart' if restore else 'first'
    serial = output / (name + '.log')
    serial.write_text('')
    cmd = ['qemu-system-x86_64', '-machine', 'q35', '-cpu', 'max', '-smp', '2', '-m', '1024',
           '-no-reboot', '-kernel', str(root/'bzImage'), '-initrd', str(root/'punos-initramfs.cpio.gz'),
           '-append', 'console=ttyS0,115200 rdinit=/init panic=-1 ip=10.0.2.15::10.0.2.2:255.255.255.0::eth0:off random.trust_cpu=on punos.data=/dev/vda video=Virtual-1:1280x800@60',
           '-drive', f'file={disk},format=raw,if=virtio', '-device', 'qemu-xhci', '-device', 'usb-tablet',
           '-device', 'usb-kbd', '-device', 'usb-mouse', '-vga', 'virtio', '-display', 'none',
           '-serial', 'file:' + str(serial), '-nic', 'user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:19000-:9000',
           '-qmp', 'stdio']
    vm = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    def qmp(command, **args):
        vm.stdin.write(json.dumps(dict(execute=command, arguments=args)) + '\n')
        vm.stdin.flush()
        while True:
            result = json.loads(vm.stdout.readline())
            if 'error' in result:
                raise RuntimeError(result)
            if 'return' in result:
                return
    def click(x, y):
        qmp('input-send-event', events=[dict(type='abs', data=dict(axis=a, value=round(v*32767/size)))
                                        for a,v,size in [('x',x,1280),('y',y,800)]])
        time.sleep(.15)
        for down in (True, False):
            qmp('input-send-event', events=[dict(type='btn',data=dict(down=down,button='left'))])
            time.sleep(.2)
    def key(code):
        qmp('send-key', keys=[dict(type='qcode', data=code)], **{'hold-time':55})
        time.sleep(.17)
    def enter(x, y, value):
        click(x,y)
        for ch in value:
            key({'.':'dot', ',':'comma', '-':'minus'}.get(ch,ch))
    def shot(label, delay=1.5):
        time.sleep(delay)
        qmp('screendump', filename=str(output/(label+'.png')), format='png')
        # Check actual scanout in addition to saving PNGs for visual review.
        ppm = disk.parent / 'frame.ppm'
        qmp('screendump', filename=str(ppm), format='ppm')
        data = ppm.read_bytes().split(b'\n', 3)[-1]
        assert len(data) == 1280 * 800 * 3
        def rgb(x, y):
            offset = 3 * (1280 * y + x)
            return data[offset:offset+3].hex()
        centre_x, centre_y = 867, 456
        assert (rgb(centre_x, centre_y) == '1767de') == (label != 'waiting'), label
        if label in ('manual-north', 'manual-east', 'gnss-east', 'stale', 'recovered'):
            assert (rgb(centre_x, centre_y - 17) == '1767de') == (label == 'manual-north'), label
            assert (rgb(centre_x + 17, centre_y) == '1767de') == (label in ('manual-east', 'gnss-east')), label
        print(label, flush=True)
    try:
        qmp('qmp_capabilities')
        deadline = time.monotonic() + 80
        while 'application window active' not in serial.read_text(errors='replace'):
            assert time.monotonic() < deadline and vm.poll() is None, serial.read_text()[-500:]
            time.sleep(.4)
        time.sleep(.6)
        click(120, 238)
        time.sleep(2)
        if not restore:
            enter(120, 300, 'geo')
            click(300, 300)
            time.sleep(2)
        enter(750, 50, '59,938630')
        enter(940, 50, '30.314130')
        click(1170, 50)
        shot('restored' if restore else 'manual')
        if not restore:
            for scale in (2, 5, 1):
                click(560, 94)
                shot(f'zoom-{scale}')
            click(555, 50)
            shot('waiting')
            click(555, 50)
            with socket.create_connection(('127.0.0.1', 19000)) as sock:
                fix = packet('GPGGA,123519,5956.317800,N,03018.847800,E,1,08,0.9,25.0,M,0.0,M,,')
                def send_fix(heading=None):
                    data = fix
                    if heading is not None:
                        data += packet(f'PMAG,100,200,1500,{heading}.00')
                    for _ in range(7):
                        sock.sendall(data)
                        time.sleep(.4)

                send_fix(0)
                shot('manual-north', .05)
                send_fix(90)
                shot('manual-east', .05)
                click(555, 50)
                send_fix(90)
                shot('gnss-east', .05)
                shot('stale', 5)
                send_fix()
                shot('recovered', .1)
            click(555, 50)
            shot('back-manual')
        key('f12')
        assert vm.wait(timeout=30)==0
        assert 'data volume unmounted' in serial.read_text()
    finally:
        if vm.poll() is None:
            vm.terminate()
            vm.wait(timeout=10)

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('kit',type=Path)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        disk = Path(tmp)/'test.img'
        shutil.copyfile(args.kit/'punos-data.img',disk)
        for restore in (False,True):
            boot(args.kit,args.output,disk,restore)
