package sinkron

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"sync"
	"time"
)

// KunciTulis: transaksi offline yang sedang ditulis (RLock, middleware.ModeLokal) vs muat ulang data toko
// setelah sinkron balik (Lock) — muat ulang tidak boleh menghapus transaksi yang baru saja dibuat.
var KunciTulis sync.RWMutex

const tandaMuatUlang = "#muat_ulang"

func (k *klien) post(ctx context.Context, path string, body, out any) error {
	b, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, strings.TrimRight(k.server, "/")+"/api/v1/sinkron/"+path,
		bytes.NewReader(b))
	if err != nil {
		return err
	}
	req.Header.Set(HeaderKunci, k.kunci)
	req.Header.Set("Content-Type", "application/json")
	res, err := k.hc.Do(req)
	if err != nil {
		return fmt.Errorf("server online tidak terjangkau: %w", err)
	}
	defer res.Body.Close()
	isi, err := io.ReadAll(res.Body)
	if err != nil {
		return err
	}
	var w struct {
		Data  json.RawMessage `json:"data"`
		Error string          `json:"error"`
	}
	if err := json.Unmarshal(isi, &w); err != nil {
		return fmt.Errorf("jawaban server online tidak dikenal (%d)", res.StatusCode)
	}
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("server online menolak (%d): %s", res.StatusCode, w.Error)
	}
	return json.Unmarshal(w.Data, out)
}

// kirimAntrian: kirim transaksi offline berurutan. ID yang dibuat offline diganti ID online (antrian_peta)
// sebelum dikirim. Berhenti di gangguan jaringan/server (dicoba lagi siklus berikutnya); transaksi yang ditolak
// server online pindah ke daftar masalah di server online dan antrian lanjut.
func kirimAntrian(ctx context.Context, db *sql.DB, k *klien) (int, error) {
	peta, err := bacaPeta(ctx, db)
	if err != nil {
		return 0, err
	}
	terkirim := 0
	for {
		rows, err := db.QueryContext(ctx, `
			SELECT id, metode, rute, url, COALESCE(body, ''), COALESCE(respons, ''), user_id, user_nama, perangkat, created_at
			FROM antrian_offline WHERE terkirim_at IS NULL ORDER BY id LIMIT 100`)
		if err != nil {
			return terkirim, err
		}
		var daftar []ItemKirim
		for rows.Next() {
			var it ItemKirim
			var waktu time.Time
			if err := rows.Scan(&it.AntrianID, &it.Metode, &it.Rute, &it.URL, &it.Body, &it.ResponsLokal, &it.UserID,
				&it.UserNama, &it.Perangkat, &waktu); err != nil {
				rows.Close()
				return terkirim, err
			}
			it.Waktu = waktu.Format("2006-01-02 15:04:05.000")
			daftar = append(daftar, it)
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return terkirim, err
		}
		if len(daftar) == 0 {
			return terkirim, nil
		}
		for _, it := range daftar {
			for lokal, online := range peta {
				it.URL = strings.ReplaceAll(it.URL, lokal, online)
				it.Body = strings.ReplaceAll(it.Body, lokal, online)
			}
			var h HasilKirim
			if err := k.post(ctx, "kirim", it, &h); err != nil {
				return terkirim, err
			}
			if h.OK {
				lokal, online := idData([]byte(it.ResponsLokal)), idData(append(append([]byte(`{"data":`), h.Respons...), '}'))
				if lokal != "" && online != "" && lokal != online {
					if _, err := db.ExecContext(ctx, `INSERT INTO antrian_peta (lokal, online) VALUES (?, ?)
						ON DUPLICATE KEY UPDATE online = VALUES(online)`, lokal, online); err != nil {
						return terkirim, err
					}
					peta[lokal] = online
				}
			}
			var gagal any
			if !h.OK {
				gagal = h.Alasan
			}
			if _, err := db.ExecContext(ctx, `UPDATE antrian_offline SET terkirim_at = NOW(), gagal = ? WHERE id = ?`,
				gagal, it.AntrianID); err != nil {
				return terkirim, err
			}
			if _, err := db.ExecContext(ctx, `INSERT INTO sinkron_status (tabel, waktu) VALUES (?, 'ya')
				ON DUPLICATE KEY UPDATE waktu = 'ya'`, tandaMuatUlang); err != nil {
				return terkirim, err
			}
			terkirim++
		}
	}
}

func bacaPeta(ctx context.Context, db *sql.DB) (map[string]string, error) {
	rows, err := db.QueryContext(ctx, `SELECT lokal, online FROM antrian_peta`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	peta := map[string]string{}
	for rows.Next() {
		var l, o string
		if err := rows.Scan(&l, &o); err != nil {
			return nil, err
		}
		peta[l] = o
	}
	return peta, rows.Err()
}

// muatUlangToko: setelah semua transaksi offline terkirim, data transaksi toko di server lokal dikosongkan lalu
// ditarik ulang dari server online (yang sekarang sudah berisi transaksi offline dengan ID online), sehingga
// tidak ada data dobel. Dijalankan hanya kalau ada tanda muat ulang dan antrian benar-benar kosong.
func muatUlangToko(ctx context.Context, db *sql.DB) error {
	var tanda string
	err := db.QueryRowContext(ctx, `SELECT waktu FROM sinkron_status WHERE tabel = ?`, tandaMuatUlang).Scan(&tanda)
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	KunciTulis.Lock()
	defer KunciTulis.Unlock()
	var sisa int
	if err := db.QueryRowContext(ctx, `SELECT COUNT(*) FROM antrian_offline WHERE terkirim_at IS NULL`).Scan(&sisa); err != nil || sisa > 0 {
		return err
	}
	conn, err := db.Conn(ctx)
	if err != nil {
		return err
	}
	defer conn.Close()
	if _, err := conn.ExecContext(ctx, `SET FOREIGN_KEY_CHECKS = 0`); err != nil {
		return err
	}
	defer conn.ExecContext(context.WithoutCancel(ctx), `SET FOREIGN_KEY_CHECKS = 1`)
	tx, err := conn.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var nama []any
	for _, t := range DaftarTabel {
		if !t.Transaksi {
			continue
		}
		if _, err := tx.ExecContext(ctx, "DELETE FROM `"+t.Nama+"`"); err != nil {
			return err
		}
		nama = append(nama, t.Nama)
	}
	nama = append(nama, tandaMuatUlang)
	if _, err := tx.ExecContext(ctx, `DELETE FROM sinkron_status WHERE tabel IN (`+
		strings.TrimSuffix(strings.Repeat("?, ", len(nama)), ", ")+`)`, nama...); err != nil {
		return err
	}
	if _, err := tx.ExecContext(ctx, `DELETE FROM antrian_peta`); err != nil {
		return err
	}
	return tx.Commit()
}
