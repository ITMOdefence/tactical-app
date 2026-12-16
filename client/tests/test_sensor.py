"""Integration with real locationserv. Run in an isolated Linux test environment."""
import argparse
import os
from pathlib import Path
import subprocess
import socket
import tempfile
import time
import select

def nmea(payload):
    checksum = 0
    for byte in payload.encode('ascii'):
        checksum ^= byte
    return (f'${payload}*{checksum:02X}\r\n').encode('ascii')

def run(vm, module, correction):
    with tempfile.TemporaryDirectory() as tmp, socket.create_connection(('127.0.0.1', 9000)) as gps:
        fifo = Path(tmp) / 'stdout'
        os.mkfifo(fifo)
        fd = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        try:
            proc = subprocess.Popen([vm, '--app-id', 'geo-probe', '--data-root', tmp, '--assets-root', tmp,
                                     '--stdout-path', str(fifo), str(module)])
            start = time.monotonic()
            output = b''
            while proc.poll() is None and time.monotonic() - start < 15:
                elapsed = time.monotonic() - start
                if elapsed < 2 or elapsed > 5.7:
                    heading = 0 if elapsed < 1 else 90
                    gps.sendall(nmea('GPGGA,123519,5956.317800,N,03018.847800,E,1,08,0.9,25.0,M,0.0,M,,')
                                + nmea(f'PMAG,100,200,1500,{heading}.00'))
                if select.select([fd], [], [], .12)[0]:
                    output += os.read(fd, 65536)
            if proc.poll() is None:
                proc.kill()
            assert proc.wait() == 0, output
            while select.select([fd], [], [], 0)[0]:
                output += os.read(fd, 65536)
        finally:
            os.close(fd)
    rows = output.decode().splitlines()
    print(rows)
    assert rows[-1] == 'TIMER STOP' and len(rows) == 29
    index = -1
    def expected_fix(angle):
        heading = 'NO_HEADING' if correction is None else str((angle + correction) % 36000)
        return '59938630 30314130 ' + heading
    for expected in [expected_fix(0), expected_fix(9000), 'NO_FIX NO_HEADING', expected_fix(9000)]:
        index = rows.index(expected, index + 1)

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vm', required=True)
    parser.add_argument('--module', default=Path(__file__).resolve().parents[1] / 'build/sensor.albc')
    parser.add_argument('--correction', type=int, default=0)
    parser.add_argument('--unknown-reference', action='store_true')
    args = parser.parse_args()
    run(args.vm, args.module, None if args.unknown_reference else args.correction)
