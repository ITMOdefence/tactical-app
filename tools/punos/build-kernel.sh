#!/bin/bash
set -euo pipefail
punos=${1:?PUNos source tree}
profile=$(cd "$(dirname "$0")" && pwd)
cd "$punos"
bash System/scripts/prepare-kernel.sh
version=$(tr -d '[:space:]' < System/kernel/version)
source="$PWD/System/linux-$version"
build="$PWD/System/linux-build"
if [ ! -f "$build/.tactical-config" ]; then
    make -C "$source" O="$build" allnoconfig
    touch "$build/.tactical-config"
fi
bash "$source/scripts/kconfig/merge_config.sh" -m -O "$build" "$build/.config" "$profile/kernel.config"
make -C "$source" O="$build" olddefconfig
for setting in CONFIG_BINFMT_ELF=y CONFIG_EXT4_FS=y CONFIG_DRM_FBDEV_EMULATION=y CONFIG_DRM_VIRTIO_GPU=y CONFIG_INPUT_EVDEV=y CONFIG_USB_HID=y CONFIG_FRAMEBUFFER_CONSOLE=y; do
    grep -Fxq "$setting" "$build/.config" || { echo "Missing $setting"; exit 1; }
done
make -C "$source" O="$build" -j2 bzImage
