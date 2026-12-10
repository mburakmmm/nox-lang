#!/usr/bin/env bash
# Yerel ön kontrol: CI'ın "Dokümanlar" işindeki TÜM denetimleri `git push`tan önce çalıştırır (v2.1.195 ve 2.2.0-rc.1 bunları atladığı için CI kırmızı çıktı).
# Gerekenler: zig-out/bin/noxc (önce `zig build`), python3 + pyyaml + markdown + pygments (`python3 -m venv /tmp/dv && /tmp/dv/bin/pip install pyyaml markdown pygments`; PYTHON=/tmp/dv/bin/python ile verin).
# Kullanım: scripts/precheck.sh        (ilk hatada durur; yeşilse "PRECHECK GREEN" yazar)
set -euo pipefail
cd "$(dirname "$0")/.."
PY="${PYTHON:-python3}"
step() { echo; echo "== $* =="; }
[ -x zig-out/bin/noxc ] || { echo "zig-out/bin/noxc yok: önce 'zig build'" >&2; exit 1; }

step "kod grafı yenile (graphify, arka planda ~15 sn; yoksa sessizce atlanır)"; sh scripts/graphify_refresh.sh || true
step "iş akışı YAML geçerliliği (.github/workflows)";        "$PY" scripts/check_workflows.py
step "dokümanlar (bağlantılar + kod blokları + toc)";  "$PY" scripts/check_docs.py
step "global durum izin listesi";                       "$PY" scripts/check_global_state.py
step "belge sözleşmesi (sürümler, hedefler)";           "$PY" scripts/check_doc_contracts.py
step "ayrılmış semboller";                              "$PY" scripts/check_reserved_symbols.py; "$PY" scripts/gen_reserved_symbol_fixture.py --check
step "fixture kaydı (yeni codegen_cases fixture'ı bir test dosyasında anılmalı)"; "$PY" scripts/check_fixture_registration.py
step "selfhost/lexer.nox güncel mi (token türleri, anahtar sözcükler, Unicode tabloları)"; "$PY" scripts/gen_selfhost_lexer.py --check
step "selfhost/ast_schema.nox güncel mi (ast.zig yansımasından)"; "$PY" scripts/gen_selfhost_ast.py --check
step "selfhost/parser.nox güncel mi (parser.nox.in + token/AST şeması)"; "$PY" scripts/gen_selfhost_parser.py --check
step "WASM http stub uyumu";                            "$PY" scripts/check_wasm_http_stubs.py
step "WASM ABI tablosu eksiksizliği";                    "$PY" scripts/check_wasm_abi_table.py
step "WASM ABI tablosu güncel mi (gen_wasm_abi.py)";       "$PY" scripts/gen_wasm_abi.py --check
step "Kod üreteci ↔ çalışma zamanı imza uyumu";          "$PY" scripts/check_runtime_call_abi.py
step "fixture oracle (R1-P1.10)";                         "$PY" scripts/fixture_oracle.py
step "Zig sonuç-konumu örtüşmesi (R1-P1.7d)";            "$PY" scripts/check_zig_result_alias.py
step "native-runtime ABI manifesti güncel mi (symbols/layout.tsv)"; "$PY" scripts/gen_runtime_abi_manifest.py --check
step "native-runtime leaf kapısı (P01-P06, olumsuz fixture'lar)"; "$PY" scripts/runtime_leaf_audit.py suite
step "araç-disiplini zorlaması (rtk/graphify/qrun hook'ları, yerel)"; "$PY" scripts/hooks/verify_enforcement.py
step "Host ABI bağlam yalıtımı (host.zig dosya-seviyesi var yok)"; "$PY" scripts/check_host_isolation.py
step "Host ABI düzen kapısı (nox_host.h v3-rc: _Static_assert, C11 + C++)"; if command -v clang >/dev/null 2>&1; then clang -std=c11 -Wall -Werror -fsyntax-only -I include tests/compat/host_abi/abi_layout.c && clang++ -std=c++17 -fsyntax-only -x c++ -I include include/nox_host.h; else echo "clang yok: atlandı"; fi
step "SBOM üreteci";                                    "$PY" scripts/gen_sbom.py --check v0.0.0-ci
step "hizmetler tip denetimi";                          zig-out/bin/noxc check services/noxpkg/main.nox
(cd services/noxlang-site && ../../zig-out/bin/noxc fetch >/dev/null && ../../zig-out/bin/noxc check main.nox)
step "site üretimi";                                    "$PY" scripts/build_site.py --verify
echo; echo "PRECHECK GREEN"
