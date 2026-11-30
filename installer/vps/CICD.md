# CI/CD RAKA POS (GitHub Actions)

Dua workflow di `.github/workflows/`:

| Workflow | Jalan saat | Isi |
|---|---|---|
| **Backend** (`backend.yml`) | push ke `main` yang mengubah `backend/**` (atau tombol *Run workflow*) | gofmt + vet → migrasi DB uji (MySQL) → `go test` (termasuk hak akses per peran) → build server Linux → upload ke VPS → backup DB → migrasi → ganti server → restart → cek health. Kalau server baru gagal start, otomatis kembali ke versi lama. |
| **Aplikasi Windows** (`aplikasi.yml`) | tombol *Run workflow*, atau push tag `v*` | Build Admin, Kasir, Penjualan di runner Windows → zip (+ runtime VC++) bisa diunduh dari tab Actions; dari tag juga dibuat GitHub Release. |

Pull request ke `main` hanya menjalankan test, tidak deploy.

## Pemasangan (sekali saja)

### 1. Kunci SSH khusus CI (di komputer developer)

```bash
ssh-keygen -t ed25519 -N "" -C "github-actions-rakapos" -f rakapos_ci
ssh-keyscan -p 22 IP_VPS > rakapos_ci_known_hosts
```

Hasilnya: `rakapos_ci` (private, rahasia), `rakapos_ci.pub` (public), `rakapos_ci_known_hosts`.

### 2. Di VPS (user `ubuntu`)

```bash
# izinkan kunci CI login sebagai ubuntu
mkdir -p ~/.ssh && chmod 700 ~/.ssh
echo "ISI rakapos_ci.pub" >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys

# CI butuh sudo tanpa password untuk restart service, lihat log, dan backup DB
sudo -n true && echo "sudo tanpa password: sudah bisa"
```

Kalau baris terakhir meminta password, batasi izinnya hanya untuk perintah yang dipakai CI:

```bash
echo 'ubuntu ALL=(root) NOPASSWD: /usr/bin/systemctl restart rakapos, /usr/bin/journalctl -u rakapos *, /usr/bin/mysqldump *' \
  | sudo tee /etc/sudoers.d/rakapos-ci
sudo chmod 440 /etc/sudoers.d/rakapos-ci && sudo visudo -c
```

### 3. Di GitHub: repo → Settings → Secrets and variables → Actions

**Secrets** (tab *Secrets*):

| Nama | Isi |
|---|---|
| `VPS_HOST` | IP atau domain VPS |
| `VPS_USER` | `ubuntu` |
| `VPS_SSH_KEY` | seluruh isi file `rakapos_ci` (private key, termasuk baris BEGIN/END) |
| `VPS_KNOWN_HOSTS` | seluruh isi file `rakapos_ci_known_hosts` |

**Variables** (tab *Variables*, semuanya opsional, isi kalau berbeda dari bawaan):

| Nama | Bawaan |
|---|---|
| `VPS_PORT` | `22` |
| `APP_DIR` | `/var/www/RakaPos/backend` |
| `SERVICE` | `rakapos` |
| `DB_NAME` | `raka` |
| `DOMAIN` | `rakapos.my.id` |

Setelah secret tersimpan, hapus file `rakapos_ci` dari komputer (atau simpan di tempat aman).

### 4. Uji pertama

GitHub → tab **Actions** → **Backend** → **Run workflow**. Harus hijau semua; job *deploy* berakhir dengan
`Selesai: server baru jalan.`

Opsional: Settings → Environments → **production** → *Required reviewers* supaya setiap deploy menunggu
persetujuan dulu.

## Sehari-hari

- Ubah backend → commit → push ke `main` → otomatis test & deploy (±3 menit). Lihat progres di tab Actions.
- Rilis aplikasi untuk customer: `git tag v1.0.1 && git push origin v1.0.1` → zip ada di GitHub Releases.
  Atau Actions → **Aplikasi Windows** → Run workflow → unduh *RakaPOS-aplikasi* di bagian Artifacts.

## Kalau deploy gagal

- Gagal di **test**: tidak ada yang diubah di VPS. Perbaiki kode, push lagi.
- Gagal di **migrasi**: server lama tetap jalan. Backup ada di `~/backup-rakapos/` di VPS.
- Server baru **tidak sehat**: otomatis kembali ke `rakapos.lama`. Migrasi yang sudah jalan tidak dibatalkan;
  pulihkan dari backup kalau perlu:
  `gunzip -c ~/backup-rakapos/raka-TANGGAL.sql.gz | sudo mysql raka`
- Log server: `sudo journalctl -u rakapos -n 100`
