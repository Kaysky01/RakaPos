package auth

// Tiga peran = tiga aplikasi (installer): Admin (menu utama), Kasir, Penjualan.
const (
	RoleAdmin     = "admin"
	RoleKasir     = "kasir"
	RolePenjualan = "penjualan"
)

func PeranValid(role string) bool {
	return role == RoleAdmin || role == RoleKasir || role == RolePenjualan
}
