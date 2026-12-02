#!/usr/bin/env bash
# Auto Launcher diagnostics server — one command on your server (Ubuntu/Debian or Oracle Linux/RHEL):
#   curl -fsSL https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server/setup.sh | sudo bash
#
# * If ports 80/443 are free: installs Caddy with automatic HTTPS on <ip>.sslip.io.
# * If a site already uses 80/443 (nginx, Caddy, Apache, Docker): DOES NOT touch it. Installs only the
#   small service on 127.0.0.1:8787 and prints the exact block to add to your site for /autolauncher/.
# Safe to run again: keeps the keys. Uses ~20 MB of RAM.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Запустите через sudo"; exit 1; }
SRC=https://raw.githubusercontent.com/Myrzikbog/autolauncher-apk/main/server
PORT=8787

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }

# ---- system & python --------------------------------------------------------------------------
. /etc/os-release 2>/dev/null || true
if command -v apt-get >/dev/null; then PM=apt; elif command -v dnf >/dev/null; then PM=dnf; elif command -v yum >/dev/null; then PM=yum; else PM=none; fi
say "Система: ${PRETTY_NAME:-неизвестно} (пакеты: $PM)"
if ! command -v python3 >/dev/null; then
  case $PM in
    apt) apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq python3 >/dev/null ;;
    dnf|yum) $PM install -y -q python3 >/dev/null ;;
    *) echo "Установите python3 и запустите снова"; exit 1 ;;
  esac
fi

# ---- who serves 80/443? ----------------------------------------------------------------------------
OWNER=$(ss -ltnpH '( sport = :443 or sport = :80 )' 2>/dev/null | grep -o 'users:(("[^"]*"' | head -1 | cut -d'"' -f2 || true)
BIND=127.0.0.1
case "$OWNER" in
  "") MODE=caddy ;;
  docker-proxy|containerd*|podman*|conmon) MODE=proxy; BIND=$(ip -4 addr show docker0 2>/dev/null | grep -oP 'inet \K[0-9.]+' || echo 172.17.0.1) ;;
  *) MODE=proxy ;;
esac
[ -n "$OWNER" ] && say "Порт 80/443 уже занят: $OWNER — ваш сайт не трогаю, подключимся к нему по адресу /autolauncher/"

# ---- service ---------------------------------------------------------------------------------------
mkdir -p /opt/autolauncher
curl -fsSL "$SRC/autolauncher_server.py" -o /opt/autolauncher/server.py
if [ ! -f /etc/autolauncher.env ]; then
  INGEST=$(tr -dc 'a-km-z2-9' </dev/urandom | head -c 8 || true)
  READ=$(tr -dc 'a-f0-9' </dev/urandom | head -c 40 || true)
  ( umask 077; printf 'INGEST_KEY=%s\nREAD_TOKEN=%s\n' "$INGEST" "$READ" > /etc/autolauncher.env )
fi
grep -q '^BIND=' /etc/autolauncher.env && sed -i "s/^BIND=.*/BIND=$BIND/" /etc/autolauncher.env || echo "BIND=$BIND" >> /etc/autolauncher.env
. /etc/autolauncher.env
PY=$(command -v python3)
cat > /etc/systemd/system/autolauncher.service <<UNIT
[Unit]
Description=Auto Launcher diagnostics receiver
After=network.target

[Service]
EnvironmentFile=/etc/autolauncher.env
ExecStart=$PY /opt/autolauncher/server.py
DynamicUser=yes
StateDirectory=autolauncher
Restart=always
MemoryMax=64M

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable autolauncher >/dev/null 2>&1
systemctl restart autolauncher
sleep 1
curl -fsS -m 3 "http://$BIND:$PORT/api/health" >/dev/null && echo "✓ Служба диагностики запущена ($BIND:$PORT)" || { echo "✗ Служба не запустилась: journalctl -u autolauncher"; exit 1; }

# ---- mode 1: free ports -> own Caddy with HTTPS on sslip.io -----------------------------------------
if [ "$MODE" = caddy ]; then
  IP=$(curl -fsS -m 5 -H "Metadata-Flavor: Google" \
    http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip 2>/dev/null \
    || curl -fsS -m 10 https://api.ipify.org)
  HOST="$(echo "$IP" | tr . -).sslip.io"
  if ! command -v caddy >/dev/null; then
    case $PM in
      apt)
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl gnupg debian-keyring debian-archive-keyring apt-transport-https >/dev/null
        curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
        curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
        apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq caddy >/dev/null ;;
      dnf|yum)
        $PM install -y -q 'dnf-command(copr)' >/dev/null 2>&1 || true
        $PM copr enable -y @caddy/caddy >/dev/null && $PM install -y -q caddy >/dev/null ;;
    esac
  fi
  printf '%s {\n\treverse_proxy 127.0.0.1:%s\n}\n' "$HOST" "$PORT" > /etc/caddy/Caddyfile
  # Oracle Cloud images block 80/443 in the local firewall even when the console allows them.
  if command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd -q --permanent --add-service=http --add-service=https && firewall-cmd -q --reload
  elif command -v iptables >/dev/null && iptables -S INPUT 2>/dev/null | grep -q -- '-j REJECT'; then
    for p in 80 443; do iptables -C INPUT -p tcp --dport $p -j ACCEPT 2>/dev/null || iptables -I INPUT 1 -p tcp --dport $p -j ACCEPT; done
    command -v netfilter-persistent >/dev/null && netfilter-persistent save >/dev/null 2>&1 || true
  fi
  systemctl enable caddy >/dev/null 2>&1; systemctl restart caddy
  say "Жду HTTPS-сертификат…"
  OK=0; for i in $(seq 1 30); do curl -fsS -m 5 "https://$HOST/api/health" >/dev/null 2>&1 && { OK=1; break; }; sleep 3; done
  [ $OK = 1 ] && echo "✓ Сервер работает: https://$HOST" || echo "✗ HTTPS пока не отвечает: откройте порты 80 и 443 в консоли облака (Oracle: Security List → Ingress), потом запустите команду ещё раз."
  ADDR="$HOST"
fi

# ---- mode 2: existing site -> print the block to add ------------------------------------------------
if [ "$MODE" = proxy ]; then
  TARGET="http://$BIND:$PORT"
  case "$OWNER" in
    nginx*)
      SNIP=/etc/nginx/autolauncher.conf
      printf 'location /autolauncher/ {\n    proxy_pass %s;\n    proxy_set_header Host $host;\n    client_max_body_size 4m;\n}\n' "$TARGET" > "$SNIP"
      if command -v getenforce >/dev/null && [ "$(getenforce)" = Enforcing ]; then setsebool -P httpd_can_network_connect 1 && echo "✓ SELinux: разрешил nginx подключаться к службе"; fi
      FILES=$(grep -rlE 'listen[^;]*443' /etc/nginx 2>/dev/null | grep -v autolauncher || true)
      say "Остался 1 шаг: подключить /autolauncher/ к вашему сайту (nginx)"
      echo "В файле сайта${FILES:+ (похоже, это: $(echo $FILES | tr '\n' ' '))}"
      echo "внутри блока  server { ... listen 443 ... }  добавьте строку:"
      echo
      echo "    include $SNIP;"
      echo
      echo "и выполните:   sudo nginx -t && sudo systemctl reload nginx" ;;
    caddy*)
      say "Остался 1 шаг: подключить /autolauncher/ к вашему сайту (Caddy)"
      echo "В /etc/caddy/Caddyfile внутри блока вашего сайта добавьте:"
      echo
      echo "    handle /autolauncher/* {"
      echo "        reverse_proxy $BIND:$PORT"
      echo "    }"
      echo
      echo "и выполните:   sudo systemctl reload caddy" ;;
    apache2*|httpd*)
      say "Остался 1 шаг: подключить /autolauncher/ к вашему сайту (Apache)"
      echo "    sudo a2enmod proxy proxy_http   (на Ubuntu)"
      echo "и внутри <VirtualHost *:443> добавьте:"
      echo "    ProxyPass /autolauncher/ $TARGET/autolauncher/"
      echo "    ProxyPassReverse /autolauncher/ $TARGET/autolauncher/" ;;
    *)
      say "Остался 1 шаг: в настройках вашего веб-сервера ($OWNER) перенаправьте /autolauncher/ на $TARGET"
      echo "(сервер отдаёт /autolauncher/... как есть, обрезать префикс не нужно)" ;;
  esac
  DOMAINS=$( (grep -rhoE 'server_name[^;]+' /etc/nginx 2>/dev/null | awk '{for(i=2;i<=NF;i++) if($i!="_" && $i!="localhost") print $i}'; \
             grep -hoE '^[a-z0-9.-]+\.[a-z]{2,}' /etc/caddy/Caddyfile 2>/dev/null) | sort -u | head -3 | tr '\n' ' ')
  ADDR="ВАШ-ДОМЕН/autolauncher${DOMAINS:+   (например: $(echo $DOMAINS | awk '{print $1}')/autolauncher)}"
  echo
  echo "Проверка после этого шага:  curl https://ВАШ-ДОМЕН/autolauncher/api/health   → ok"
fi

say "В лаунчере («Лаунчер» → «Удалённая диагностика»):"
echo "  Адрес сервера:  $ADDR"
echo "  Ключ:           $INGEST_KEY"
say "Токен для Claude — НЕ пишите его в чат, вставьте в защищённую форму, которую покажет Claude:"
echo "  $READ_TOKEN"
