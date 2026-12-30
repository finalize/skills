#!/usr/bin/env bash
# 子のセッションの画面の終わりを出す。-w を付けると、止まるか確認の画面が出るまで待つ。
# 使い方: peek.sh -s <session> -b <block> [-n 行数] [-w] [-t 待つ秒数] [-S]
#   -w のときは1行目に IDLE（止まった）・PROMPT（確認の画面）・GONE（セッションが無い）・TIMEOUT（時間切れ）を出す
#   -S は待たずに、今の状態を1語だけ出す: BUSY（作業中）・WAITING（裏の処理を待っている）・IDLE・PROMPT・GONE・
#      UNREACHABLE（Rex に繋がらない。子は生きているかもしれない）
#   状態は、子の Claude Code が Rex に申告したもの（program_status）を先に見る。申告が無ければ、画面の文字で見分ける
#   画面に出ているものしか見えない。畳まれたツールの結果は、子の会話の記録（jsonl）を読む
#   終了コードは、セッションが無い（GONE）ときだけ 1。画面が空でも 0
set -euo pipefail

s="" b="" lines=30 wait="" timeout=900 state_only=""
while getopts "s:b:n:wt:S" opt; do
  case $opt in
    s) s=$OPTARG ;;
    b) b=$OPTARG ;;
    n) lines=$OPTARG ;;
    w) wait=1 ;;
    t) timeout=$OPTARG ;;
    S) state_only=1 ;;
    *) exit 2 ;;
  esac
done
if [ -z "$s" ] || [ -z "$b" ]; then
  sed -n '3,9p' "$0" >&2
  exit 2
fi

# -s を付けないと、ほかのセッションの block は見つからない
cap() { rex capture -s "$s" -b "$b" --trim; }

# 子が終わると Rex のセッションごと消える（block が見つからない）。そのときは GONE を出して、終了コード 1 で止まる
gone() {
  echo GONE
  printf '%s\n' "$1" >&2
  exit 1
}

# 確認の画面かどうか。見るのは画面の下の方だけ。
# 子の出力の本文に「Do you want …」とあっても、下に番号つきの選択肢が出ていなければ確認の画面ではない
is_prompt() {
  local tail_part
  tail_part=$(grep -v '^[[:space:]]*$' <<<"$1" | tail -n 25 || true)
  # 確認の画面は、いちばん下に押せるキーの案内を出す（2.1.354 の、フォルダの信頼・質問・許可の本物の画面で確かめた）
  if grep -qi 'esc to cancel' <<<"$(tail -n 3 <<<"$tail_part")"; then return 0; fi
  # モデルの切り替えの画面（文言はバイナリの文字列から。本物では確かめていない）
  if grep -q 'Switch model?' <<<"$tail_part"; then return 0; fi
  # 許可の画面は、問いの文と、番号つきの選択肢が組で出る
  if grep -q 'Do you want' <<<"$tail_part" &&
    grep -qE '^[[:space:]│]*(❯[[:space:]]*)?[0-9]+\.[[:space:]]+(Yes|No)' <<<"$tail_part"; then return 0; fi
  return 1
}

# 考えている間は「esc to interrupt」が出る
is_busy() { grep -q 'esc to interrupt' <<<"$1"; }

# 裏の処理が残っている間は、いちばん下の案内に「· 1 shell ·」と出る（2.1.358 の本物の画面で確かめた）。
# 会話の側の「1 shell still running」は、処理が終わった後も画面に残るので見ない
is_waiting() {
  local shown
  shown=$(grep -v '^[[:space:]]*$' <<<"$1" || true)
  grep -qE '· [0-9]+ (shell|monitor)s?( ·|[[:space:]]*$)' <<<"$(tail -n 3 <<<"$shown")" ||
    grep -qE '^[^[:alnum:]]*Waiting for [0-9]+ background' <<<"$(tail -n 12 <<<"$shown")"
}

reported_state_or_empty() {
  local reply state
  reply=$(rex block call -s "$s" -b "$b" program_status 2>/dev/null) || return 0
  state=$(jq -r 'first(.records[]? | select(.id == null and .app == "claude-code") | .state) // empty' <<<"$reply" 2>/dev/null) || return 0
  printf '%s\n' "$state"
}

# 画面は、申告より後に取ったものを渡す（申告を聞いている間に出た確認の画面を見落とさない）
state_from() { # state_from <申告> <画面>
  local reported=$1 screen=$2
  # 確認の画面を見落とすと、send.sh の送った字がその答えになる。申告と画面の、どちらかに出ていれば PROMPT
  if [ "$reported" = blocked ] || is_prompt "$screen"; then
    echo PROMPT
    return
  fi
  case $reported in
    idle | done | error)
      echo IDLE
      return
      ;;
  esac
  # 裏の処理を待つ間も working と申告するので、BUSY と WAITING は画面で分ける
  if is_busy "$screen"; then
    echo BUSY
  elif is_waiting "$screen"; then
    echo WAITING
  elif [ "$reported" = working ]; then
    echo BUSY
  else
    echo IDLE
  fi
}

rex_not_found=3
rc=0
reported=""
[ -z "$state_only" ] || reported=$(reported_state_or_empty)
out=$(cap 2>&1) || rc=$?
if [ -n "$state_only" ] && [ "$rc" -ne 0 ] && [ "$rc" -ne "$rex_not_found" ]; then
  echo UNREACHABLE
  printf '%s\n' "$out" >&2
  exit 1
fi
[ "$rc" -eq 0 ] || gone "$out"
if [ -n "$state_only" ]; then
  state_from "$reported" "$out"
  exit 0
fi
if [ -n "$wait" ]; then
  state=TIMEOUT idle=0 end=$((SECONDS + timeout))
  while [ "$SECONDS" -lt "$end" ]; do
    reported=$(reported_state_or_empty)
    if ! out=$(cap 2>&1); then gone "$out"; fi
    now=$(state_from "$reported" "$out")
    if [ "$now" = PROMPT ]; then
      state=PROMPT
      break
    fi
    # 3回続けて作業中でなければ、止まったとみなす
    if [ "$now" = BUSY ]; then idle=0; else idle=$((idle + 1)); fi
    if [ "$idle" -ge 3 ]; then
      state=IDLE
      break
    fi
    sleep "${TOWER_PEEK_POLL:-5}"
  done
  echo "$state"
fi
# 画面が空だと grep -v は何も選ばず 1 を返す。pipefail で落とさない
grep -v '^[[:space:]]*$' <<<"$out" | tail -n "$lines" || true
