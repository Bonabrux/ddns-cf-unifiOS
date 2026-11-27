#!/bin/sh
# Idempotente. Volver a ejecutar tras una actualización de firmware si el timer desapareció.
chmod 600 /data/cf-ddns/cf-ddns.conf

cat > /etc/systemd/system/cf-ddns.service <<'EOF'
[Unit]
Description=Cloudflare DDNS (IP de la WAN activa)
After=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh /data/cf-ddns/cf-ddns.sh
Nice=10
EOF

cat > /etc/systemd/system/cf-ddns.timer <<'EOF'
[Unit]
Description=Cloudflare DDNS cada minuto

[Timer]
OnBootSec=1min
OnUnitActiveSec=1min

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now cf-ddns.timer
systemctl start cf-ddns.service
journalctl -t cf-ddns -n 5 --no-pager
