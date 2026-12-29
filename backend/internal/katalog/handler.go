package katalog

import (
	"database/sql"

	"github.com/gin-gonic/gin"
)

type Handler struct {
	db *sql.DB
}

func NewHandler(db *sql.DB) *Handler {
	return &Handler{db: db}
}

func (h *Handler) Register(r gin.IRouter) {
	r.GET("/master/:jenis", h.listMaster)
	r.GET("/master/:jenis/kode-saran", h.kodeSaran)
	r.POST("/master/:jenis", h.simpanMaster)
	r.PUT("/master/:jenis/:id", h.simpanMaster)
	r.DELETE("/master/:jenis/:id", h.hapusMaster)

	r.GET("/katalog", h.listKatalog)
	r.GET("/semua-toko/stok", h.semuaStok)
	r.POST("/katalog/import", h.importKatalog)

	r.POST("/produk", h.simpanProduk)
	r.GET("/produk/:id", h.getProduk)
	r.PUT("/produk/:id", h.simpanProduk)
	r.DELETE("/produk/:id", h.hapusProduk)
	r.POST("/produk/:id/gabung", h.gabungProduk)

	r.POST("/produk/:id/merk", h.tambahMerk)
	r.PUT("/produk-merk/:id", h.ubahMerk)
	r.DELETE("/produk-merk/:id", h.hapusMerk)

	r.POST("/produk/:id/kelompok", h.tambahKelompok)
	r.PUT("/kelompok/:id", h.ubahKelompok)
	r.DELETE("/kelompok/:id", h.hapusKelompok)

	r.POST("/produk-merk/:id/stok", h.tambahStok)
	r.GET("/produk-merk/:id/barcode-saran", h.barcodeSaran)
	r.PUT("/stok/:id", h.ubahStok)
	r.DELETE("/stok/:id", h.hapusStok)

	r.GET("/stok-opname", h.listOpname)
	r.POST("/stok-opname", h.mulaiOpname)
	r.GET("/stok-opname/:id", h.getOpname)
	r.PUT("/stok-opname/:id", h.simpanOpname)
	r.POST("/stok-opname/:id/selesai", h.selesaiOpname)
	r.POST("/stok-opname/:id/batal", h.batalOpname)

	r.GET("/harga-pasaran", h.listHargaPasaran)
	r.GET("/stok-ideal", h.listStokIdeal)
	r.GET("/setting/harga-pasaran", h.getSettingHargaPasaran)
	r.PUT("/setting/harga-pasaran", h.putSettingHargaPasaran)
	r.POST("/harga-pasaran/update", h.updateHargaPasaran)
	r.GET("/harga-pasaran/usulan", h.listUsulanHargaPasaran)
	r.POST("/harga-pasaran/usulan", h.putusUsulanHargaPasaran)
	r.GET("/setting/stok-ideal", h.getSettingStokIdeal)
	r.PUT("/setting/stok-ideal", h.putSettingStokIdeal)
	r.GET("/setting/harga-modal", h.getSettingModal)
	r.PUT("/setting/harga-modal", h.putSettingModal)
	r.POST("/harga-modal/massal", h.modalMassal)
	r.GET("/setting/kode-harga", h.getKodeHarga)
	r.PUT("/setting/kode-harga", h.putKodeHarga)
	r.PUT("/setting/pembulatan-modal", h.putPembulatanModal)
	r.GET("/setting/barcode", h.getAturanBarcode)
	r.PUT("/setting/barcode", h.putAturanBarcode)
	r.POST("/setting/barcode/samakan", h.samakanKode)
}
