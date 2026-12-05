package api

import (
	"fmt"
	"strings"
	"time"
)

// NilaiTeks: nilai kolom hasil scan ke `any` sebagai teks yang bisa dimasukkan lagi ke MySQL.
// Dengan parseTime=true driver mengembalikan time.Time; tanpa format ini hasilnya RFC3339 ("...T...Z")
// yang ditolak kolom DATETIME. DATE ditulis tanpa jam. nil = NULL.
func NilaiTeks(v any, tipeDB string) *string {
	var s string
	switch x := v.(type) {
	case nil:
		return nil
	case []byte:
		s = string(x)
	case time.Time:
		if strings.EqualFold(tipeDB, "DATE") {
			s = x.Format("2006-01-02")
		} else {
			s = x.Format("2006-01-02 15:04:05.999999")
		}
	default:
		s = fmt.Sprint(x)
	}
	return &s
}
