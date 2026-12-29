package middleware

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/rakapos/backend/internal/auth"
)

// semua: route boleh dibuka siapa pun yang sudah login (di toko yang aksesnya ia punya).
const semua = "*"

const (
	pPj = auth.PanelPenjualan
	pKs = auth.PanelKasir
	pLp = auth.PanelLaporan
	pPb = auth.PanelPembukuan
	pTr = auth.PanelTransaksi
	pHc = auth.PanelHutangCustomer
	pKt = auth.PanelKatalog
	pOd = auth.PanelOrder
	pNs = auth.PanelNotaSales
	pAt = auth.PanelAntarToko
	pKr = auth.PanelKaryawan
	pPg = auth.PanelPengaturan
	pKa = auth.PanelKelolaAkun
)

// izinRoute: panel mana saja (salah satu cukup) yang membuka route ini di toko yang sedang aktif.
// Pemilik boleh semua route. Route yang TIDAK ada di sini dan tidak ada di hanyaPemilik
// akan gagal di test, jadi route baru tidak bisa lupa diberi izin.
var izinRoute = map[string][]string{
	// Semua akun
	"GET /api/v1/auth/me":            {semua},
	"PUT /api/v1/auth/password":      {semua},
	"GET /api/v1/auth/toko":          {semua},
	"POST /api/v1/auth/toko":         {semua},
	"GET /api/v1/auth/panel":         {semua},
	"GET /api/v1/toko":               {semua},
	"GET /api/v1/toko/logo":          {semua},
	"GET /api/v1/karyawan/poin/saya": {semua},
	"GET /api/v1/master/:jenis":      {semua},

	// Penjualan (layar penjualan + layar pelanggan, bayar bon, retur customer)
	"GET /api/v1/customer":                   {pPj},
	"POST /api/v1/customer":                  {pPj, pLp, pPb, pHc},
	"GET /api/v1/penjualan/cari":             {pPj},
	"GET /api/v1/penjualan/barcode/:kode":    {pPj},
	"POST /api/v1/penjualan/kirim":           {pPj},
	"POST /api/v1/penjualan":                 {pPj},
	"GET /api/v1/tampilan/:terminal":         {pPj},
	"PUT /api/v1/tampilan/:terminal":         {pPj},
	"GET /api/v1/iklan":                      {pPj, pPg},
	"GET /api/v1/iklan/:id":                  {pPj, pPg},
	"GET /api/v1/hutang-customer":            {pPj, pHc},
	"GET /api/v1/hutang-customer/:id":        {pPj, pHc},
	"POST /api/v1/hutang-customer/:id/bayar": {pPj},
	"GET /api/v1/retur-customer":             {pPj, pPb},
	// Retur langsung hanya dari Pembukuan; layar penjualan mengirim permintaan yang di-ACC kasir.
	"POST /api/v1/retur-customer":          {pPb},
	"POST /api/v1/retur-customer/minta":    {pPj},
	"GET /api/v1/retur-customer/minta/:id": {pPj},

	// Daftar customer (dibuka dari Laporan / Pembukuan / Hutang Customer)
	"GET /api/v1/customer/:id/harga-terakhir": {pPj},
	"GET /api/v1/customer/kategori":           {pPj, pLp, pPb, pHc},
	"GET /api/v1/customer/daftar":             {pLp, pPb, pHc},
	"PUT /api/v1/customer/:id":                {pLp, pPb, pHc},
	"DELETE /api/v1/customer/:id":             {pLp, pPb, pHc},

	// Kasir
	"GET /api/v1/kasir/antrian":                {pKs},
	"POST /api/v1/kasir/:id/bayar":             {pKs},
	"POST /api/v1/kasir/:id/batal":             {pKs},
	"GET /api/v1/kasir/bayar-bon":              {pKs},
	"POST /api/v1/kasir/bayar-bon/:id/selesai": {pKs},
	"GET /api/v1/kasir/cetak-bon":              {pKs},
	"GET /api/v1/kasir/notifikasi":             {pKs},
	"GET /api/v1/kasir/retur":                  {pKs},
	"POST /api/v1/kasir/retur/:id/setujui":     {pKs},
	"POST /api/v1/kasir/retur/:id/tolak":       {pKs},
	"GET /api/v1/penjualan/:id":                {pKs, pTr, pPj},
	"GET /api/v1/pengeluaran":                  {pKs, pPb},
	"POST /api/v1/pengeluaran":                 {pKs, pPb},

	// Laporan
	"GET /api/v1/laporan":                     {pLp},
	"GET /api/v1/laporan/keseluruhan":         {pLp},
	"GET /api/v1/laporan/per-toko":            {pLp},
	"GET /api/v1/laporan/kinerja":             {pLp},
	"GET /api/v1/penarikan-saldo":             {pLp, pPb},
	"POST /api/v1/penarikan-saldo/:id/terima": {pLp, pPb},
	"DELETE /api/v1/penarikan-saldo/:id":      {pLp, pPb},

	// Pembukuan
	"GET /api/v1/pembukuan":                     {pPb},
	"POST /api/v1/penarikan-saldo":              {pPb},
	"DELETE /api/v1/pengeluaran/:id":            {pPb},
	"POST /api/v1/pengeluaran-karyawan":         {pPb},
	"DELETE /api/v1/pengeluaran-karyawan/:id":   {pPb},
	"POST /api/v1/pengeluaran-karyawan/harian":  {pPb},
	"GET /api/v1/pengeluaran-karyawan/karyawan": {pPb},

	// Transaksi
	"GET /api/v1/transaksi":             {pTr},
	"DELETE /api/v1/transaksi/:id":      {pTr},
	"DELETE /api/v1/transaksi/item/:id": {pTr},

	// Katalog Produk (sebagian juga dipakai Order Produk)
	"GET /api/v1/katalog":                       {pKt, pOd},
	"POST /api/v1/katalog/import":               {pKt},
	"POST /api/v1/produk":                       {pKt},
	"GET /api/v1/produk/:id":                    {pKt, pOd},
	"PUT /api/v1/produk/:id":                    {pKt},
	"DELETE /api/v1/produk/:id":                 {pKt},
	"POST /api/v1/produk/:id/gabung":            {pKt},
	"POST /api/v1/produk/:id/kelompok":          {pKt},
	"POST /api/v1/produk/:id/merk":              {pKt},
	"PUT /api/v1/produk-merk/:id":               {pKt, pOd},
	"DELETE /api/v1/produk-merk/:id":            {pKt},
	"POST /api/v1/produk-merk/:id/stok":         {pKt},
	"GET /api/v1/produk-merk/:id/barcode-saran": {pKt},
	"PUT /api/v1/stok/:id":                      {pKt},
	"DELETE /api/v1/stok/:id":                   {pKt},
	"PUT /api/v1/kelompok/:id":                  {pKt, pOd},
	"DELETE /api/v1/kelompok/:id":               {pKt},
	"POST /api/v1/master/:jenis":                {pKt},
	"GET /api/v1/master/:jenis/kode-saran":      {pKt},
	"PUT /api/v1/master/:jenis/:id":             {pKt},
	"DELETE /api/v1/master/:jenis/:id":          {pKt},
	"GET /api/v1/harga-pasaran":                 {pKt},
	"POST /api/v1/harga-pasaran/update":         {pKt},
	"GET /api/v1/harga-pasaran/usulan":          {pKt},
	"POST /api/v1/harga-pasaran/usulan":         {pKt},
	"GET /api/v1/setting/harga-pasaran":         {pKt},
	"GET /api/v1/setting/harga-modal":           {pKt},
	"PUT /api/v1/setting/harga-modal":           {pKt},
	"POST /api/v1/harga-modal/massal":           {pKt},
	"PUT /api/v1/setting/harga-pasaran":         {pKt},
	"GET /api/v1/setting/stok-ideal":            {pKt},
	"PUT /api/v1/setting/stok-ideal":            {pKt},
	"GET /api/v1/stok-ideal":                    {pKt},
	"GET /api/v1/stok-opname":                   {pKt},
	"POST /api/v1/stok-opname":                  {pKt},
	"GET /api/v1/stok-opname/:id":               {pKt},
	"PUT /api/v1/stok-opname/:id":               {pKt},
	"POST /api/v1/stok-opname/:id/batal":        {pKt},
	"POST /api/v1/stok-opname/:id/selesai":      {pKt},
	"GET /api/v1/retur-sales":                   {pKt, pOd, pNs},
	"POST /api/v1/retur-sales":                  {pKt, pOd, pNs},

	// Order Produk
	"GET /api/v1/order":                   {pOd},
	"POST /api/v1/order":                  {pOd},
	"DELETE /api/v1/order/:id":            {pOd},
	"POST /api/v1/order/:id/terima":       {pOd},
	"PUT /api/v1/order-item/:id":          {pOd},
	"DELETE /api/v1/order-item/:id":       {pOd},
	"GET /api/v1/order/pernah/:sales":     {pOd},
	"GET /api/v1/order/riwayat-modal/:pm": {pOd},

	// Antar Toko (kirim pusat -> cabang, terima di cabang). Daftar cabang tujuan juga dipakai Order Produk.
	"GET /api/v1/antar-toko/tujuan":                {pAt, pOd},
	"GET /api/v1/antar-toko":                       {pAt},
	"GET /api/v1/antar-toko/:id":                   {pAt, pLp}, // Laporan: klik baris pengiriman/penerimaan → detail barang
	"POST /api/v1/antar-toko":                      {pAt},
	"POST /api/v1/antar-toko/:id/terima":           {pAt},
	"POST /api/v1/antar-toko/:id/batal":            {pAt},
	"PUT /api/v1/antar-toko/:id/info":              {pAt},
	"GET /api/v1/antar-toko/list-orderan":          {pAt},
	"GET /api/v1/antar-toko/stok-regional/:pm":     {pAt},
	"GET /api/v1/antar-toko/permintaan":            {pAt},
	"POST /api/v1/antar-toko/permintaan":           {pAt},
	"POST /api/v1/antar-toko/permintaan/:id/batal": {pAt},
	"POST /api/v1/antar-toko/permintaan/kirim":     {pAt},
	"POST /api/v1/antar-toko/retur":                {pAt},
	"GET /api/v1/antar-toko/draft":                 {pAt},
	"POST /api/v1/antar-toko/draft":                {pAt},
	"POST /api/v1/antar-toko/draft/import":         {pAt},
	"POST /api/v1/antar-toko/draft/laba":           {pAt},
	"POST /api/v1/antar-toko/draft/kirim":          {pAt},
	"PUT /api/v1/antar-toko/draft/:id":             {pAt},
	"DELETE /api/v1/antar-toko/draft/:id":          {pAt},
	"GET /api/v1/antar-toko/barang":                {pAt},
	"GET /api/v1/antar-toko/laba-massal":           {pAt},
	"PUT /api/v1/antar-toko/laba-massal":           {pAt},
	"DELETE /api/v1/antar-toko/laba-massal/:id":    {pAt},

	// Nota Sales
	"GET /api/v1/nota-sales":            {pNs},
	"GET /api/v1/nota-sales/:id":        {pNs, pKs, pLp}, // Laporan KAS: klik pembayaran nota sales → detail barang
	"POST /api/v1/nota-sales/:id/bayar": {pNs, pKs},

	// Karyawan
	"GET /api/v1/karyawan/poin":             {pKr},
	"PUT /api/v1/karyawan/poin":             {pKr},
	"GET /api/v1/poin/setting":              {pKr},
	"PUT /api/v1/poin/setting":              {pKr},
	"POST /api/v1/poin/perhitungan":         {pKr},
	"DELETE /api/v1/poin/perhitungan/:id":   {pKr},
	"GET /api/v1/recycle-bin":               {pPg},
	"GET /api/v1/history-login":             {pPg, pKa},
	"GET /api/v1/penjualan-bersihkan":       {pPg},
	"POST /api/v1/penjualan-bersihkan":      {pPg},
	"POST /api/v1/recycle-bin/:id/pulihkan": {pPg},
	"DELETE /api/v1/recycle-bin/:id":        {pPg},
	"PUT /api/v1/karyawan/:id/gaji":         {pKr},
	"POST /api/v1/karyawan":                 {pKr},
	"GET /api/v1/karyawan/:id":              {pKr},
	"PUT /api/v1/karyawan/:id":              {pKr},
	"DELETE /api/v1/karyawan/:id":           {pKr},
	"POST /api/v1/karyawan/:id/bayar-gaji":  {pKr},
	"PUT /api/v1/kehadiran/:id/potong":      {pKr},

	// Pengaturan toko ini
	"PUT /api/v1/toko":                     {pPg},
	"PUT /api/v1/toko/komputer":            {pPg},
	"PUT /api/v1/toko/logo":                {pPg},
	"DELETE /api/v1/toko/logo":             {pPg},
	"PUT /api/v1/toko/penjualan":           {pPg},
	"POST /api/v1/iklan":                   {pPg},
	"DELETE /api/v1/iklan/:id":             {pPg},
	"GET /api/v1/setting/barcode":          {pPg},
	"PUT /api/v1/setting/barcode":          {pPg},
	"POST /api/v1/setting/barcode/samakan": {pPg},
	"GET /api/v1/setting/kode-harga":       {pPg},
	"PUT /api/v1/setting/kode-harga":       {pPg},
	"PUT /api/v1/setting/pembulatan-modal": {pPg, pKt},
	"GET /api/v1/kelompok-toko":            {pPg},

	// Kelola Akun (akun & akses di toko yang sedang aktif)
	"GET /api/v1/akun":                        {pKa},
	"POST /api/v1/akun":                       {pKa},
	"PUT /api/v1/akun/:id":                    {pKa},
	"DELETE /api/v1/akun/:id":                 {pKa},
	"GET /api/v1/server-lokal":                {pPg},
	"POST /api/v1/server-lokal":               {pPg},
	"DELETE /api/v1/server-lokal/:id":         {pPg},
	"GET /api/v1/sinkron-masalah/ringkas":     {pKa, pKt},
	"GET /api/v1/sinkron-masalah":             {pKa},
	"POST /api/v1/sinkron-masalah/:id/coba":   {pKa},
	"POST /api/v1/sinkron-masalah/:id/lewati": {pKa},
	"GET /api/v1/stok-minus":                  {pKa, pKt},
	"POST /api/v1/stok-minus/:id/selesai":     {pKa, pKt},
	"GET /api/v1/riwayat":                     {pKa},
	"GET /api/v1/akun/:id/akses":              {pKa},
	"PUT /api/v1/akun/:id/akses":              {pKa},
}

// hanyaPemilik: route yang sengaja hanya untuk pemilik (kelola toko pusat/cabang).
var hanyaPemilik = []string{
	"PUT /api/v1/kelompok-toko",
	"POST /api/v1/kelompok-toko/cabang",
	"PUT /api/v1/kelompok-toko/cabang/:id",
	"GET /api/v1/kelola-toko",
	"POST /api/v1/kelola-toko",
	"PUT /api/v1/kelola-toko/:id",
	"DELETE /api/v1/kelola-toko/:id",
	"PUT /api/v1/kelola-toko/regional/:id",
	// Halaman Semua Toko: data seluruh toko & regional.
	"GET /api/v1/semua-toko/ringkasan",
	"GET /api/v1/semua-toko/stok",
	"GET /api/v1/semua-toko/kiriman",
}

// Izin menolak (403) akun yang tidak punya panel untuk route ini di toko yang sedang aktif.
func Izin() gin.HandlerFunc {
	return func(c *gin.Context) {
		if c.GetBool("pemilik") {
			c.Next()
			return
		}
		p, _ := c.Get("panel")
		panel, _ := p.(map[string]bool)
		for _, perlu := range izinRoute[c.Request.Method+" "+c.FullPath()] {
			if perlu == semua || panel[perlu] {
				c.Next()
				return
			}
		}
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "Akun Anda tidak punya akses ke fitur ini di toko ini"})
	}
}

// IzinKeys dipakai test: semua route yang punya izin panel.
func IzinKeys() []string {
	out := make([]string, 0, len(izinRoute))
	for k := range izinRoute {
		out = append(out, k)
	}
	return out
}

// HanyaPemilik dipakai test: route khusus pemilik.
func HanyaPemilik() []string { return hanyaPemilik }

// PanelRoute dipakai test: panel yang membuka route.
func PanelRoute(k string) []string { return izinRoute[k] }
