#!/usr/bin/env bash
# Deploy/update server RAKA POS di VPS dari GitHub: pull -> build -> migrasi -> restart.
# Jalankan dari mana saja:  sudo bash /www/wwwroot/rakapos/repo/installer/vps/deploy.sh
#
# Susunan folder:
#   /www/wwwroot/rakapos/repo   clone repo GitHub (kode sumber)
#   /www/wwwroot/rakapos/run    yang dijalankan: raka-server, raka-migrate, .env, db/migrations
set -euo pipefail

BASE=/www/wwwroot/rakapos
REPO=$BASE/repo
RUN=$BASE/run
SERVICE=raka-pos

# Go: dari PATH, atau SDK yang dipasang aaPanel (Website -> Go Project -> SDK Manage).
GO=$(command -v go || true)
if [ -z "$GO" ]; then
  GO=$(ls -d /www/server/go/*/bin/go /usr/local/go/bin/go 2>/dev/null | sort -V | tail -1 || true)
fi
if [ -z "$GO" ]; then
  echo "Go tidak ditemukan. Pasang lewat aaPanel: Website -> Go Project -> SDK Manage." >&2
  exit 1
fi
echo "== Go: $($GO version)"

echo "== git pull"
git -C "$REPO" pull --ff-only

echo "== build"
mkdir -p "$RUN/db/migrations"
cd "$REPO/backend"
export CGO_ENABLED=0 GOFLAGS=-trimpath
"$GO" build -ldflags '-s -w' -o "$RUN/raka-server.new" ./cmd/server
"$GO" build -ldflags '-s -w' -o "$RUN/raka-migrate" ./cmd/migrate
cp "$REPO"/backend/db/migrations/*.sql "$RUN/db/migrations/"

if [ ! -f "$RUN/.env" ]; then
  echo "Belum ada $RUN/.env — buat dulu (lihat installer/vps/README.md), lalu jalankan ulang." >&2
  exit 1
fi

echo "== migrasi database"
cd "$RUN"
TZ=Asia/Jakarta ./raka-migrate

echo "== restart server"
mv -f "$RUN/raka-server.new" "$RUN/raka-server"
chown -R www:www "$RUN"
chmod 600 "$RUN/.env"
systemctl restart "$SERVICE"
sleep 2

if curl -fsS http://127.0.0.1:8080/health >/dev/null; then
  echo "Selesai: server jalan ($(git -C "$REPO" log -1 --format='%h %s'))."
else
  echo "Server tidak menjawab. Lihat log: journalctl -u $SERVICE -n 50" >&2
  exit 1
fi
