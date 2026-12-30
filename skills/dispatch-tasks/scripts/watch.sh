#!/usr/bin/env bash
# 子のセッションを見張る。司令塔が動く出来事が起きたら、まとめて出して終わる。対応したら、また流す。
# 使い方: watch.sh -T <司令塔のフォルダ> [-t 定時の秒数（既定 1200）]
#   見るのは <司令塔のフォルダ>/children.jsonl の子（launch.sh -T が足す）。知らせ終えた印は <司令塔のフォルダ>/watch/ に残す
#   質問 … 子の .tower/ask-tower.md に行が増えた
#   IDLE・PROMPT・GONE・UNREACHABLE … 子の画面がその状態に変わった（peek.sh -S）。裏の処理を待っている間（WAITING）は知らせない
#   定時 … 前の定時から時間がたった。Mac の余裕（room.sh）と、子ごとの状態・最後のコミット・進み（.tower/progress.md の終わり）を出す
#   子の一覧が空、行が欠けている、worktree が無い、ほかの見張りが動いているときは、待たずに 1 で終わる
set -euo pipefail

tower="" limit=1200
while getopts "T:t:" opt; do
  case $opt in
    T) tower=$OPTARG ;;
    t) limit=$OPTARG ;;
    *) exit 2 ;;
  esac
done
if [ -z "$tower" ]; then
  sed -n '3,8p' "$0" >&2
  exit 2
fi
[ -d "$tower" ] || { echo "司令塔のフォルダが無い: $tower" >&2; exit 1; }

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
poll=${TOWER_WATCH_POLL:-45}
marks="$tower/watch"
mkdir -p "$marks"

other=$(cat "$marks/pid" 2>/dev/null || true)
if [ -n "$other" ] && grep -q 'watch\.sh' <<<"$(ps -p "$other" -o command= 2>/dev/null)"; then
  echo "ほかの見張りが動いている: pid ${other}" >&2
  exit 1
fi
echo $$ >"$marks/pid"
trap 'rm -f "$marks/pid"' EXIT
# 前の見張りが、知らせる前に止められたときの残り
rm -f "$marks"/*.new
[ -s "$marks/digested-at" ] || date +%s >"$marks/digested-at"

load_children() {
  children=$(jq -r 'if all(.label, .worktree, .session, .block; type == "string" and . != "")
    then [.label, .worktree, .session, .block] | @tsv else error("行に欠けがある") end' "$tower/children.jsonl") ||
    { echo "子の一覧が読めない: $tower/children.jsonl" >&2; exit 1; }
  [ -n "$children" ] || { echo "見る子がいない: $tower/children.jsonl" >&2; exit 1; }
}

state_of() { "$here/peek.sh" -s "$1" -b "$2" -S </dev/null 2>/dev/null || true; }

# 増えた行を events に足す。見終えた印（.new）は、出した後で mark_told が確定する
check_ask() {
  local ask="$wt/.tower/ask-tower.md" seen="$marks/$label.ask" new
  [ -s "$ask" ] || return 0
  cp "$ask" "$seen.new"
  [ -e "$seen" ] || : >"$seen"
  new=$(diff "$seen" "$seen.new" | sed -n 's/^> //p' | grep '[^[:space:]]' || true)
  if [ -n "$new" ]; then
    events+="質問 ${label}: ${ask}"$'\n'"${new}"$'\n'
  else
    mv "$seen.new" "$seen"
  fi
}

check_state() {
  local told="$marks/$label.told" now
  now=$(state_of "$s" "$b")
  case $now in
    BUSY | WAITING) rm -f "$told"; return 0 ;;
  esac
  [ "$now" != "$(cat "$told" 2>/dev/null || true)" ] || return 0
  # 道具の合間に一瞬だけ止まって見えることがあるので、間を置いてもう一度見る
  sleep $((poll / 3))
  [ "$now" = "$(state_of "$s" "$b")" ] || return 0
  echo "$now" >"$told.new"
  events+="${now} ${label}: 画面は ${here}/peek.sh -s ${s} -b ${b}"$'\n'
}

mark_told() {
  local f
  for f in "$marks"/*.new; do
    [ ! -e "$f" ] || mv "$f" "${f%.new}"
  done
}

digest_is_due() { [ $(($(date +%s) - $(cat "$marks/digested-at"))) -ge "$limit" ]; }

digest() {
  echo "定時 $(date '+%H:%M')"
  "$here/room.sh" || true
  while IFS=$'\t' read -r label wt s b; do
    echo "== ${label} | $(state_of "$s" "$b") | $(git -C "$wt" log -1 --format='%h %cr %s' 2>/dev/null </dev/null || echo コミットが読めない)"
    tail -n 3 "$wt/.tower/progress.md" 2>/dev/null || echo "（進みの記録が無い）"
  done <<<"$children"
  date +%s >"$marks/digested-at"
}

while :; do
  load_children
  events=""
  while IFS=$'\t' read -r label wt s b; do
    [ -d "$wt" ] || { echo "worktree が無い: ${wt}（${label}）。閉じた子なら、$tower/children.jsonl から行を消す" >&2; exit 1; }
    check_ask
    check_state
  done <<<"$children"
  if [ -n "$events" ]; then
    date '+%H:%M'
    printf '%s' "$events"
    mark_told
  fi
  if digest_is_due; then digest; elif [ -z "$events" ]; then
    sleep "$poll"
    continue
  fi
  exit 0
done
