#!/usr/bin/env bash
# DANZZ 208 PROXY - Ubuntu 22.04/24.04
# Upload setup.sh and proxybot.zip to /root, then run: bash setup.sh <domain> <path-zip>
set -Eeuo pipefail

DOMAIN="${1:-pusatt.danzz208proxyy.my.id}"
ZIP="${2:-/root/proxybot.zip}"
APP_DIR="/opt/danzz208proxy"
APP_USER="danzzproxy"
SERVICE="danzz208proxy"
WEB_PORT=3000

[ "$(id -u)" -eq 0 ] || { echo "Jalankan sebagai root."; exit 1; }
[ -f "$ZIP" ] || { echo "File ZIP tidak ditemukan: $ZIP. Upload proxybot.zip ke /root terlebih dahulu."; exit 1; }
command -v systemctl >/dev/null || { echo "Systemd tidak ditemukan; gunakan Ubuntu VPS biasa."; exit 1; }

TMP_DIR=$(mktemp -d)
cleanup(){ rm -rf "$TMP_DIR"; }
trap cleanup EXIT
unzip -q "$ZIP" -d "$TMP_DIR/unpacked"
# Support both a flat ZIP and a GitHub ZIP containing one enclosing folder.
SRC="$TMP_DIR/unpacked"
if [ ! -f "$SRC/bot.js" ]; then
  BOT_FILE=$(find "$SRC" -mindepth 2 -maxdepth 3 -type f -name bot.js -print -quit)
  [ -n "$BOT_FILE" ] || { echo "bot.js tidak ditemukan di dalam ZIP."; exit 1; }
  SRC="$(dirname "$BOT_FILE")"
fi
[ -f "$SRC/.env.example" ] || { echo ".env.example tidak ditemukan sejajar dengan bot.js."; exit 1; }
[ -f "$SRC/package.json" ] || { echo "package.json tidak ditemukan."; exit 1; }

if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
  echo "Layanan $SERVICE sedang aktif. Hentikan dahulu sebelum update."; exit 1
fi

echo "== 1/6 Paket dasar"
apt-get update -y
apt-get install -y curl unzip ufw build-essential python3 ca-certificates gnupg debian-keyring debian-archive-keyring apt-transport-https

echo "== 2/6 Node.js 22"
curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
apt-get install -y nodejs
node -v

echo "== 3/6 Caddy untuk HTTPS"
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
apt-get update -y
apt-get install -y caddy
cat > /etc/caddy/Caddyfile <<CADDY
$DOMAIN {
    reverse_proxy 127.0.0.1:$WEB_PORT
}
CADDY
systemctl enable caddy

echo "== 4/6 Pasang aplikasi"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --create-home --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR"
cp -a "$SRC"/. "$APP_DIR"/
if [ ! -f "$APP_DIR/.env" ]; then cp "$APP_DIR/.env.example" "$APP_DIR/.env"; fi
sed -i "s|^WEB_PORT=.*|WEB_PORT=$WEB_PORT|; s|^WEB_HOST=.*|WEB_HOST=$DOMAIN|" "$APP_DIR/.env"
chown -R "$APP_USER:$APP_USER" "$APP_DIR"
chmod 600 "$APP_DIR/.env"
runuser -u "$APP_USER" -- bash -c "cd '$APP_DIR' && npm install --omit=dev"

echo "== 5/6 Buat layanan systemd"
cat > "/etc/systemd/system/$SERVICE.service" <<UNIT
[Unit]
Description=DANZZ 208 PROXY (Telegram bot + website + gateway DataImpulse)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$APP_USER
WorkingDirectory=$APP_DIR
ExecStart=/usr/bin/npm start
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable "$SERVICE"

echo "== 6/6 Firewall"
SSH_PORT=$(ss -tnlp 2>/dev/null | awk '/sshd/ {n=split($4,a,":"); print a[n]; exit}')
SSH_PORT=${SSH_PORT:-22}
ufw allow "$SSH_PORT/tcp"
ufw allow 80/tcp
ufw allow 443/tcp
# 10000-10049 = port gateway DANZZ sendiri, tempat PELANGGAN masuk (inbound). Ini wajib dibuka di VPS.
# Port sticky 10000-20000 milik DataImpulse dipakai gateway untuk KELUAR (outbound) ke gw.dataimpulse.com,
# itu beda hal dan tidak perlu aturan ufw tambahan (outbound VPS defaultnya memang diizinkan).
ufw allow 10000:10049/tcp
ufw --force enable
systemctl restart caddy

echo
echo "SETUP FILE BERHASIL DIPASANG. APLIKASI BELUM DINYALAKAN."
echo "Edit konfigurasi: nano $APP_DIR/.env"
echo "Isi BOT_TOKEN baru, ADMIN_ID, lalu UPSTREAM_USERNAME & UPSTREAM_PASSWORD (Proxy Access DataImpulse)."
echo "Untuk banyak server sekaligus, isi $APP_DIR/akun_impulse.txt (lihat akun_impulse.txt.example) alih-alih UPSTREAM_USERNAME/PASSWORD."
echo "Pastikan DNS A $DOMAIN menuju IP VPS dan port 80/443 dapat diakses."
echo "Setelah .env diisi: systemctl start $SERVICE"
echo "Log: journalctl -u $SERVICE -f"
echo "Website: https://$DOMAIN"
echo "Catatan: GATEWAY_HOST (isi manual di .env, boleh subdomain lain seperti proxy.$DOMAIN) adalah"
echo "alamat gateway DANZZ untuk pelanggan; UPSTREAM_HOST=gw.dataimpulse.com adalah upstream DataImpulse"
echo "(SOCKS5 port 824, sticky port resmi 10000-20000 dipakai otomatis lewat fitur Cari IP Tercocok)."
