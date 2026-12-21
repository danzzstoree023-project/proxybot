#!/usr/bin/env bash
# DANZZ 208 PROXY - Ubuntu 22.04/24.04
# Pakai:  bash setup.sh [domain-website] [path-zip] [domain-gateway]
# Contoh: bash setup.sh pusatt.danzz208proxyy.my.id /root/proxybot.zip proxy.danzz208proxyy.my.id
# Aman dijalankan ulang untuk update: .env, data.db, secret.key, akun_impulse.txt TIDAK ditimpa.
set -Eeuo pipefail

DOMAIN="${1:-pusatt.danzz208proxyy.my.id}"
ZIP="${2:-/root/proxybot.zip}"
GW_DOMAIN="${3:-}"
APP_DIR="${APP_DIR:-/opt/danzz208proxy}"
APP_USER="danzzproxy"
SERVICE="danzz208proxy"
WEB_PORT=3000
INTERACTIVE=0; [ -t 0 ] && INTERACTIVE=1

[ "$(id -u)" -eq 0 ] || { echo "Jalankan sebagai root."; exit 1; }
[ -f "$ZIP" ] || { echo "File ZIP tidak ditemukan: $ZIP. Upload proxybot.zip ke /root terlebih dahulu."; exit 1; }
command -v systemctl >/dev/null || { echo "Systemd tidak ditemukan; gunakan Ubuntu VPS biasa."; exit 1; }

# ---------- helper .env ----------
getenv(){ grep -m1 "^$1=" "$APP_DIR/.env" 2>/dev/null | cut -d= -f2- | sed 's/[[:space:]]*#.*$//' || true; }
setenv(){ # KEY VALUE -> ganti/tambah baris di .env tanpa sed (aman untuk karakter khusus)
  local k="$1" v="$2" f="$APP_DIR/.env" tmp; tmp=$(mktemp)
  case "$v" in *[\ \#\'\"]*) if [[ "$v" != *\"* ]]; then v="\"$v\""; elif [[ "$v" != *\'* ]]; then v="'$v'"; fi;; esac # nilai dengan spasi/# harus dikutip agar tidak terpotong
  { grep -v "^${k}=" "$f" || true; } > "$tmp"; printf '%s=%s\n' "$k" "$v" >> "$tmp"; cat "$tmp" > "$f"; rm -f "$tmp"
}
defenv(){ [ -n "$(grep -m1 "^$1=" "$APP_DIR/.env" 2>/dev/null || true)" ] || setenv "$1" "$2"; } # isi hanya kalau belum ada
make_env(){ # .env bawaan di dalam script: tetap jalan walau .env.example tidak ada di ZIP
  cat > "$APP_DIR/.env" <<'ENVT'
# === TELEGRAM ===
BOT_TOKEN=9010695358:AAE55N5eOj8tbJ9it0uiyaniuUzwcH8EC7c
ADMIN_ID=8885486395
# === KEAMANAN === (kosong = dibuat otomatis di secret.key)
SECRET_KEY=
# === WEBSITE ===
WEB_PORT=3000
WEB_HOST=pusatt.danzz208proxyy.my.id
GATEWAY_HOST=proxy.danzz208proxyy.my.id
# === GATEWAY ===
PORT_START=10000
PORT_COUNT=50
GATEWAY_BIND=0.0.0.0
MAX_CONN_PER_USER=200
# === DATAIMPULSE (Residential > Proxy Access > Login & Password) ===
UPSTREAM_HOST=gw.dataimpulse.com
UPSTREAM_PORT=10000
UPSTREAM_USERNAME=8e9eed0d7dd92e0b2776
UPSTREAM_PASSWORD=d7eb8df6b9119456
UPSTREAM_SESSION_TTL=3600
UPSTREAM_PIPELINE=1
LOCATION_FALLBACK=1
# === LAIN-LAIN ===
ENABLE_IPAPI=0
RENEW_PRICE_PER_DAY=10000
ENVT
}
ensure_env_defaults(){ # lengkapi kunci yang hilang (mis. .env lama / .env.example dihapus) tanpa menimpa isi yang sudah ada
  defenv WEB_PORT 3000; defenv PORT_START 10000; defenv PORT_COUNT 50; defenv GATEWAY_BIND 0.0.0.0
  defenv MAX_CONN_PER_USER 200; defenv UPSTREAM_SESSION_TTL 3600; defenv UPSTREAM_PIPELINE 1
  defenv LOCATION_FALLBACK 1; defenv ENABLE_IPAPI 0; defenv RENEW_PRICE_PER_DAY 10000
}
ask(){ # KEY "pertanyaan" [s=rahasia]
  local cur v=""; cur=$(getenv "$1")
  if [ -z "$cur" ] || [[ "$cur" == ISI_* ]]; then
    if [ "$INTERACTIVE" = 1 ]; then
      if [ "${3:-}" = s ]; then read -rsp "$2: " v; echo; else read -rp "$2: " v; fi
      v="${v//[$'\r\n']/}"
      [ -n "$v" ] && setenv "$1" "$v"
    fi
  fi
  return 0
}
akun_ok(){ [ -f "$APP_DIR/akun_impulse.txt" ] && grep -qE '^[[:space:]]*[^#[:space:]].*=[^:[:space:]]+:[^[:space:]]+' "$APP_DIR/akun_impulse.txt"; }

TMP_DIR=$(mktemp -d)
cleanup(){ rm -rf "$TMP_DIR"; }
trap cleanup EXIT
unzip -q "$ZIP" -d "$TMP_DIR/unpacked"
# Mendukung ZIP datar maupun ZIP GitHub yang berisi satu folder.
SRC="$TMP_DIR/unpacked"
if [ ! -f "$SRC/bot.js" ]; then
  BOT_FILE=$(find "$SRC" -mindepth 2 -maxdepth 3 -type f -name bot.js -print -quit)
  [ -n "$BOT_FILE" ] || { echo "bot.js tidak ditemukan di dalam ZIP."; exit 1; }
  SRC="$(dirname "$BOT_FILE")"
fi
[ -f "$SRC/package.json" ] || { echo "package.json tidak ditemukan."; exit 1; }

WAS_ACTIVE=0
if systemctl is-active --quiet "$SERVICE" 2>/dev/null; then
  WAS_ACTIVE=1; echo "Layanan $SERVICE aktif, dihentikan sementara untuk update (data aman)."; systemctl stop "$SERVICE"
fi

echo "== 1/6 Paket dasar"
apt-get update -y
apt-get install -y curl unzip ufw build-essential python3 ca-certificates gnupg debian-keyring debian-archive-keyring apt-transport-https

echo "== 2/6 Node.js 22"
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 20 ]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
node -v
NODE_BIN="$(command -v node)"

echo "== 3/6 Caddy untuk HTTPS"
if ! command -v caddy >/dev/null; then
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -y
  apt-get install -y caddy
fi
cat > /etc/caddy/Caddyfile <<CADDY
$DOMAIN {
    reverse_proxy 127.0.0.1:$WEB_PORT
}
CADDY
systemctl enable caddy

echo "== 4/6 Pasang aplikasi"
id "$APP_USER" >/dev/null 2>&1 || useradd --system --create-home --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$APP_USER"
install -d -o "$APP_USER" -g "$APP_USER" "$APP_DIR"
# file kredensial milik server tidak boleh tertimpa oleh isi ZIP
for keep in .env akun_impulse.txt data.db secret.key; do [ -f "$SRC/$keep" ] && [ -f "$APP_DIR/$keep" ] && rm -f "$SRC/$keep"; done
cp -a "$SRC"/. "$APP_DIR"/
if [ ! -f "$APP_DIR/.env" ]; then
  if [ -f "$APP_DIR/.env.example" ]; then cp "$APP_DIR/.env.example" "$APP_DIR/.env"; else make_env; echo "(.env.example tidak ada di ZIP; memakai template .env bawaan script)"; fi
fi
ensure_env_defaults
[ -z "$GW_DOMAIN" ] && GW_DOMAIN="$(getenv GATEWAY_HOST)"
[ -z "$GW_DOMAIN" ] && GW_DOMAIN="proxy.${DOMAIN#*.}"
setenv WEB_PORT "$WEB_PORT"; setenv WEB_HOST "$DOMAIN"; setenv GATEWAY_HOST "$GW_DOMAIN"
chmod 600 "$APP_DIR/.env"

if [ "$INTERACTIVE" = 1 ]; then
  echo; echo "== Isi konfigurasi (kosongkan kalau mau isi nanti lewat: nano $APP_DIR/.env)"
fi
ask BOT_TOKEN "Token bot Telegram (dari @BotFather)" s
ask ADMIN_ID  "ID Telegram owner (angka)"
if ! akun_ok; then
  ask UPSTREAM_USERNAME "Login DataImpulse (Residential > Proxy Access > Login)"
  ask UPSTREAM_PASSWORD "Password DataImpulse (Proxy Access > Password)" s
fi
chown -R "$APP_USER:$APP_USER" "$APP_DIR"; chmod 600 "$APP_DIR/.env"
runuser -u "$APP_USER" -- bash -c "cd '$APP_DIR' && npm install --omit=dev --no-audit --no-fund --cache '$APP_DIR/.npm-cache'"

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
ExecStart=$NODE_BIN --env-file=.env bot.js
Restart=always
RestartSec=5
# Tiap koneksi pelanggan memakai 2 file descriptor; batas bawaan systemd (1024) cepat habis -> koneksi putus/gagal.
LimitNOFILE=65535
# Perbanyak thread sistem (DNS/file) supaya koneksi baru tidak antre.
Environment=UV_THREADPOOL_SIZE=16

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
# 10000-10049 = port gateway DANZZ tempat PELANGGAN masuk (inbound). Wajib terbuka di VPS dan di panel/firewall provider VPS.
# Koneksi keluar ke DataImpulse (824 dan 10000-20000) adalah outbound, tidak perlu aturan ufw.
ufw allow 10000:10049/tcp
ufw --force enable
systemctl restart caddy

# ---------- nyalakan otomatis kalau konfigurasi sudah lengkap ----------
READY=1; WHY=""
[[ "$(getenv BOT_TOKEN)" =~ ^[0-9]+:[A-Za-z0-9_-]{30,}$ ]] || { READY=0; WHY="$WHY BOT_TOKEN"; }
[[ "$(getenv ADMIN_ID)" =~ ^[0-9]+$ ]] || { READY=0; WHY="$WHY ADMIN_ID"; }
if ! akun_ok && { [ -z "$(getenv UPSTREAM_USERNAME)" ] || [ -z "$(getenv UPSTREAM_PASSWORD)" ]; }; then READY=0; WHY="$WHY UPSTREAM_USERNAME/UPSTREAM_PASSWORD"; fi

echo
if [ "$READY" = 1 ]; then
  systemctl start "$SERVICE"; sleep 5
  if systemctl is-active --quiet "$SERVICE"; then
    echo "✅ Layanan $SERVICE JALAN."
  else
    echo "❌ Layanan gagal jalan. Lihat: journalctl -u $SERVICE -n 50 --no-pager"
  fi
  echo; echo "== Cek koneksi ke DataImpulse + gateway =="
  if [ -f "$APP_DIR/cek.mjs" ]; then runuser -u "$APP_USER" -- bash -c "cd '$APP_DIR' && node --env-file=.env cek.mjs" || true; else echo "(cek.mjs tidak ada di ZIP; lewati. Lihat log: journalctl -u $SERVICE -n 30 --no-pager)"; fi
else
  echo "SETUP SELESAI, tapi konfigurasi belum lengkap:$WHY"
  echo "Isi dengan: nano $APP_DIR/.env   (atau $APP_DIR/akun_impulse.txt)"
  echo "Lalu: systemctl start $SERVICE"
fi
echo
echo "Website : https://$DOMAIN"
echo "Gateway : $GW_DOMAIN (A record ke IP VPS; Cloudflare: DNS only / awan abu-abu), port 10000-10049"
echo "Log     : journalctl -u $SERVICE -f"
echo "Cek ulang koneksi kapan saja:  cd $APP_DIR && runuser -u $APP_USER -- node --env-file=.env cek.mjs"
echo "Tes filter lokasi tertentu  :  ... cek.mjs \"cr.id;state.northsumatra;city.medan;asn.7713\""
