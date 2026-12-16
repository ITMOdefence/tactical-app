"""Capture the native PUNos diagnostic UART exported by UTM on localhost."""
import argparse
from pathlib import Path
import socket
import time

p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--output',type=Path,required=True)
p.add_argument('--seconds',type=int,default=600)
a=p.parse_args()
a.output.parent.mkdir(parents=True,exist_ok=True)
deadline=time.monotonic()+a.seconds
connection=None
while time.monotonic()<deadline:
    try:
        connection=socket.create_connection(('127.0.0.1',12345),timeout=1)
        break
    except OSError:
        time.sleep(.2)
if connection is None:raise SystemExit('PUNos UART did not become available')
connection.settimeout(1)
with connection,a.output.open('ab',buffering=0) as output:
    while time.monotonic()<deadline:
        try:data=connection.recv(65536)
        except socket.timeout:continue
        if not data:break
        output.write(data)
print('UART capture saved:',a.output)
