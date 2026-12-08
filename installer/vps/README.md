# Deploy server RAKA POS ke VPS (Ubuntu/Debian + GitHub)

Satu server di VPS. Aplikasi Admin, Kasir, dan Penjualan di komputer mana pun tersambung lewat internet ke
`https://rakapos.my.id`. Kalau internet putus, aplikasi tidak bisa dipakai (mode offline + sinkron belum dibuat).

```
Komputer user (Admin/Kasir/Penjualan)
        │  HTTPS 443
        ▼
Caddy (HTTPS otomatis) ──► raka-server :8080 (hanya lokal) ──► MySQL :3306 (hanya lokal)
```

Folder di VPS:

```
/opt/rakapos/repo   clone repo GitHub (kode sumber)
/opt/rakapos/run    yang dijalankan: raka-server, raka-migrate, .env, db/migrations
```

Alur update: push ke GitHub → di VPS jalankan `deploy.sh` (pull, build, migrasi, restart).

## Pemasangan pertama (sekali saja, sebagai root)

### 1. Paket dasar + zona waktu WIB

```bash
timedatectl set-timezone Asia/Jakarta
apt update && apt install -y git curl mysql-server ufw debian-keyring debian-archive-keyring apt-transport-https

# Go (versi di go.mod: 1.25+)
curl -fsSL https://go.dev/dl/go1.27.4.linux-amd64.tar.gz | tar -C /usr/local -xz
/usr/local/go/bin/go version

# Caddy (HTTPS otomatis)
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
apt update && apt install -y caddy
```

### 2. MySQL: WIB, hanya lokal, user khusus

```bash
printf "[mysqld]\ndefault-time-zone='+07:00'\nbind-address=127.0.0.1\n" > /etc/mysql/mysql.conf.d/raka.cnf
systemctl restart mysql
mysql -e "CREATE USER 'rakapos'@'localhost' IDENTIFIED BY 'PASSWORD_DB';
  GRANT ALL ON raka_pos.* TO 'rakapos'@'localhost'; FLUSH PRIVILEGES;"
```

### 3. Firewall

```bash
ufw allow OpenSSH && ufw allow 80 && ufw allow 443 && ufw --force enable
```

Kalau VPS punya firewall/security group di panel penyedia (Tencent Cloud, dll.), buka juga 80 dan 443 di sana.
Port **8080 dan 3306 jangan dibuka**.

### 4. Ambil kode dari GitHub (repo private → deploy key)

```bash
ssh-keygen -t ed25519 -N "" -f ~/.ssh/rakapos_deploy
cat ~/.ssh/rakapos_deploy.pub 
```

Salin isinya ke **GitHub → repo RakaPos → Settings → Deploy keys → Add deploy key** (read-only). Lalu:

```bash
printf "Host github.com\n  IdentityFile ~/.ssh/rakapos_deploy\n" >> ~/.ssh/config
useradd --system --home /opt/rakapos --shell /usr/sbin/nologin rakapos
mkdir -p /opt/rakapos/run
git clone git@github.com:Kaysky01/RakaPos.git /opt/rakapos/repo
```

### 5. Konfigurasi server

```bash
cat > /opt/rakapos/run/.env <<'EOF'
PORT=8080
ENV=production
DATABASE_URL=rakapos:PASSWORD_DB@tcp(127.0.0.1:3306)/raka_pos?parseTime=true&loc=Local&charset=utf8mb4
LOG_LEVEL=info
EOF
```

Ganti `PASSWORD_DB`. `JWT_SECRET` tidak perlu diisi: dengan `ENV=production` server membuatnya acak dan
menyimpannya ke `.env` saat pertama jalan.
  
### 6. Service + deploy pertama

```bash
cp /opt/rakapos/repo/installer/vps/raka-pos.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable raka-pos
bash /opt/rakapos/repo/installer/vps/deploy.sh
```

Harus berakhir dengan `Selesai: server jalan`. Database `raka_pos` dan tabelnya dibuat otomatis oleh migrasi.

### 7. HTTPS (setelah domain mengarah ke IP VPS)

```bash
cp /opt/rakapos/repo/installer/vps/Caddyfile /etc/caddy/Caddyfile
systemctl reload caddy
curl -s https://rakapos.my.id/health        # {"status":"ok"}
```

## Update versi baru

Di komputer developer: commit dan push ke GitHub. Lalu di VPS:

```bash
bash /opt/rakapos/repo/installer/vps/deploy.sh
```

Server berhenti ±2 detik saat restart. Aplikasi user tidak perlu dipasang ulang kecuali aplikasinya ikut berubah.

## Di komputer user

1. Pasang aplikasi Admin (pilih **Admin saja**, karena servernya sudah di VPS).
2. Di layar login klik **Ubah** pada baris Server, lalu isi `https://rakapos.my.id`.
3. Login `admin` / `admin123`, lalu **langsung ganti password** di Setting Daftar Akun.

## Log dan backup

```bash
journalctl -u raka-pos -n 100 -f            # log server

mkdir -p /var/backups/rakapos
echo '0 2 * * * root mysqldump raka_pos | gzip > /var/backups/rakapos/raka_pos-$(date +\%F).sql.gz && find /var/backups/rakapos -mtime +14 -delete' \
  > /etc/cron.d/rakapos-backup              # backup harian jam 02.00, simpan 14 hari
```
