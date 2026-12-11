package katalog

import (
	"database/sql"
	"errors"

	"github.com/gin-gonic/gin"
	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/sampah"
)

// hapusKeSampah: potret baris (beserta turunannya) ke Recycle bin lalu jalankan hapus, dalam satu transaksi.
// judulSQL mengambil judul tampilan dari id. Kembalian sql.ErrNoRows kalau baris tidak ada.
func (h *Handler) hapusKeSampah(c *gin.Context, jenis, judulSQL, tabel, id, hapusSQL string, args ...any) error {
	tx, err := h.db.BeginTx(c, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var judul string
	if err := tx.QueryRowContext(c, judulSQL, id).Scan(&judul); err != nil {
		return err
	}
	if err := sampah.Simpan(c, tx, sampah.Info{StoreID: api.KatalogID(c), Jenis: jenis, Judul: judul,
		UserID: api.UserID(c), UserNama: c.GetString("nama")}, tabel, id); err != nil {
		return err
	}
	res, err := tx.ExecContext(c, hapusSQL, args...)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return sql.ErrNoRows
	}
	return tx.Commit()
}

func errTidakAda(err error) bool { return errors.Is(err, sql.ErrNoRows) }
