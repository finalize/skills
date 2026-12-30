#!/usr/bin/env bash
# Rex に新しいセッションを作り、その中で claude を指示文つきで起動する。出力は1行の JSON（session と block）。
# 使い方: launch.sh -l <ラベル> -C <作業フォルダ> -m <モデル> -i <指示文のファイル> [-p <権限モード>] [-e <effort>] [-T <司令塔のフォルダ>]
#   モデルは必ず渡す（既定に頼らない。/model を誰かが打つと既定が変わる）
#   権限モードの既定は auto。子は設計のファイルを書く。plan mode は計画のファイル以外の編集を止める
#   （Claude Code の文書の記述。ここでは試していない）
#   -T を渡すと、起こした子を <司令塔のフォルダ>/children.jsonl に足す（watch.sh と send.sh が、この一覧の子だけを相手にする）
#   試すときは TOWER_CLAUDE_BIN に claude の代わりのコマンドを入れる
set -euo pipefail

label="" dir="" model="" brief="" mode="auto" effort="" tower=""
while getopts "l:C:m:i:p:e:T:" opt; do
  case $opt in
    l) label=$OPTARG ;;
    C) dir=$OPTARG ;;
    m) model=$OPTARG ;;
    i) brief=$OPTARG ;;
    p) mode=$OPTARG ;;
    e) effort=$OPTARG ;;
    T) tower=$OPTARG ;;
    *) exit 2 ;;
  esac
done
if [ -z "$label" ] || [ -z "$dir" ] || [ -z "$model" ] || [ -z "$brief" ]; then
  sed -n '3,8p' "$0" >&2
  exit 2
fi
[ -d "$dir" ] || { echo "作業フォルダが無い: $dir" >&2; exit 1; }
[ -s "$brief" ] || { echo "指示文が無いか空: $brief" >&2; exit 1; }
if [ -n "$tower" ]; then
  [ -d "$tower" ] || { echo "司令塔のフォルダが無い: $tower" >&2; exit 1; }
  list="$tower/children.jsonl"
  case $label in
    */* | .*) echo "ラベルは、印と控えのファイルの名前になる。/ を含めず、. で始めない: ${label}" >&2; exit 1 ;;
  esac
  : >>"$list" || exit 1
  same=$(jq -s --arg l "$label" 'map(select(.label == $l)) | length' "$list") || { echo "子の一覧が読めない: $list" >&2; exit 1; }
  if [ "$same" -gt 0 ]; then
    echo "同じラベルの子が $list にいる: ${label}。閉じた子なら、その行を消してから起こす" >&2
    exit 1
  fi
fi
brief="$(cd "$(dirname "$brief")" && pwd)/$(basename "$brief")"

args=("${TOWER_CLAUDE_BIN:-claude}" --model "$model" --permission-mode "$mode" -n "$label")
[ -z "$effort" ] || args+=(--effort "$effort")

# 指示文は長く、引用符・$・改行を含む。中身は起動した先で cat で読み、1つの引数として渡す
cmd="exec $(printf '%q ' "${args[@]}")\"\$(cat $(printf '%q' "$brief"))\""
child=$(rex new "$label" -c "$dir" --window Claude --json -- bash -c "$cmd" |
  jq -c '{session: .session_id, block: .initial_windows[0].block_ids[0]}')
printf '%s\n' "$child"
if [ -n "$tower" ]; then
  rm -f "$tower/watch/$label.told"
  jq -c --arg l "$label" --arg w "$(cd "$dir" && pwd)" '{label: $l, worktree: $w} + .' <<<"$child" >>"$list"
fi
