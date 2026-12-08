#!/bin/sh
# noxc-nightly kod üreteci farksal regresyonu (Aşama 4, `ck_regress.sh` ile aynı iş modeli): Zig codegen ↔ Nox codegen (`selfhost/codegen.nox`).
# Kullanım: sh scripts/cg_regress.sh [--quick] [çıktı_dizini] [program_sayısı]   (önkoşul: `zig build nightly`)
#   --quick: kip başına 200 üretilmiş program (geliştirme döngüsü); varsayılan 1500 (yayın öncesi). JOBS=N paralellik (varsayılan: çekirdek sayısı).
#   CG_STRICT=1: `unsupported>0` da hata (kapanış dilimi 4.11'den sonra varsayılan olacak; o zamana dek Nox codegen'in kapsamadığı modül Zig'e düşer).
# Kapı (her iş): çıkış 0, `diff=0 nox_err=0`; `--per-fn` işlerinde ayrıca `fn_diff=0 fn_extra=0 header_diff=0 decl_diff=0`.
# 4.0 kapısı (`main` işleri): `tests/fixtures/cg_main/m_*.nox` HER dosyada `$main` üretilir ve eşleşir (fn_nox = fn_matched = dosya sayısı), iki backend;
#   `u_*.nox` (varsa) kapsam dışı kalır (fn_nox=0) — yanlış üretim yerine `why` vermesi mutasyon güvencesidir.
#   Tur J (v2.2.175): `main m` işlerinde ayrıca `unsupported=0` (tüm korpus kapsandı; kapsam dışı yeni bir yol gerilemedir).
cd "$(dirname "$0")/.." || exit 1
BIN=./zig-out/bin/noxc-nightly
# 4.2a sınıf kapısının kalıpları (`cg-diff --expect`): her dilim kendi öğelerini ekler.
CLASS_EXPECT="--expect '*_release' --expect '*_vtable' --expect '*_trace' --expect '*_gc_free' --expect '__nox_classname_*' --expect nox_class_release_dispatch --expect nox_class_name_dispatch --expect nox_trace_dispatch --expect nox_gc_free_dispatch"

if [ "${1:-}" = "--job" ]; then
  no="$2"
  label=$(cat "$JOBDIR/$no.label")
  out=$(sh "$JOBDIR/$no.cmd" 2>&1)
  st=$?
  printf '%s\n%s\n%s\n' "$label" "$st" "$out" > "$RES/$no.txt"
  exit 0
fi

N=1500
if [ "${1:-}" = "--quick" ]; then N=200; shift; fi
OUT=${1:-${TMPDIR:-/tmp}/cg_regress}
N=${2:-$N}
JOBS=${JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)}
RES="$OUT/res"
JOBDIR="$OUT/jobs"
rm -rf "$RES" "$JOBDIR"
mkdir -p "$RES" "$JOBDIR" || exit 1
export RES JOBDIR
rc=0
t0=$(date +%s)

# Özet satırından `ad=sayı` değeri.
field() {
  printf '%s\n' "$1" | grep '^cg-diff: ' | tail -n 1 | tr ' ' '\n' | sed -n "s/^$2=//p"
}

check_out() {
  label="$1"
  st="$2"
  out="$3"
  summ=$(printf '%s\n' "$out" | grep '^cg-diff: ' | tail -n 1)
  echo "$label: ${summ:-<özet yok>}"
  if [ "$st" -ne 0 ] || [ -z "$summ" ]; then
    rc=1
    printf '%s\n' "$out" | grep -v '^cg-diff: ' | head -n 6
    return
  fi
  case "$summ" in
    "cg-diff: OK "*) return ;;
  esac
  for k in diff nox_err; do
    v=$(field "$out" "$k")
    if [ "${v:-x}" != 0 ]; then rc=1; echo "  $k=$v"; fi
  done
  case "$summ" in
    *fn_zig=*)
      for k in fn_diff fn_extra header_diff decl_diff data_diff; do
        v=$(field "$out" "$k")
        if [ "${v:-x}" != 0 ]; then rc=1; echo "  $k=$v"; fi
      done ;;
  esac
  if [ "${CG_STRICT:-0}" = 1 ] && [ "$(field "$out" unsupported)" != 0 ]; then
    rc=1
    echo "  unsupported>0 (CG_STRICT=1)"
  fi
  case "$label" in
    "main m "*|"main reflect "*|"class "*|"classeq "*)
      case "$label" in "main m "*)
        if [ "$(field "$out" unsupported)" != 0 ]; then rc=1; echo "  main m: unsupported=$(field "$out" unsupported)"; fi ;;
      esac
      # `--expect`: kalıba uyan Zig işlev/verilerinin HEPSİ Nox'ta üretilmeli (4.1: m_* dosyalarında `$main`; 4.2: sınıf makinesi).
      if [ "$(field "$out" missing)" != 0 ]; then
        rc=1
        echo "  eksik öğe: missing=$(field "$out" missing) (--list ile adları görün)"
      fi ;;
    "main u "*)
      want=$(ls tests/fixtures/cg_main/u_*.nox | wc -l | tr -d ' ')
      if [ "$(field "$out" missing)" != "$want" ]; then
        rc=1
        echo "  u_* dosyalarında \$main kapsam dışı kalmalı (missing=$want beklenir)"
      fi ;;
    "analysis"*|"explain"*)
      # 4.4a-1: analiz her modülde tam üretilmeli (kapsam dışı yok).
      if [ "$(field "$out" unsupported)" != 0 ]; then
        rc=1
        echo "  analysis: unsupported=$(field "$out" unsupported)"
      fi ;;
  esac
}

jobno=0
LONG=""
add_job() {
  jobno=$((jobno + 1))
  no=$(printf '%03d' "$jobno")
  printf '%s\n' "$1" > "$JOBDIR/$no.label"
  printf '%s\n' "$2" > "$JOBDIR/$no.cmd"
  case "$1" in repo*|gen*) LONG="$LONG $no" ;; esac
}

add_job "selftest" "$BIN cg-diff selftest"
# 4.1: dikiş farksalı (Zig `Codegen.qbe*` ↔ Nox dikişi; QBE, QBE+M:N, LLVM) — birkaç tohum.
for s in 1 2 3 4; do
  add_job "seam $s" "$BIN cg-diff seam $((N * 20)) $s"
done
for bk in qbe llvm; do
  # 4.6b/4.6c/4.7: `$main_body` (async), `zf_*` işlev gövdeleri (4.6c), `Zm*` metod gövdeleri (4.6d), `zc_*`/`Zc*` tüketen klonlar (4.6e), `za_*`/`Za*` tur A, `zb_*`/`closure_zb_*` tur B, `zr_*`/`Zr*`/`zs_*`/`Zs*` tur C, `zd_*`/`Zd*`/`zx_*`/`zp_*` tur D ve globals sentetikleri (`$nox_init_globals`/`$nox_globals_alloc`/`$nox_deinit_globals`, havuz ginit/gdeinit) da zorunlu.
  add_job "main m $bk" "$BIN cg-diff ir --per-fn --summary --expect main --expect main_body --expect nox_init_globals --expect nox_deinit_globals --expect nox_globals_alloc --expect 'main_pool_g*' --expect 'zf_*' --expect 'Zm*' --expect 'zc_*' --expect 'Zc*' --expect 'za_*' --expect 'Za*' --expect 'zb_*' --expect 'closure_zb_*' --expect 'zr_*' --expect 'Zr*' --expect 'zs_*' --expect 'Zs*' --expect 'zd_*' --expect 'Zd*' --expect 'zx_*' --expect 'zp_*' --expect 'ze_*' --expect 'Ze*' --expect 'closure_ze_*' --expect 'nox_publish_*' --expect '*_eq_raw' --expect 'zg_*' --expect 'Zg*' --expect 'zh_*' --expect 'Zh*' --expect 'zi_*' --expect 'Zi*' --expect 'closure_zi_*' --expect 'spawn_wrap_*' --expect '*__cbtramp*' --expect '*__clotramp' --expect 'zj_*' --expect 'Zj*' --expect 'closure_zj_*' --expect 'pool_run_wrap_*' --expect 'http_serve_*' --backend $bk tests/fixtures/cg_main/m_*.nox"
  # Tur G/H: işlev değeri trampolinleri + yansıma tabloları/erişimcileri (dekoratörlü modüller ve `nox.reflect` meta tabloları dahil).
  add_job "main reflect $bk" "$BIN cg-diff ir --per-fn --summary --expect '__nox_reflect_*' --expect '*__fnval' --expect '*__fnval_release' --expect '__nox_dec*' --expect '__nox_class_*' --backend $bk tests/fixtures/cg_main/m_*.nox"
  # Tur J (v2.2.175): korpusta kapsam dışı `$main` kalmadı; `u_*` kapısı yalnız böyle bir dosya varsa koşar.
  ls tests/fixtures/cg_main/u_*.nox >/dev/null 2>&1 && add_job "main u $bk" "$BIN cg-diff ir --per-fn --summary --expect main --backend $bk tests/fixtures/cg_main/u_*.nox"
  # 4.2a: sınıf makinesi (release + vtable + sınıf adı/release dispatch + List_*_release) — sınıf fixture'ları + prelude (her dosyada).
  add_job "class $bk" "$BIN cg-diff ir --per-fn --summary $CLASS_EXPECT --backend $bk tests/fixtures/cg_main/*.nox tests/fixtures/cg_class/*.nox"
  # 4.2c: `$X_eq` + `List_*_eq`/`Dict_*_eq` — async modüller hariç (paylaşımlı kilit analizi 4.7: `eq:dyn-share`).
  add_job "classeq $bk" "$BIN cg-diff ir --per-fn --summary --expect '*_eq' --backend $bk tests/fixtures/cg_main/m_*.nox tests/fixtures/cg_class/k_[!a]*.nox"
  # Modül kipi (üretim yolu): kapsam dışı modül `unsupported` sayılır; fark ya da Nox iç hatası olmamalı.
  add_job "module $bk" "$BIN cg-diff ir --summary --backend $bk tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
  # 4.9a (v2.2.177): kütüphane kipleri (`--lib` = `library_mode`, `--lib-split` = `--selfhost-obj`) tam modül bayt-birebir.
  add_job "lib $bk" "$BIN cg-diff ir --summary --lib --backend $bk tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
  add_job "libsplit $bk" "$BIN cg-diff ir --summary --lib-split --backend $bk tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
  # 4.9b (v2.2.178): `--host-abi` (modül adı = dosya adı; dışa aktarımları Nox kod üreteci kendisi toplar).
  # 4.10a (v2.2.179): `-g` (`dbgfile`/`dbgloc`; CLI `-g` QBE'ye zorlar, LLVM metni de aynı yönergeleri taşır).
  add_job "debug $bk" "$BIN cg-diff ir --summary -g --backend $bk tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
  # 4.10b (v2.2.180): çapraz hedefler (masaüstü: Windows; mobil: Android — LLVM `target triple`, denetleyici yapılandırması).
  add_job "target win $bk" "$BIN cg-diff ir --summary --target windows-x64 --backend $bk tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
  add_job "hostabi $bk" "$BIN cg-diff ir --summary --host-abi --backend $bk tests/compat/host_abi/*.nox tests/fixtures/cg_host/*.nox"
  add_job "fixtures $bk" "$BIN cg-diff ir --per-fn --summary --backend $bk tests/golden/codegen_cases/*.nox tests/golden/typecheck_cases/*.nox tests/fixtures/ck_close/*.nox"
  add_job "multimod $bk" "$BIN cg-diff ir --per-fn --summary --backend $bk tests/fixtures/ck_multimod/[me]_*.nox tests/fixtures/ck_exports/[oe]*.nox"
  add_job "repo $bk" "git ls-files '*.nox' | grep -v '^selfhost/' | xargs $BIN cg-diff ir --per-fn --summary --backend $bk"
done
# Aşama 7.4b (v2.2.219): `tests/golden/ir_snapshots` artık yayımlanan Nox kod üretecinin varsayılan IR'ını kilitler (`tests/suites/ir.suite`);
# Zig↔Nox parite kipi karşılaştırması bu dosyalar için yukarıdaki canlı `repo` işinde yapılır, `cg-diff snap` işi kaldırıldı.
# 4.4c-2/3: `explain` paritesi (yerel yığın/arena/ARC kararları + gerekçeleri + satırlar; v2.2.137'den beri `@derive` sentetiği dahil tüm depo).
add_job "explain" "$BIN cg-diff explain --summary tests/golden/ownership_cases/*.nox tests/fixtures/cg_call/*.nox tests/fixtures/cg_main/*.nox tests/fixtures/cg_class/*.nox"
add_job "explain repo" "git ls-files '*.nox' | grep -v '^selfhost/' | xargs $BIN cg-diff explain --summary"
# v2.2.137: denetleyici satır paritesi (`-g` `dbgloc`) — `@derive` sentetiği dosyaları.
add_job "ck lines derive" "$BIN ck-diff ir -g --summary tests/fixtures/ck_close/derive_*.nox tests/golden/codegen_cases/dataclass_derive.nox | sed -e 's/^ck-diff: ir/cg-diff: ckir/' -e 's/diff_ir=/diff=/'"
# 4.4a-1: çağrı analizi (`must_not_raise`/`heap_readonly`/özyineleme/satır içi) — dal fixture'ı + tüm depo korpusu (yalnız kurulum; ucuz).
add_job "analysis" "$BIN cg-diff analysis --summary tests/fixtures/cg_call/*.nox tests/fixtures/cg_main/*.nox tests/fixtures/cg_class/*.nox"
add_job "analysis repo" "git ls-files '*.nox' | grep -v '^selfhost/' | xargs $BIN cg-diff analysis --summary"
# 4.10c (v2.2.181): wasm (WASI + freestanding, i32 çağrı ABI'si) ve freestanding profili.
add_job "target wasi" "$BIN cg-diff ir --summary --target wasm32-wasi --backend llvm tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
add_job "target wasm-fs-threads" "$BIN cg-diff ir --summary --target wasm32-freestanding-threads --backend llvm tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
add_job "freestanding" "$BIN cg-diff ir --summary --freestanding --backend qbe tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox runtime/freestanding/x86_64/kernel_demo.nox"
add_job "target android" "$BIN cg-diff ir --summary --target android-arm64 --backend llvm tests/fixtures/cg_main/*.nox tests/golden/codegen_cases/*.nox"
# Üretilmiş programlar (`ck_gen.py` kipleri; tohumlar `ck_regress.sh`ten ayrı).
seed=400
for mode in "" --methods --closure --try --generic-fn; do
  seed=$((seed + 1))
  name=$(printf '%s' "$mode" | tr -d '-')
  [ -z "$name" ] && name=base
  dir="$OUT/gen_$name"
  add_job "gen $name" "rm -rf '$dir' && python3 scripts/ck_gen.py --out '$dir' --count $N --seed $seed $mode >/dev/null && $BIN cg-diff ir --per-fn --summary '$dir'/*.nox"
done
# `--codegen nox` uçtan uca: modül Nox kod üreteciyle üretilir (4.11a, v2.2.176: düşüş YOK) ve ikili beklenen çıktıyı verir. Geniş kapı: `python3 scripts/cg_e2e.py`.
add_job "build" "d='$OUT/build' && rm -rf \"\$d\" && mkdir -p \"\$d\" && $BIN build --codegen nox -o \"\$d/a\" tests/fixtures/cg_main/m_print_multi.nox 2>\"\$d/err\" && \"\$d/a\" > \"\$d/out\" && printf 'one\n2\nthree\n\n5\n' | cmp -s - \"\$d/out\" && ! grep -q 'falling back to the Zig code generator' \"\$d/err\" && echo 'cg-diff: build total=1 matched=1 diff=0 unsupported=0 nox_err=0'"

{ for no in $LONG; do echo "$no"; done; ls "$JOBDIR" | sed -n 's/\.cmd$//p' | grep -vxF -e x $(for no in $LONG; do printf -- '-e %s ' "$no"; done); } |
  xargs -n 1 -P "$JOBS" sh scripts/cg_regress.sh --job

for f in "$RES"/*.txt; do
  label=$(sed -n 1p "$f")
  st=$(sed -n 2p "$f")
  out=$(sed '1,2d' "$f")
  check_out "$label" "$st" "$out"
done
got=$(ls "$RES" | wc -l | tr -d ' ')
if [ "$got" -ne "$jobno" ]; then
  echo "cg_regress: $jobno işten yalnız $got sonuç üretti"
  rc=1
fi
echo "cg_regress: N=$N jobs=$JOBS süre=$(( $(date +%s) - t0 )) sn rc=$rc"
exit $rc
