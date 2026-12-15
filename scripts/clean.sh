#!/bin/sh
# Yeniden üretilebilir derleme önbelleklerini siler (disk açmak için). Kaynak, .git, zig-out ve graphify-out'a DOKUNMAZ.
#   sh scripts/clean.sh            selfhost/.nox-build/cache + .zig-cache + zig-out-debug + ~/.cache/zig
#   sh scripts/clean.sh --dry-run  yalnız neyin ne kadar yer açacağını gösterir
#   sh scripts/clean.sh --worktrees  ek olarak .claude/worktrees altındaki, değişikliği ve main'de olmayan commit'i
#                                    OLMAYAN worktree'leri `git worktree remove` ile kaldırır (değişikliği olan atlanır)
# Sonraki ilk derleme önbelleksiz olduğu için daha uzun sürer. Derleme/test çalışırken çalıştırma.
set -eu
cd "$(dirname "$0")/.."

DRY=0
WT=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --worktrees) WT=1 ;;
    -h|--help) sed -n 2,7p "$0"; exit 0 ;;
    *) echo "clean.sh: unknown option '$a'" >&2; exit 2 ;;
  esac
done

rm_path() {
  [ -e "$1" ] || return 0
  sz=$(du -sh "$1" 2>/dev/null | cut -f1)
  if [ "$DRY" = 1 ]; then
    echo "would remove $1 ($sz)"
  else
    rm -rf "$1"
    echo "removed $1 ($sz)"
  fi
}

rm_path selfhost/.nox-build/cache
rm_path .zig-cache
rm_path zig-out-debug
rm_path "${HOME}/.cache/zig"

if [ "$WT" = 1 ] && [ -d .claude/worktrees ]; then
  for d in .claude/worktrees/*/; do
    [ -d "$d" ] || continue
    d=${d%/}
    br=$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
    dirty=$(git -C "$d" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
    ahead=0
    if [ -n "$br" ] && [ "$br" != "HEAD" ]; then
      ahead=$(git rev-list --count "main..$br" 2>/dev/null || echo 1)
    fi
    if [ "$dirty" != 0 ] || [ "$ahead" != 0 ]; then
      echo "kept $d (uncommitted: $dirty, commits not in main: $ahead)"
      continue
    fi
    sz=$(du -sh "$d" 2>/dev/null | cut -f1)
    if [ "$DRY" = 1 ]; then
      echo "would remove worktree $d ($sz)"
    else
      git worktree remove "$d"
      echo "removed worktree $d ($sz)"
    fi
  done
fi
