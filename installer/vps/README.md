# Deploy server RAKA POS ke VPS (aaPanel + GitHub)

Satu server di VPS. Aplikasi Admin, Kasir, dan Penjualan di komputer mana pun tersambung lewat internet ke
`https://rakapos.my.id`. Kalau internet putus, aplikasi tidak bisa dipakai (mode offline + sinkron belum dibuat).

Alur update: push ke GitHub → di VPS jalankan `deploy.sh` (pull, build, migrasi, restart).

```
/www/wwwroot/rakapos/repo   clone repo GitHub (kode sumber)
/www/wwwroot/rakapos/run    yang dijalankan: raka-server, raka-migrate, .env, db/migrations
```

## Pemasangan pertama (sekali saja)

Semua perintah di **aaPanel → Terminal** (sebagai root).

### 1. Zona waktu WIB

```bash
timedatectl set-timezone Asia/Jakarta
```

Lalu restart MySQL di **App Store → MySQL → Restart**. Laporan "hari ini" dan jam transaksi memakai jam server.

### 2. Go dan git

**Website → Go Project → SDK Manage**: pasang Go versi 1.25 ke atas. Lalu:

```bash
apt install -y git || yum install -y git
```

### 3. Akses repo GitHub (repo private) dengan deploy key

```bash
ssh-keygen -t ed25519 -N "" -f ~/.ssh/rakapos_deploy
cat ~/.ssh/rakapos_deploy.pub
```

Salin isinya ke **GitHub → repo RakaPos → Settings → Deploy keys → Add deploy key** (cukup *read-only*). Lalu:

```bash
cat >> ~/.ssh/config <<'EOF'
Host github.com
  IdentityFile ~/.ssh/rakapos_deploy
EOF
mkdir -p /www/wwwroot/rakapos
git clone git@github.com:Kaysky01/RakaPos.git /www/wwwroot/rakapos/repo
```

### 4. Database

**Databases → Add DB**: nama `raka_pos`, user `rakapos`, password kuat, akses *Local server*.

### 5. Konfigurasi server

```bash
mkdir -p /www/wwwroot/rakapos/run
cat > /www/wwwroot/rakapos/run/.env <<'EOF'
PORT=8080
ENV=production
DATABASE_URL=rakapos:PASSWORD_DB@tcp(127.0.0.1:3306)/raka_pos?parseTime=true&loc=Local&charset=utf8mb4&time_zone=%27%2B07%3A00%27
LOG_LEVEL=info
EOF
```

Ganti `PASSWORD_DB`. `JWT_SECRET` tidak perlu diisi: dengan `ENV=production` server membuatnya acak dan
menyimpannya ke `.env` saat pertama jalan.

### 6. Service + deploy pertama

```bash
cp /www/wwwroot/rakapos/repo/installer/vps/raka-pos.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable raka-pos
bash /www/wwwroot/rakapos/repo/installer/vps/deploy.sh
```

Harus berakhir dengan `Selesai: server jalan`.

### 7. Domain + HTTPS

1. **Website → Proxy Project → Add**: domain `rakapos.my.id`, target `http://127.0.0.1:8080`.
2. Di project itu: **SSL → Let's Encrypt**, lalu aktifkan **Force HTTPS**. Domain harus sudah mengarah ke IP VPS.
3. Firewall: port **80** dan **443** terbuka (aaPanel Security + firewall/security group Tencent Cloud).
   Port **8080 dan 3306 jangan dibuka** ke internet.
4. Cek di browser: `https://rakapos.my.id/health` harus menampilkan `{"status":"ok"}`.

## Update versi baru

Di komputer developer: commit dan push ke GitHub. Lalu di VPS:

```bash
bash /www/wwwroot/rakapos/repo/installer/vps/deploy.sh
```

Server berhenti sebentar (±2 detik) saat restart.

## Di komputer user

1. Pasang aplikasi Admin (pilih **Admin saja**, karena servernya sudah di VPS).
2. Di layar login klik **Ubah** pada baris Server, lalu isi `https://rakapos.my.id`.
3. Login `admin` / `admin123`, lalu **langsung ganti password** di Setting Daftar Akun.

## Log, backup

```bash
journalctl -u raka-pos -n 100 -f          # log server
```

Backup database: **Databases → Backup**, atau jadwalkan di **Cron → Backup Database** (harian, simpan 14).
