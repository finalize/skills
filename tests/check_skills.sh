#!/usr/bin/env bash
# スキルの書き方の決まりのうち、機械で見られるものを見る。README の「書くときの決め事」から移したもの。
# 使い方: tests/check_skills.sh [リポジトリの根]   （既定はこのリポジトリ）
#   決まりに外れたものを1行ずつ「<スキル>: <何が外れていて、どう直すか>」で出し、1つでもあれば 1 で終わる。
#   tests/test_lint.sh が流す。tests/test_check_skills.sh が、外れた根を作って落ちることを固定している。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
root=${1:-$here/..}
cd "$root" || exit 2

bad=0
say() {
  echo "$1: $2"
  bad=1
}

for d in skills/*/; do
  [ -d "$d" ] || continue
  name=$(basename "$d")
  f="${d}SKILL.md"
  if [ ! -f "$f" ]; then
    say "$name" "SKILL.md が無い"
    continue
  fi

  # 名前。個人スキルはプロジェクトの同名スキルを隠すので、release・deploy のような一語の名前はぶつかる
  case $name in
    *-*) ;;
    *) say "$name" "名前が一語。プロジェクトの同名スキルとぶつかるので、2語以上にする（例: ask-codex、dispatch-tasks）" ;;
  esac
  # 名前に自分の名前を入れない（前に shogo-commit-style・shogo-vp-npm-release・shogo-workers-ship があった）
  case $name in
    *shogo*) say "$name" "名前に自分の名前（shogo）が入っている。何をするスキルかが分かる名前にする" ;;
  esac

  # frontmatter
  [ "$(sed -n '1p' "$f")" = "---" ] || say "$name" "SKILL.md の1行目が --- でない（frontmatter が無いとスキルとして読まれない）"
  fm=$(sed -n '2,/^---$/p' "$f")
  fm_name=$(printf '%s\n' "$fm" | sed -n 's/^name:[[:space:]]*//p')
  [ "$fm_name" = "$name" ] || say "$name" "frontmatter の name（${fm_name}）がフォルダの名前と違う"
  desc=$(printf '%s\n' "$fm" | sed -n 's/^description:[[:space:]]*//p')
  [ -n "$desc" ] || say "$name" "description が無い。いつ読むべきかを1〜2文で書く（毎ターン context に載るのはここだけ）"
  case $desc in
    *"<"* | *">"*) say "$name" "description に < か > がある。Claude Code の一覧では &lt; &gt; と表示されるので書かない" ;;
  esac
  # Agent Skills の決まりは1024文字まで
  [ "$(printf '%s' "$desc" | wc -m | tr -d ' ')" -le 1024 ] || say "$name" "description が1024文字を超えた（Agent Skills の上限）"

  # 本文の長さ。本文は呼ばれるたびに全部載る
  lines=$(wc -l <"$f" | tr -d ' ')
  [ "$lines" -le 500 ] || say "$name" "SKILL.md が500行を超えた（${lines}行）。長い参照は references/ の別ファイルに移し、いつ読むかだけを本文に書く"

  # 出どころと測った記録の置き場。本文は呼ばれるたびに載るので、経緯は本文に置かない
  [ -f "${d}references/measured.md" ] ||
    say "$name" "references/measured.md が無い。出どころと測った記録（何が変わり、何が変わらなかったか、確かめていないこと）はそこに置く"

  # 本文が指す同梱のファイルがあること（`references/x.md`、`scripts/x.sh`、`${CLAUDE_SKILL_DIR}/scripts/x.sh` など）
  refs=$(grep -oE '(`|\$\{CLAUDE_SKILL_DIR\}/)(references|schemas|scripts)/[A-Za-z0-9._/-]*' "$f" |
    sed -E 's/^`//; s/^\$\{CLAUDE_SKILL_DIR\}\///' | sort -u)
  for r in $refs; do
    [ -e "$d$r" ] || say "$name" "本文が指す $r が無い"
  done
  # 隣のスキルのファイル（`${CLAUDE_SKILL_DIR}/../<スキル>/…`）。向こうで名前を変えたときに気づく
  # shellcheck disable=SC2016 # 本文に書いてある文字のまま探す。シェルに展開させない
  refs=$(grep -oE '\$\{CLAUDE_SKILL_DIR\}/\.\./[A-Za-z0-9._/-]*' "$f" | sed -E 's/^\$\{CLAUDE_SKILL_DIR\}\///' | sort -u)
  for r in $refs; do
    [ -e "$d$r" ] || say "$name" "本文が指す隣のスキルの ${r#../} が無い"
  done
done

exit "$bad"
