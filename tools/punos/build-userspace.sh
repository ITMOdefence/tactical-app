#!/bin/bash
set -euo pipefail
punos=${1:?clean pinned PUNos tree}
gvm=${2:?GVM build tree}
profile=$(cd "$(dirname "$0")" && pwd)
python3 "$profile/apply-platform.py" "$punos"
python3 "$profile/patch-tablet.py" "$punos"
python3 - "$punos" <<'PY'
import json,sys
from pathlib import Path
root=Path(sys.argv[1]);path=root/'System/SystemServices/platform_registry.json'
registry=json.loads(path.read_text())
registry['services']=[s for s in registry['services'] if s['service_id'] not in ('tactical-session','locationserv')]
for service in registry['services']:
    if service['service_id']=='windowserv':
        service['arguments']=[a for a in service['arguments'] if not a.startswith(('--width=','--height='))]+['--width=1280','--height=800']
registry['services'].append(dict(service_id='locationserv',executable='/punos/bin/locationserv',
    arguments=[],environment=[],enabled=True,critical=False,restart='restart',terminates_on_sigterm=True))
registry['services'].append(dict(service_id='tactical-session',executable='/punos/bin/tactical-session',
    arguments=['--shell-token=@PUNOS_SHELL_TOKEN@'],environment=[],enabled=True,critical=True,restart='restart',terminates_on_sigterm=True))
path.write_text(json.dumps(registry,indent=2)+'\n')
PY
# Build native platform libraries and GUI, not the browser-display patches.
for service in displayserv compositorserv windowserv IOserv locationserv; do
    make -C "$punos/System/SystemServices/$service" all
 done
system="$punos/System"
includes="-I$punos/GUI/Protocols/include -I$system/SpecialLibs/ipclib/include -I$system/NativeRuntime/SyscallWrappers/include"
libs=""
for lib in core mem str time eventloop thread; do
    includes="$includes -I$system/SystemLibs/lib$lib/include"
    libs="$libs $system/SystemLibs/lib$lib/build/libpunos_$lib.a"
 done
output="$system/SystemServices/tactical-session/build"
mkdir -p "$output"
cc -std=c11 -ffreestanding -nostdinc -fno-builtin -fno-stack-protector -fno-pic -m64 -Wall -Wextra -Werror $includes \
    -c "$profile/session.c" -o "$output/session.o"
cc -nostdlib -no-pie -Wl,-e,_start "$system/NativeRuntime/CRT/build/crt0.o" "$output/session.o" \
    -Wl,--start-group "$punos/GUI/Protocols/build/libpunos_gui_protocol.a" "$system/SpecialLibs/ipclib/build/libpunos_special_ipc.a" \
    $libs "$system/NativeRuntime/CRT/build/libpunos_crt.a" "$system/NativeRuntime/SyscallWrappers/build/libpunos_syscall.a" -Wl,--end-group \
    -o "$output/tactical-session"
# Build PUNos' genuine /init, initserv, logserv, appserv and initramfs.
bash "$punos/System/scripts/build-initramfs.sh"
root="$system/rootfs"
install -d "$root/punos/apps/tactical-backend" "$root/punos/apps/tactical-client" "$root/punos/assets"
install -m 0755 "$system/SystemServices/IOserv/build/IOserv" "$root/punos/bin/IOserv"
install -m 0755 "$gvm/build/gon-on-vm" "$root/punos/bin/gon-on-vm"
install -m 0644 "$profile/../../server/build/server.albc" "$root/punos/apps/tactical-backend/server.albc"
install -m 0644 "$profile/../../client/build/client.albc" "$root/punos/apps/tactical-client/client.albc"
# Only native static ELFs and ALBC are present. No Debian, Python or web adapter.
(cd "$root" && find . -print0 | sort -z | cpio --null -o -H newc --reproducible --owner=0:0 | gzip -n -9 > "$system/images/punos-tactical.cpio.gz")
