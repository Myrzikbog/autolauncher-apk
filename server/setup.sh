#!/usr/bin/env bash
# Auto Launcher diagnostics server. On a fresh Google Cloud e2-micro (Debian/Ubuntu) VM, in the SSH window:
#   curl -fsSL https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server/setup.sh | sudo bash
# Safe to run again (keeps the keys). Installs: python3, Caddy (automatic HTTPS), a systemd service.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите через sudo"; exit 1; }
SRC=https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server

IP=$(curl -fsS -m 5 -H "Metadata-Flavor: Google" \
  http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip 2>/dev/null \
  || curl -fsS -m 10 https://api.ipify.org)
HOST="$(echo "$IP" | tr . -).sslip.io"
echo "Внешний IP: $IP → адрес $HOST"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq python3 curl gnupg debian-keyring debian-archive-keyring apt-transport-https >/dev/null
if ! command -v caddy >/dev/null; then
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -qq
  apt-get install -y -qq caddy >/dev/null
fi

mkdir -p /opt/autolauncher
curl -fsSL "$SRC/autolauncher_server.py" -o /opt/autolauncher/server.py

if [ ! -f /etc/autolauncher.env ]; then
  INGEST=$(tr -dc 'a-km-z2-9' </dev/urandom | head -c 8 || true)
  READ=$(tr -dc 'a-f0-9' </dev/urandom | head -c 40 || true)
  umask 077
  printf 'INGEST_KEY=%s\nREAD_TOKEN=%s\n' "$INGEST" "$READ" > /etc/autolauncher.env
fi
. /etc/autolauncher.env

cat > /etc/systemd/system/autolauncher.service <<UNIT
[Unit]
Description=Auto Launcher diagnostics receiver
After=network.target

[Service]
EnvironmentFile=/etc/autolauncher.env
ExecStart=/usr/bin/python3 /opt/autolauncher/server.py
DynamicUser=yes
StateDirectory=autolauncher
Restart=always

[Install]
WantedBy=multi-user.target
UNIT

cat > /etc/caddy/Caddyfile <<CADDY
$HOST {
	reverse_proxy 127.0.0.1:8787
}
CADDY

systemctl daemon-reload
systemctl enable --now autolauncher >/dev/null
systemctl restart autolauncher
systemctl restart caddy

echo "Жду HTTPS-сертификат…"
for i in $(seq 1 30); do
  if curl -fsS -m 5 "https://$HOST/api/health" >/dev/null 2>&1; then OK=1; break; fi
  sleep 3
done
echo
if [ "${OK:-0}" = 1 ]; then echo "✓ Сервер работает: https://$HOST"; else
  echo "✗ HTTPS пока не отвечает. Проверьте, что у VM включены «Allow HTTP traffic» и «Allow HTTPS traffic»,"
  echo "  потом запустите эту же команду ещё раз."; fi
echo
echo "В лаунчере («Лаунчер» → «Удалённая диагностика»):"
echo "  Адрес сервера:  $HOST"
echo "  Ключ:           $INGEST_KEY"
echo
echo "Токен для Claude (НЕ пишите его в чат — вставьте в защищённую форму, которую покажет Claude):"
echo "  $READ_TOKEN"
