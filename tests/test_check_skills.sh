#!/usr/bin/env bash
# tests/check_skills.sh: 決まりに外れたスキルを置いた使い捨ての根に流して、外れたものを名指しして落ちることを見る。
# 外れ方は、このリポジトリで実際にあったもの（shogo-* の名前、measured.md の無い古い形、description の < >、
# 本文が指すのに無いスクリプト）と、作ったもの（一語の名前、500行を超えた本文、name の食い違い）。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
CHECK=${CHECK_SKILLS_SH:-$here/check_skills.sh}

fx=$(new_tmp)
trap 'rm -rf "$fx"' EXIT

# skill <根> <名前> [description] : 決まりどおりのスキルを1つ作る
skill() {
  mkdir -p "$1/skills/$2/references"
  printf -- '---\nname: %s\ndescription: %s\n---\n\n# 本文\n' "$2" "${3:-テストを書くとき。}" >"$1/skills/$2/SKILL.md"
  echo "# 測った記録" >"$1/skills/$2/references/measured.md"
}
run() { OUT=$(/bin/bash "$CHECK" "$1" 2>&1); RC=$?; }

# --- 決まりどおりなら、何も出さずに 0
skill "$fx/good" ask-codex
skill "$fx/good" fix-with-evidence
run "$fx/good"
check "決まりどおりなら 0" 0 "$RC"
check "決まりどおりなら何も出さない" "" "$OUT"

# --- 測った記録の置き場
# （effective-tests は、2026-12-22 まで例外だった。例外はもう無い）
for n in write-tests effective-tests; do
  skill "$fx/nomeas" "$n"
  mv "$fx/nomeas/skills/$n/references/measured.md" "$fx/nomeas/skills/$n/references/examples.md"
done
run "$fx/nomeas"
for n in write-tests effective-tests; do
  has "references/ があっても、measured.md が無いと止める [$n]" "$n: references/measured.md が無い" "$OUT"
done
check "止めたら 1" 1 "$RC"

# --- 名前に自分の名前（実際にあった3つ）
for n in shogo-commit-style shogo-vp-npm-release shogo-workers-ship; do
  skill "$fx/owner" "$n"
done
run "$fx/owner"
check "自分の名前の入ったスキルを3つとも止める" 3 "$(printf '%s\n' "$OUT" | grep -c '名前に自分の名前')"

# --- 一語の名前
skill "$fx/one" release
run "$fx/one"
has "一語の名前を止め、2語にする例を出す" "release: 名前が一語。" "$OUT"
has "例を名指しする" "ask-codex" "$OUT"

# --- description の < >（実際にあった: make-verify-skill の「verify-<名前>」）
skill "$fx/angle" make-verify-skill 'スキル（verify-<名前>）を作る。'
run "$fx/angle"
has "description の < > を止め、理由を言う" "&lt; &gt; と表示される" "$OUT"

# --- 本文が500行を超えた
skill "$fx/long" long-skill
yes 'x' | head -500 >>"$fx/long/skills/long-skill/SKILL.md"
run "$fx/long"
has "500行を超えたら、references/ に移すよう言う" "長い参照は references/ の別ファイルに移し" "$OUT"

# --- frontmatter
skill "$fx/fm" right-name
sed -i '' 's/^name: right-name/name: other-name/' "$fx/fm/skills/right-name/SKILL.md"
run "$fx/fm"
has "name がフォルダと違えば止める" "frontmatter の name（other-name）がフォルダの名前と違う" "$OUT"
skill "$fx/nofm" no-front
printf '# frontmatter が無い\n' >"$fx/nofm/skills/no-front/SKILL.md"
run "$fx/nofm"
has "frontmatter が無ければ止める" "1行目が --- でない" "$OUT"
has "description が無ければ止める" "description が無い" "$OUT"
mkdir -p "$fx/noskill/skills/empty-dir"
run "$fx/noskill"
has "SKILL.md が無ければ止める" "empty-dir: SKILL.md が無い" "$OUT"

# --- 本文が指すファイル（実際にあった: shogo-workers-ship の scripts/check-contrast.mjs）
skill "$fx/ref" check-contrast
printf '`scripts/check-contrast.mjs` を流す。`references/measured.md` に記録がある。\n' >>"$fx/ref/skills/check-contrast/SKILL.md"
run "$fx/ref"
has "本文が指すのに無いファイルを止める" "本文が指す scripts/check-contrast.mjs が無い" "$OUT"
lacks "あるファイルは止めない" "references/measured.md が無" "$OUT"

# --- 隣のスキルのファイルを指す（run-tower は dispatch-tasks の道具を使う）
skill "$fx/next" run-tower
skill "$fx/next" dispatch-tasks
# shellcheck disable=SC2016 # 本文にこの文字のまま書く
printf '`${CLAUDE_SKILL_DIR}/../dispatch-tasks/SKILL.md` を読み、`${CLAUDE_SKILL_DIR}/../dispatch-tasks/scripts/watch.sh` を流す。\n' >>"$fx/next/skills/run-tower/SKILL.md"
run "$fx/next"
check "隣のスキルに無いファイルを指していれば、それだけを止める" "run-tower: 本文が指す隣のスキルの dispatch-tasks/scripts/watch.sh が無い" "$OUT"

finish
