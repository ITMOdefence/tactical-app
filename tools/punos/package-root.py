"""Package native PUNos rootfs and a separate persistent ext4 application volume."""
import argparse
import hashlib
import json
from pathlib import Path
import secrets
import shutil
import subprocess


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--punos',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    p.add_argument('--client',type=Path,required=True)
    p.add_argument('--assets',type=Path,help='Client assets directory; defaults to assets beside the ALBC')
    args=p.parse_args()
    root=args.punos/'System/rootfs';out=args.output
    out.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(args.client,root/'punos/apps/tactical-client/client.albc')
    assets=args.assets or args.client.parent/'assets'
    grid=assets/'tactical-grid.ppm'
    assert grid.is_file(),'Build client assets first: '+str(grid)
    assert grid.read_bytes().startswith(b'P6\n1280 800\n255\n'),'Unexpected native chart dimensions'
    (root/'punos/assets').mkdir(parents=True,exist_ok=True)
    shutil.copyfile(grid,root/'punos/assets/tactical-grid.ppm')
    required=['init','punos/bin/initserv','punos/bin/logserv','punos/bin/appserv',
              'punos/bin/displayserv','punos/bin/compositorserv','punos/bin/windowserv',
              'punos/bin/IOserv','punos/bin/tactical-session','punos/bin/gon-on-vm']
    for name in required:
        path=root/name
        assert path.is_file(),name
        assert path.read_bytes()[:4]==b'\x7fELF',name
        headers=subprocess.check_output(['readelf','-l',str(path)],text=True)
        assert 'INTERP' not in headers,name+' requires host libc'
    for path in root.rglob('*'):
        assert path.suffix not in ('.py','.html','.js'), 'Non-native runtime file: '+str(path)
    assert not (root/'etc/debian_version').exists()
    # rootfs is native /init + PUNos services and ALBC; no distribution root disk.
    subprocess.run(['bash','-o','pipefail','-c',
        'find . -print0 | sort -z | cpio --null -o -H newc --reproducible --owner=0:0 | gzip -n -9 > "$1"',
        'pack',str((out/'punos-initramfs.cpio.gz').resolve())],cwd=root,check=True)
    data=out/'punos-data.img'
    if not data.exists():
        stage=out/'data-stage';server=stage/'apps/tactical-backend';client=stage/'apps/tactical-client'
        server.mkdir(parents=True);client.mkdir(parents=True)
        credential=secrets.token_hex(32)
        fields='1\t1\t1\t0\t0\t0\t0\t-1000000\t-1000000\t1000000\t1000000\t1000000\t0'
        (server/'server.conf').write_text('listen_port\t5000\npublic_ipv4\t127.0.0.1\npublic_port\t5000\nserver_id\tpunos-utm\nserver_master_key\t'+secrets.token_hex(32)+'\nmax_connections\t32\nmax_queue\t64\nmax_points\t10000\n')
        (server/'identities.conf').write_text('punos-client-a\t'+credential+'\n')
        (server/'maps.conf').write_text(fields+'\n')
        (client/'client.conf').write_text('address\t127.0.0.1\nport\t5000\nstable_id\tpunos-client-a\ncredential\t'+credential+'\ndisplay_name\tAlice\nmap\t'+fields+'\n')
        for path in [*server.glob('*'),*client.glob('*')]:path.chmod(0o600)
        with data.open('wb') as stream:stream.truncate(256*1024**2)
        subprocess.run(['mkfs.ext4','-q','-F','-m','0','-L','PUNOS-DATA','-d',str(stage),str(data)],check=True)
        shutil.rmtree(stage)
    kernel=args.punos/'System/linux-build/arch/x86/boot/bzImage'
    if kernel.exists():shutil.copyfile(kernel,out/'bzImage')
    config=args.punos/'System/linux-build/.config'
    if config.exists():shutil.copyfile(config,out/'kernel.config')
    manifest={'runtime':'PUNos native /init, initserv, GUI, GVM; no Debian or browser adapter',
              'punos':'00b594e1e44fc56bf24da0a01cddf101d34255c8',
              'gvm':'9d1cf900ffc22c6d4130787d65f9ce34e64d9aba',
              'platform_changes':['native fbdev scanout','single-app session with real IOserv input',
                                  'UTM kernel profile','QEMU USB tablet routing',
                                  'GVM bitmap text scale 2','GVM client dashboard 1280x800'],
              'client_module_sha256':hashlib.sha256(args.client.read_bytes()).hexdigest(),
              'assets':{'tactical-grid.ppm':hashlib.sha256(grid.read_bytes()).hexdigest()},
              'native_elfs':required,'sha256':{}}
    for path in out.iterdir():
        if path.is_file() and path.name!='manifest.json':
            with path.open('rb') as stream:manifest['sha256'][path.name]=hashlib.file_digest(stream,'sha256').hexdigest()
    (out/'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
    print('Native PUNos artifacts:',out)


if __name__=='__main__':main()
