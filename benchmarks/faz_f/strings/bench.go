package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

func report(name string, t0 time.Time, chk int64) {
	dt := float64(time.Since(t0).Nanoseconds()) / 1e6
	fmt.Printf("BENCH\t%s\t%.6f\t%d\n", name, dt, chk)
}

func main() {
	var sc int64 = 1
	if len(os.Args) > 1 {
		if v, err := strconv.ParseInt(os.Args[1], 10, 64); err == nil && v > 0 {
			sc = v
		}
	}
	n300k := int(300000 * sc)
	n500k := int64(500000 * sc)
	n2m := int64(2000000 * sc)

	t0 := time.Now()
	parts := make([]string, n300k)
	for i := 0; i < n300k; i++ {
		parts[i] = strconv.Itoa(i)
	}
	joined := strings.Join(parts, ",")
	report("str_join_300k", t0, int64(len(joined)))

	t0 = time.Now()
	var fsum int64 = 0
	for i := int64(0); i < n500k; i++ {
		fs := "user_" + strconv.FormatInt(i, 10) + ":val=" + strconv.FormatInt(i*3, 10)
		fsum = (fsum + int64(len(fs))) & 0x3FFFFFFF
	}
	report("str_fstring_500k", t0, fsum)

	asciiS := strings.Repeat("abcdefghij", 1000)
	alen := int64(len(asciiS))
	t0 = time.Now()
	var isum int64 = 0
	for i := int64(0); i < n2m; i++ {
		if asciiS[(i*7919)%alen] == 'a' {
			isum++
		}
	}
	report("str_index_ascii_2m", t0, isum)

	t0 = time.Now()
	utf8S := strings.Repeat("ğüşöçıİ🚀", 1250)
	var iu int64 = 0
	for r := int64(0); r < 50*sc; r++ {
		for _, ch := range utf8S {
			if ch == 'ğ' {
				iu++
			}
		}
	}
	report("str_iter_utf8_500k", t0, iu)

	t0 = time.Now()
	sp := strings.Split(joined, ",")
	rp := strings.ReplaceAll(joined, "12", "XY")
	up := strings.ToUpper(rp)
	lo := strings.ToLower(up)
	fd := int64(strings.Index(lo, "xy"))
	report("str_ops_large_text", t0, int64(len(sp))+int64(len(lo))+fd)
}
