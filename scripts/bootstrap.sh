#!/bin/sh
# Aşama 6.1 / 7.3 — selfhost sabit noktası. Uygulama `scripts/bootstrap.py`dedir (Windows dahil her ana makinede çalışır); bu betik geriye uyumluluk içindir.
# Kullanım: sh scripts/bootstrap.sh [--backend llvm|qbe] [--seed release|zig|<yol>] [--budget X] [--keep]
exec "${PYTHON:-python3}" "$(dirname "$0")/bootstrap.py" "$@"
