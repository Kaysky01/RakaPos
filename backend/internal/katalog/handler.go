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
	r.POST("/master/:jenis", h.simpanMaster)
	r.PUT("/master/:jenis/:id", h.simpanMaster)
	r.DELETE("/master/:jenis/:id", h.hapusMaster)

	r.GET("/katalog", h.listKatalog)

	r.POST("/produk", h.simpanProduk)
	r.GET("/produk/:id", h.getProduk)
	r.PUT("/produk/:id", h.simpanProduk)
	r.DELETE("/produk/:id", h.hapusProduk)

	r.POST("/produk/:id/merk", h.tambahMerk)
	r.PUT("/produk-merk/:id", h.ubahMerk)
	r.DELETE("/produk-merk/:id", h.hapusMerk)

	r.POST("/produk/:id/kelompok", h.tambahKelompok)
	r.PUT("/kelompok/:id", h.ubahKelompok)
	r.DELETE("/kelompok/:id", h.hapusKelompok)

	r.POST("/produk-merk/:id/stok", h.tambahStok)
	r.PUT("/stok/:id", h.ubahStok)
	r.DELETE("/stok/:id", h.hapusStok)

	r.GET("/harga-pasaran", h.listHargaPasaran)
	r.GET("/stok-ideal", h.listStokIdeal)
	r.GET("/setting/stok-ideal", h.getSettingStokIdeal)
	r.PUT("/setting/stok-ideal", h.putSettingStokIdeal)
	r.GET("/setting/barcode", h.getAturanBarcode)
	r.PUT("/setting/barcode", h.putAturanBarcode)
	r.POST("/setting/barcode/samakan", h.samakanKode)
}
