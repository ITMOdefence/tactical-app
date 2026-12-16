#!/bin/bash
# Runs inside the new, dedicated Debian x86_64 VM.
set -euo pipefail
cd /opt/tactical
exec > >(tee -a /var/log/tactical-build.log) 2>&1
trap 'echo FAILED > /opt/tactical/status; echo "Build failed: /var/log/tactical-build.log" > /dev/tty1' ERR
[ "$(uname -m)" = x86_64 ]
echo BUILDING > status
python3 app/tools/punos/patch-dashboard.py GVM
make -C GVM PUNOS_REPOSITORY=/opt/tactical/PUNos DEATHBOOBS_DIR=/opt/tactical/DeathBoobs -j2 all
# The graphical services use a separate PUNos tree.
python3 app/tools/utm/patch_display.py /opt/tactical/PUNos
for service in displayserv compositorserv windowserv; do
    make -C "PUNos/System/SystemServices/$service" all
 done
# Fail before startup if any bytecode or executable is missing.
test -s app/client/build/client.albc
test -s app/server/build/server.albc
cat > /etc/systemd/system/tactical-lab.service <<'UNIT'
[Unit]
Description=Tactical GVM development lab
After=network-online.target
[Service]
ExecStart=/usr/bin/python3 -u /opt/tactical/app/tools/utm/lab.py
WorkingDirectory=/opt/tactical
Restart=on-failure
RestartSec=5
StandardOutput=append:/var/log/tactical-lab.log
StandardError=append:/var/log/tactical-lab.log
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable --now tactical-lab.service
echo READY > status
printf '\nTactical lab ready. On Mac open http://127.0.0.1:18080\nLogs: /var/log/tactical-lab.log\n' > /dev/tty1
