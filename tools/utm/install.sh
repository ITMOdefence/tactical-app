#!/bin/bash
# Cloud-init entry point. Retry does not overwrite an already provisioned lab.
set -euo pipefail
if [ -f /opt/tactical/status ] && grep -qx READY /opt/tactical/status; then
    exit 0
fi
mkdir -p /mnt/tactical-seed /opt/tactical
mountpoint -q /mnt/tactical-seed || mount -o ro /dev/sr0 /mnt/tactical-seed
tar --no-same-owner -xzf /mnt/tactical-seed/payload.tgz -C /opt/tactical
bash /opt/tactical/app/tools/utm/bootstrap.sh
