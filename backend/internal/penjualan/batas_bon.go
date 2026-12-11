package penjualan

import (
	"context"
	"fmt"

	"github.com/rakapos/backend/internal/api"
	"github.com/rakapos/backend/internal/katalog"
)

// cekBatasBon (Setting batas BON CUSTOMER): bon baru senilai tambahan tidak boleh membuat hutang customer
// melebihi batas Rupiah, dan jumlah nota bon yang belum lunas tidak boleh melebihi batas nota. 0 = tanpa batas.
// Hutang dihitung dari semua toko (pelanggan bisa dipakai bersama satu regional), batasnya setelan toko ini.
// kecuali = nota yang sedang disahkan (sudah tersimpan, jangan dihitung dua kali).
func cekBatasBon(ctx context.Context, q katalog.Querier, storeID, customerID, kecuali string, tambahan int64) error {
	var batas, hutang int64
	var batasNota, nota int
	var nama string
	err := q.QueryRowContext(ctx, `
		SELECT s.batas_bon, s.batas_nota_bon, COALESCE(cu.nama, ''),
		       COALESCE((SELECT SUM(pj.sisa_hutang) FROM penjualan pj WHERE pj.customer_id = ?
		                 AND pj.status = 'bon' AND pj.sisa_hutang > 0 AND pj.deleted_at IS NULL AND pj.id <> ?), 0),
		       (SELECT COUNT(*) FROM penjualan pj WHERE pj.customer_id = ?
		                 AND pj.status = 'bon' AND pj.sisa_hutang > 0 AND pj.deleted_at IS NULL AND pj.id <> ?)
		FROM stores s LEFT JOIN customer cu ON cu.id = ?
		WHERE s.id = ?`, customerID, kecuali, customerID, kecuali, customerID, storeID).
		Scan(&batas, &batasNota, &nama, &hutang, &nota)
	if err != nil {
		return err
	}
	if batas > 0 && hutang+tambahan > batas {
		return api.BadRequest(fmt.Sprintf("Bon ditolak: hutang %s sudah %s, ditambah bon ini %s melebihi batas bon %s",
			nama, rp(hutang), rp(hutang+tambahan), rp(batas)))
	}
	if batasNota > 0 && nota+1 > batasNota {
		return api.BadRequest(fmt.Sprintf("Bon ditolak: %s masih punya %d nota bon belum lunas (batas %d nota)", nama, nota, batasNota))
	}
	return nil
}

// rp: 1500000 → "Rp 1.500.000".
func rp(n int64) string {
	neg := n < 0
	if neg {
		n = -n
	}
	s := fmt.Sprint(n)
	for i := len(s) - 3; i > 0; i -= 3 {
		s = s[:i] + "." + s[i:]
	}
	if neg {
		s = "-" + s
	}
	return "Rp " + s
}
