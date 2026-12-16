"""Create a standalone UTM bundle that directly boots the native PUNos kernel/initramfs."""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import uuid


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--artifacts',type=Path,required=True)
    p.add_argument('--template',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    args=p.parse_args()
    if args.output.exists():p.error('Choose a new output directory; existing disks are never overwritten')
    bundle=args.output/'PUNos Tactical.utm';data=bundle/'Data';data.mkdir(parents=True)
    for name in ['bzImage','punos-initramfs.cpio.gz','punos-data.img']:
        shutil.copyfile(args.artifacts/name,data/name)
    config=plistlib.loads(args.template.read_bytes())
    config['Information']={'Name':'PUNos Tactical','UUID':str(uuid.uuid4()).upper(),'Icon':'linux','IconCustom':False}
    config['System'].update(Architecture='x86_64',Target='q35',CPU='max',CPUCount=2,MemorySize=1024,ForceMulticore=False)
    config['QEMU'].update(Hypervisor=False,UEFIBoot=False,DebugLog=True,AdditionalArguments=[
        '-append','"console=ttyS0,115200 rdinit=/init panic=-1 ip=10.0.2.15::10.0.2.2:255.255.255.0::eth0:off random.trust_cpu=on punos.data=/dev/vda video=Virtual-1:1280x800@60"',
        '-chardev','socket,id=punosserial,host=127.0.0.1,port=12345,server=on,wait=off',
        '-serial','chardev:punosserial'])
    config['Display']=[{'Hardware':'virtio-vga','DynamicResolution':False,'NativeResolution':False,
                        'UpscalingFilter':'Linear','DownscalingFilter':'Linear'}]
    config['Input'].update(UsbBusSupport='3.0',UsbSharing=False)
    config['Drive']=[]
    for name,kind,interface,readonly in [('bzImage','LinuxKernel','None',True),
            ('punos-initramfs.cpio.gz','LinuxInitrd','None',True)]:
        config['Drive'].append({'Identifier':str(uuid.uuid4()).upper(),'ImageName':name,'ImageType':kind,
                              'Interface':interface,'InterfaceVersion':1,'ReadOnly':readonly})
    # Explicit non-bootable attachment avoids UTM bootindex=0 conflicting with -kernel.
    disk_argument = 'file=' + str((data / 'punos-data.img').resolve()).replace(',', ',,') + ',format=raw,if=virtio'
    config['QEMU']['AdditionalArguments'] += ['-drive', '"' + disk_argument + '"']
    config['Network']=[{'Mode':'Emulated','Hardware':'virtio-net-pci','MacAddress':'52:54:00:70:75:6e',
                        'IsolateFromHost':False,'PortForward':[{
                            'Protocol':'TCP','HostAddress':'127.0.0.1','HostPort':19000,
                            'GuestAddress':'10.0.2.15','GuestPort':9000}]}]
    config['Serial']=[];config['Sound']=[]
    config['Sharing']={'ClipboardSharing':False,'DirectoryShareMode':'None','DirectoryShareReadOnly':True}
    (bundle/'config.plist').write_bytes(plistlib.dumps(config))
    shutil.copyfile(args.artifacts/'manifest.json',args.output/'manifest.json')
    print(bundle.resolve())


if __name__=='__main__':main()
