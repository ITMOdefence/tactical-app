"""Build a separate UTM lab bundle from a verified Debian cloud disk and pinned sources."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import plistlib
import secrets
import struct
import shutil
import subprocess
import tarfile
import uuid

DEBIAN_SHA512 = '8798aa4d5fcda63ffe818fd6bc3b8ee5d8837fe2a7346bebc3bf21fc7ee3935094417e649bb08a5678fb9303b30b2bf18d147da56c2447563f2a21471c5a6adf'


def verify_seed(path):
    # Linux may use the primary ISO9660 names instead of Joliet. Check those names too.
    with path.open('rb') as image:
        image.seek(16 * 2048)
        descriptor = image.read(2048)
        if descriptor[:7] != b'\x01CD001\x01':
            raise ValueError('Missing primary ISO descriptor')
        block = struct.unpack_from('<I', descriptor, 158)[0]
        length = struct.unpack_from('<I', descriptor, 166)[0]
        image.seek(block * 2048)
        directory = image.read(length)
    names = set()
    at = 0
    while at < len(directory):
        size = directory[at]
        if not size:
            at = ((at // 2048) + 1) * 2048
            continue
        record = directory[at:at + size]
        names.add(record[33:33 + record[32]].split(b';')[0])
        at += size
    if not {b'META-DATA', b'USER-DATA', b'PAYLOAD.TGZ'} <= names:
        raise ValueError('Seed names are incompatible with Linux ISO9660 mounting')


def source_filter(info):
    parts = Path(info.name).parts
    if '__pycache__' in parts or 'build' in parts:
        return None
    return info


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--disk', type=Path, required=True)
    p.add_argument('--punos', type=Path, required=True)
    p.add_argument('--deathboobs', type=Path, required=True)
    p.add_argument('--gvm', type=Path, required=True)
    p.add_argument('--template', type=Path, required=True, help='Read-only UTM config schema template')
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--ssh-key', type=Path, help='Reuse the key for an existing dedicated lab')
    p.add_argument('--instance-id', help='Preserve cloud-init identity when updating a lab seed')
    args = p.parse_args()
    root = Path(__file__).resolve().parents[2]
    output = args.output.resolve()
    if output.exists():
        p.error('Choose a new --output directory; existing VMs are never overwritten')
    with args.disk.open('rb') as disk_file:
        disk_hash = hashlib.file_digest(disk_file, 'sha512').hexdigest()
    if disk_hash != DEBIAN_SHA512:
        p.error('Debian disk SHA512 mismatch')
    locks = json.loads((root / 'docs/components.lock.json').read_text())
    for key, path in [('PUNos', args.punos), ('DeathBoobs', args.deathboobs)]:
        sha = subprocess.check_output(['git', '-C', str(path), 'rev-parse', 'HEAD'], text=True).strip()
        if sha != locks[key]['commit']:
            p.error(f'{key} revision mismatch')
    for module in ['client', 'server']:
        if not (root / module / 'build' / (module + '.albc')).is_file():
            p.error(f'Compile {module} first')
    output.mkdir(parents=True)
    bundle = output / 'Tactical Lab.utm'
    data = bundle / 'Data'
    data.mkdir(parents=True)
    shutil.copyfile(args.disk, data / 'debian.qcow2')
    seed = output / 'seed'
    seed.mkdir()
    # Private SSH key belongs only to this generated development VM.
    if args.ssh_key:
        shutil.copyfile(args.ssh_key, output / 'vm-key')
        shutil.copyfile(str(args.ssh_key) + '.pub', output / 'vm-key.pub')
        (output / 'vm-key').chmod(0o600)
    else:
        subprocess.run(['ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-f', str(output / 'vm-key')], check=True)
    public_key = (output / 'vm-key.pub').read_text().strip()
    with tarfile.open(seed / 'payload.tgz', 'w:gz') as archive:
        archive.add(args.punos, arcname='PUNos', filter=source_filter)
        archive.add(args.deathboobs, arcname='DeathBoobs', filter=source_filter)
        archive.add(args.gvm, arcname='GVM', filter=source_filter)
        for name in ['client', 'server', 'docs', 'tools']:
            archive.add(root / name, arcname='app/' + name, filter=source_filter)
        # Compiled artifacts are intentionally included after the source filter.
        for module in ['client', 'server']:
            archive.add(root / module / 'build' / (module + '.albc'),
                        arcname=f'app/{module}/build/{module}.albc')
        staging = output / 'provision'
        server = staging / 'data/tactical-backend'
        client = staging / 'data/tactical-client'
        server.mkdir(parents=True)
        client.mkdir(parents=True)
        secret = secrets.token_hex(32)
        map_fields = '1\t1\t1\t0\t0\t0\t0\t-1000000\t-1000000\t1000000\t1000000\t1000000\t0'
        (server / 'server.conf').write_text('listen_port\t5000\npublic_ipv4\t127.0.0.1\npublic_port\t5000\nserver_id\tutm-lab\nserver_master_key\t' + secrets.token_hex(32) + '\nmax_connections\t32\nmax_queue\t64\nmax_points\t10000\n')
        (server / 'identities.conf').write_text('utm-client-a\t' + secret + '\n')
        (server / 'maps.conf').write_text(map_fields + '\n')
        (client / 'client.conf').write_text('address\t127.0.0.1\nport\t5000\nstable_id\tutm-client-a\ncredential\t' + secret + '\ndisplay_name\tAlice\nmap\t' + map_fields + '\n')
        for path in [*server.glob('*'), *client.glob('*')]:
            path.chmod(0o600)
        archive.add(staging / 'data', arcname='data')
    with tarfile.open(seed / 'payload.tgz', 'r:gz') as archive:
        for required in ['PUNos/System/NativeRuntime/include/runtime/thread-state.h',
                         'app/client/build/client.albc', 'app/server/build/server.albc']:
            archive.getmember(required)
    shutil.rmtree(staging)
    instance = args.instance_id or 'tactical-' + str(uuid.uuid4())
    (seed / 'meta-data').write_text('instance-id: ' + instance + '\nlocal-hostname: tactical-lab\n')
    install = (root / 'tools/utm/install.sh').read_text()
    (seed / 'user-data').write_text('''#cloud-config
hostname: tactical-lab
users:
  - name: tactical
    groups: [sudo]
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    lock_passwd: true
    ssh_authorized_keys:
      - ''' + public_key + '''
ssh_pwauth: false
package_update: true
packages: [build-essential, git, python3, python3-pil, qemu-guest-agent, openssh-server]
write_files:
  - path: /usr/local/sbin/tactical-install
    permissions: '0755'
    encoding: b64
    content: ''' + base64.b64encode(install.encode()).decode() + '''
  - path: /etc/systemd/system/getty@tty1.service.d/autologin.conf
    content: |
      [Service]
      ExecStart=
      ExecStart=-/sbin/agetty --autologin tactical --noclear %I $TERM
runcmd:
  - [systemctl, daemon-reload]
  - [systemctl, restart, getty@tty1]
  - [/usr/local/sbin/tactical-install]
''')
    subprocess.run(['hdiutil', 'makehybrid', '-iso', '-joliet', '-default-volume-name', 'cidata',
                    '-o', str(data / 'seed.iso'), str(seed)], check=True)
    verify_seed(data / 'seed.iso')
    config = plistlib.loads(args.template.read_bytes())
    config['Information'] = {'Name': 'Tactical Lab', 'UUID': str(uuid.uuid4()).upper(), 'Icon': 'linux', 'IconCustom': False}
    config['System'].update(Architecture='x86_64', Target='q35', CPU='qemu64', CPUCount=2, MemorySize=4096, ForceMulticore=False)
    config['QEMU'].update(Hypervisor=False, UEFIBoot=True, AdditionalArguments=['-smbios', 'type=1,serial=ds=nocloud'], DebugLog=True)
    config['Display'] = [{'Hardware': 'virtio-vga', 'DynamicResolution': False, 'NativeResolution': False,
                          'UpscalingFilter': 'Linear', 'DownscalingFilter': 'Linear'}]
    config['Input'].update(UsbBusSupport='3.0', UsbSharing=False)
    config['Drive'] = [
        {'Identifier': str(uuid.uuid4()).upper(), 'ImageName': 'debian.qcow2', 'ImageType': 'Disk', 'Interface': 'VirtIO', 'InterfaceVersion': 1, 'ReadOnly': False},
        {'Identifier': str(uuid.uuid4()).upper(), 'ImageName': 'seed.iso', 'ImageType': 'CD', 'Interface': 'USB', 'InterfaceVersion': 1, 'ReadOnly': True}]
    # QEMU slirp forwards only localhost ports on the Mac.
    config['Network'] = [{'Mode': 'Emulated', 'Hardware': 'virtio-net-pci', 'MacAddress': '52:54:00:74:61:63',
                          'IsolateFromHost': False, 'PortForward': [
                              {'Protocol': 'TCP', 'HostAddress': '127.0.0.1', 'HostPort': host, 'GuestPort': guest}
                              for host, guest in [(18080, 8080), (12222, 22)]]}]
    config['Serial'] = []
    config['Sound'] = []
    config['Sharing'] = {'ClipboardSharing': False, 'DirectoryShareMode': 'None', 'DirectoryShareReadOnly': True}
    (bundle / 'config.plist').write_bytes(plistlib.dumps(config))
    (output / 'Start.command').write_text('#!/bin/bash\ncd -- "$(dirname -- "$0")"\nopen -a UTM "Tactical Lab.utm"\n')
    (output / 'Start.command').chmod(0o755)
    (output / 'SSH.command').write_text('#!/bin/bash\ncd -- "$(dirname -- "$0")"\nssh -i vm-key -p 12222 -o UserKnownHostsFile=known_hosts tactical@127.0.0.1\n')
    (output / 'SSH.command').chmod(0o755)
    manifest = {'components': locks, 'debian_url': 'https://cloud.debian.org/images/cloud/bookworm/latest/debian-12-generic-amd64.qcow2',
                'debian_sha512': DEBIAN_SHA512, 'client_sha256': hashlib.sha256((root / 'client/build/client.albc').read_bytes()).hexdigest(),
                'server_sha256': hashlib.sha256((root / 'server/build/server.albc').read_bytes()).hexdigest(),
                'tested': ['bytecode_compilation'], 'note': 'First boot installs Debian packages and builds GVM and PUNos services. UI adapter is development-only.'}
    (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    shutil.copyfile(root / 'tools/utm/README.md', output / 'README.md')
    shutil.rmtree(seed)
    print(f'Prepared: {bundle}')


if __name__ == '__main__':
    main()
