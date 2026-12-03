#!/usr/bin/env bash
# DANZZ 208 PROXY - Ubuntu 22.04/24.04
# Upload setup.sh dan DANZZ_208_PROXY.zip ke /root, lalu jalankan:
# bash setup.sh
set -euo pipefail

DOMAIN="${1:-website.danzz208proxyy.my.id}"
ZIP="${2:-/root/DANZZ_208_PROXY.zip}"
APP_DIR=/opt/danzz208proxy
APP_USER=danzzproxy
WEB_PORT=3000
SERVICE=danzz208proxy

[ "$(id -u)" -eq 0 ] || { echo "Jalankan sebagai root."; exit 1; }
[ -f "$ZIP" ] || { echo "File $ZIP tidak ditemukan. Upload DANZZ_208_PROXY.zip ke /root terlebih dahulu."; exit 1; }

if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
  echo "Layanan $SERVICE sedang aktif. Hentikan atau periksa instalasi lama sebelum melanjutkan."; exit 1
fi

 echo "== 1/6 Paket dasar"
apt-get update -y
apt-get install -y curl unzip ufw build-essential python3 ca-certificates gnupg debian-keyring debian-archive-keyring apt-transport-https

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

echo "== 4/6 Aplikasi"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --create-home --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
mkdir -p "$APP_DIR"
unzip -o "$ZIP" -d "$APP_DIR" >/dev/null
[ -f "$APP_DIR/bot.js" ] || { echo "ZIP tidak berisi bot.js di folder utama. Instalasi dihentikan."; exit 1; }
[ -f "$APP_DIR/.env.example" ] || { echo "ZIP tidak berisi .env.example. Instalasi dihentikan."; exit 1; }
if [ ! -f "$APP_DIR/.env" ]; then
  cp "$APP_DIR/.env.example" "$APP_DIR/.env"
fi
sed -i "s|^WEB_PORT=.*|WEB_PORT=$WEB_PORT|; s|^WEB_HOST=.*|WEB_HOST=$DOMAIN|" "$APP_DIR/.env"
chown -R "$APP_USER":"$APP_USER" "$APP_DIR"
chmod 600 "$APP_DIR/.env"
sudo -u "$APP_USER" bash -c "cd '$APP_DIR' && npm install --omit=dev"

echo "== 5/6 Layanan systemd"
cat > "/etc/systemd/system/$SERVICE.service" <<UNIT
[Unit]
Description=DANZZ 208 PROXY (Telegram bot + website)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$APP_USER
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/npm start
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable "$SERVICE"

echo "== 6/6 Firewall"
SSH_PORT=$(ss -tnlp 2>/dev/null | awk '/sshd/ {n=split($4,a,":"); print a[n]; exit}')
SSH_PORT=${SSH_PORT:-22}
ufw allow "$SSH_PORT"/tcp
ufw allow 80/tcp
ufw allow 443/tcp
# Port gateway aplikasi: 10000-10049 TCP
ufw allow 10000:10049/tcp
ufw --force enable

systemctl restart caddy || true

echo
echo "================ SETUP SELESAI ================"
echo "1) Edit konfigurasi: nano $APP_DIR/.env"
echo "2) Isi BOT_TOKEN, ADMIN_ID, SHIFTER_USERNAME, SHIFTER_PASSWORD."
echo "3) Periksa DNS A untuk $DOMAIN mengarah ke IP VPS dan port 80/443 dapat diakses."
echo "4) Jalankan aplikasi: systemctl start $SERVICE"
echo "5) Lihat log: journalctl -u $SERVICE -f"
echo "Website: https://$DOMAIN"
echo "Service: $SERVICE"
echo "Catatan: setup ini tidak menguji kredensial Shifter atau menjamin koneksi upstream aktif."
echo
