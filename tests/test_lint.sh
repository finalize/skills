#!/usr/bin/env bash
# 書き方の検査。スクリプトの構文（bash・sh・python3）と shellcheck、bash 3.2 の全角の罠、スキルの書き方（tests/check_skills.sh）。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/.." && pwd -P)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
cd "$repo" || exit 1

bash_scripts="install.sh skills/dispatch-tasks/scripts/*.sh tests/*.sh tests/fake/rex tests/fake/claude"
sh_scripts="skills/ask-codex/scripts/ask.sh tests/fake/codex tests/fake/mktemp"
python_scripts="skills/effective-tests/scripts/mutate.py"

# --- 構文。macOS の /bin/bash は 3.2
# shellcheck disable=SC2086 # 一覧を語に分けて、グロブも展開させる
for f in $bash_scripts; do
  if /bin/bash -n "$f" 2>/dev/null; then ok "bash -n $f"; else ng "bash -n $f"; fi
done
# shellcheck disable=SC2086
for f in $sh_scripts; do
  if /bin/sh -n "$f" 2>/dev/null; then ok "sh -n $f"; else ng "sh -n $f"; fi
done
for f in $python_scripts; do
  if python3 -c 'import ast, sys; ast.parse(open(sys.argv[1], encoding="utf-8").read())' "$f" 2>/dev/null; then ok "python3 の構文 $f"; else ng "python3 の構文 $f"; fi
done

# --- 実行権限
# shellcheck disable=SC2086
for f in $bash_scripts $sh_scripts $python_scripts; do
  case $f in tests/lib.sh) continue ;; esac
  if [ -x "$f" ]; then ok "実行権限 $f"; else ng "実行権限が無い: $f"; fi
done

# --- shellcheck（あれば）。警告以上が出たら落とす
if command -v shellcheck >/dev/null 2>&1; then
  # shellcheck disable=SC2086
  out=$(shellcheck -x -S warning -f gcc $bash_scripts $sh_scripts 2>&1)
  check "shellcheck（警告以上が無い）" "" "$out"
else
  echo "  飛ばす: shellcheck が無い"
fi

# --- bash 3.2 は、全角の文字の直前の $var を変数名の続きと読む（"$max（" は unbound variable で落ちた）。${var} と書く
# shellcheck disable=SC2086
out=$(perl -ne 'print "$ARGV:$.: $_" if !/^\s*#/ && /\$[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7F]/; close ARGV if eof' $bash_scripts $sh_scripts)
check "全角の文字の直前に、波かっこの無い変数が無い" "" "$out"

# --- スキルの書き方（名前、frontmatter、長さ、測った記録の置き場、本文が指すファイル）。中身は tests/check_skills.sh
out=$(/bin/bash "$here/check_skills.sh" "$repo" 2>&1)
check "スキルの書き方の決まりに外れたものが無い" "" "$out"

finish
