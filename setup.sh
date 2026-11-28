#!/usr/bin/env bash
# Setup ProxyBot di Ubuntu 22.04/24.04. Jalankan sebagai root:
#   bash setup.sh app.danzz208proxyy.my.id /root/proxybot.zip
set -euo pipefail

DOMAIN="${1:-app.danzz208proxyy.my.id}"
ZIP="${2:-/root/proxybot.zip}"
APP_DIR=/opt/proxybot
APP_USER=proxybot
WEB_PORT=3000

[ "$(id -u)" -eq 0 ] || { echo "Jalankan sebagai root."; exit 1; }
[ -f "$ZIP" ] || { echo "File $ZIP tidak ada. Upload proxybot.zip dulu."; exit 1; }

echo "== 1/6 Paket dasar"
apt-get update -y
apt-get install -y curl unzip ufw build-essential python3 ca-certificates gnupg \
  debian-keyring debian-archive-keyring apt-transport-https

echo "== 2/6 Node.js 22"
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y nodejs
node -v

echo "== 3/6 Caddy (HTTPS otomatis)"
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
apt-get update -y
apt-get install -y caddy
cat > /etc/caddy/Caddyfile <<CADDY
$DOMAIN {
  reverse_proxy localhost:$WEB_PORT
}
CADDY
systemctl enable caddy
systemctl restart caddy

echo "== 4/6 Aplikasi"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --create-home --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
mkdir -p "$APP_DIR"
unzip -o "$ZIP" -d "$APP_DIR" >/dev/null
if [ ! -f "$APP_DIR/.env" ]; then
  cp "$APP_DIR/.env.example" "$APP_DIR/.env"
  sed -i "s|^WEB_PORT=.*|WEB_PORT=$WEB_PORT|; s|^WEB_HOST=.*|WEB_HOST=$DOMAIN|" "$APP_DIR/.env"
fi
chown -R "$APP_USER":"$APP_USER" "$APP_DIR"
chmod 600 "$APP_DIR/.env"
sudo -u "$APP_USER" bash -c "cd '$APP_DIR' && npm install --omit=dev"

echo "== 5/6 Layanan (hidup terus & otomatis jalan setelah reboot)"
cat > /etc/systemd/system/proxybot.service <<UNIT
[Unit]
Description=ProxyBot (Telegram bot + website)
After=network.target

[Service]
User=$APP_USER
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/node --env-file=.env bot.js
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable proxybot   # belum di-start: isi .env dulu

echo "== 6/6 Firewall (SSH, 80, 443)"
SSH_PORT=$(ss -tnlp 2>/dev/null | awk '/sshd/ {n=split($4,a,":"); print a[n]; exit}')
SSH_PORT=${SSH_PORT:-22}
ufw allow "$SSH_PORT"/tcp
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable

echo
echo "================ SELESAI ================"
echo "Langkah terakhir:"
echo "  1) nano $APP_DIR/.env        (isi BOT_TOKEN dan ADMIN_ID)"
echo "  2) systemctl start proxybot"
echo "  3) journalctl -u proxybot -f (lihat log; harus muncul 'Bot jalan.')"
echo "Website: https://$DOMAIN  (record DNS 'app' harus sudah mengarah ke IP ini)"
echo
echo "CEK KEAMANAN - kunci SSH yang terdaftar (hapus yang bukan milikmu):"
cat /root/.ssh/authorized_keys 2>/dev/null || echo "(tidak ada)"
