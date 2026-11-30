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

// BolehBuka: peran mana yang boleh login ke aplikasi mana. Admin boleh membuka ketiganya.
func BolehBuka(role, aplikasi string) bool {
	return role == RoleAdmin || role == aplikasi
}
