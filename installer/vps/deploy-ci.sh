#!/usr/bin/env bash
# Dijalankan GitHub Actions di VPS setelah upload ke $APP_DIR/.ci:
#   rakapos (server), raka-migrate, migrations/*.sql
# Urutan: backup DB -> migrasi -> ganti server -> restart -> cek health -> rollback kalau gagal.
# Butuh: user SSH boleh `sudo -n systemctl restart <service>` dan `sudo -n mysqldump` tanpa password.
set -euo pipefail

APP_DIR=${APP_DIR:-/var/www/RakaPos/backend}
SERVICE=${SERVICE:-rakapos}
DB_NAME=${DB_NAME:-raka}
PORT=${PORT:-8080}
BACKUP_DIR=${BACKUP_DIR:-$HOME/backup-rakapos}
CI_DIR=$APP_DIR/.ci

cd "$APP_DIR"
[ -f .env ] || { echo "Tidak ada $APP_DIR/.env" >&2; exit 1; }
[ -x "$CI_DIR/rakapos" ] && [ -x "$CI_DIR/raka-migrate" ] || { echo "File upload CI tidak lengkap" >&2; exit 1; }

echo "== backup database $DB_NAME"
mkdir -p "$BACKUP_DIR"
sudo -n mysqldump --single-transaction --routines "$DB_NAME" | gzip > "$BACKUP_DIR/$DB_NAME-$(date +%F-%H%M%S).sql.gz"
# simpan 14 backup terakhir
ls -1t "$BACKUP_DIR"/*.sql.gz | tail -n +15 | xargs -r rm --

echo "== migrasi"
mkdir -p db/migrations
cp "$CI_DIR"/migrations/*.sql db/migrations/
install -m 755 "$CI_DIR/raka-migrate" ./raka-migrate
TZ=Asia/Jakarta ./raka-migrate | tail -5

echo "== ganti server"
[ -f rakapos ] && cp -f rakapos rakapos.lama
install -m 755 "$CI_DIR/rakapos" ./rakapos.new
mv -f rakapos.new rakapos
sudo -n systemctl restart "$SERVICE"

sehat=""
for _ in $(seq 1 20); do
  if curl -fsS "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then sehat=1; break; fi
  sleep 1
done

if [ -z "$sehat" ]; then
  echo "!! Server baru tidak sehat, kembali ke versi lama" >&2
  sudo -n journalctl -u "$SERVICE" -n 40 --no-pager >&2 || true
  if [ -f rakapos.lama ]; then
    mv -f rakapos.lama rakapos
    sudo -n systemctl restart "$SERVICE"
  fi
  echo "Catatan: migrasi database yang sudah jalan TIDAK dibatalkan (backup ada di $BACKUP_DIR)." >&2
  exit 1
fi

rm -rf "$CI_DIR"
echo "Selesai: server baru jalan."
