#!/usr/bin/env bash
# 子に、指示のファイルを渡す。worktree の .tower/ に写し、子のペインには場所だけを1行で送る。
# 使い方: send.sh -T <司令塔のフォルダ> -l <子のラベル> -f <指示のファイル>
#   送る相手は <司令塔のフォルダ>/children.jsonl の子だけ。写しを <司令塔のフォルダ>/sent/<ラベル>/ にも残す
#   子が確認の画面で止まっているときは、何も書かず、何も送らずに 3 で終わる（送った字と Enter が、画面の答えになるため）。
#   字を送った後に確認の画面が出たときも、Enter を押さずに 3 で終わる
#   同じ名前で中身の違うファイルが子の .tower/ にあれば、上書きせずに 1 で終わる
set -euo pipefail

tower="" label="" file=""
while getopts "T:l:f:" opt; do
  case $opt in
    T) tower=$OPTARG ;;
    l) label=$OPTARG ;;
    f) file=$OPTARG ;;
    *) exit 2 ;;
  esac
done
if [ -z "$tower" ] || [ -z "$label" ] || [ -z "$file" ]; then
  sed -n '3,7p' "$0" >&2
  exit 2
fi
[ -s "$file" ] || { echo "指示のファイルが無いか空: $file" >&2; exit 1; }

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
child=$(jq -r -s --arg l "$label" 'map(select(.label == $l))
  | if length == 1 and (.[0] | all(.worktree, .session, .block; type == "string" and . != ""))
    then .[0] | [.worktree, .session, .block] | @tsv else error("行が1つに決まらないか、欠けがある") end' "$tower/children.jsonl") ||
  { echo "送っていない: $tower/children.jsonl から、宛先を1つに決められない: $label" >&2; exit 1; }
IFS=$'\t' read -r wt s b <<<"$child"
[ -d "$wt" ] || { echo "送っていない: worktree が無い: $wt" >&2; exit 1; }

state=$("$here/peek.sh" -s "$s" -b "$b" -S 2>/dev/null || true)
case $state in
  BUSY | WAITING | IDLE) ;;
  PROMPT)
    echo "送っていない: $label は確認の画面で止まっている。利用者に、子のペインで答えてもらってから、もう一度送る" >&2
    exit 3
    ;;
  *)
    echo "送っていない: $label の画面が見えない（${state}）" >&2
    exit 1
    ;;
esac

name=$(basename "$file")
dest="$wt/.tower/$name"
if [ -e "$dest" ] && ! cmp -s "$file" "$dest"; then
  echo "送っていない: 中身の違う $dest がある。ファイルの名前を変える" >&2
  exit 1
fi
mkdir -p "$wt/.tower" "$tower/sent/$label"
cp "$file" "$dest"
cp "$file" "$tower/sent/$label/$name"

rex send -s "$s" -b "$b" "司令塔から: 指示は $dest にある。今すぐ読んで従って"
sleep "${TOWER_SEND_WAIT:-1}"
if [ "$("$here/peek.sh" -s "$s" -b "$b" -S 2>/dev/null || true)" = PROMPT ]; then
  echo "Enter は押していない: 字を送った後に、$label に確認の画面が出た。利用者に、子のペインで答えてもらってから、もう一度送る" >&2
  exit 3
fi
# 次に止まったとき、watch.sh がまた知らせるようにする
rm -f "$tower/watch/$label.told" "$tower/watch/$label.told.new"
rex send -s "$s" -b "$b" $'\r'
echo "送った: $label ← $dest"
