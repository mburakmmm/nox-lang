# Faz F1 dize probları

`bench.nox` ve C/Go/Rust eşleri aynı vakaları (`BENCH\t<ad>\t<ms>\t<checksum>`) basar. Spesifikasyon §3.662.

```bash
noxc build -o snox bench.nox
cc -O2 -o sc bench.c
go build -o sgo bench.go
rustc -O -o srs bench.rs
python3 med.py snox,sc,sgo,srs 9
```

`med.py` her vakanın medyanını ve ilk ikilinin diğerlerinin en iyisine oranını yazar.
