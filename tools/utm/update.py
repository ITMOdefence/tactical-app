"""Compile and replace client bytecode in an already prepared local UTM VM."""
import argparse
import os
from pathlib import Path
import subprocess
import sys


def main():
    root = Path(__file__).resolve().parents[2]
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--kit', type=Path, default=root / 'runtime/utm')
    p.add_argument('--compiler', default=os.environ.get('APPLANGC'))
    args = p.parse_args()
    if not args.compiler:
        p.error('Set APPLANGC or pass --compiler')
    key = args.kit.resolve() / 'vm-key'
    known = args.kit.resolve() / 'known_hosts'
    if not key.is_file() or not known.is_file():
        p.error('First connect with SSH.command in the prepared kit')
    subprocess.run([sys.executable, str(root / 'client/build.py'), '--compiler', args.compiler], check=True)
    options = ['-i', str(key), '-o', 'UserKnownHostsFile=' + str(known), '-o', 'StrictHostKeyChecking=yes']
    subprocess.run(['scp', *options, '-P', '12222', str(root / 'client/build/client.albc'),
                    'tactical@127.0.0.1:client-update.albc'], check=True)
    ssh = ['ssh', *options, '-p', '12222', 'tactical@127.0.0.1']
    subprocess.run([*ssh, 'sudo install -m 0644 /home/tactical/client-update.albc /opt/tactical/app/client/build/client.albc'], check=True)
    subprocess.run([*ssh, 'sudo systemctl restart tactical-lab'], check=True)
    print('Client updated. Refresh http://127.0.0.1:18080; journal and database retained.')


if __name__ == '__main__':
    main()
