#!/usr/bin/env bash
# dispatch-tasks の watch.sh・send.sh・log.sh・room.sh。偽の rex と、使い捨ての worktree で流す（本物の Rex には何も送らない）。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/.." && pwd -P)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
SC=${TOWER_SCRIPTS:-$repo/skills/dispatch-tasks/scripts}

fx=$(new_tmp)
trap 'rm -rf "$fx"' EXIT
st="$fx/st" tw="$fx/tower"
export TOWER_WATCH_POLL=1 TOWER_SEND_WAIT=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

BUSY='working
  esc to interrupt'
IDLE='done
❯ '
WAITING='done
  ⏵⏵ auto mode on · 1 shell · ← 2 agents'
PROMPT=' Do you want to proceed?
 ❯ 1. Yes
   2. No

 esc to cancel'

screen() { printf '%s\n' "$2" >"$st/screen-of.block:$1"; } # screen <子> <画面>
child() { # child <名前> : 作業中の子を1人、一覧に足す
  mkdir -p "$fx/wt-$1/.tower"
  printf '{"label":"%s","worktree":"%s","session":"session:%s","block":"block:%s"}\n' "$1" "$fx/wt-$1" "$1" "$1" >>"$tw/children.jsonl"
  screen "$1" "$BUSY"
}
reset() {
  rm -rf "$st" "$tw" "$fx"/wt-*
  mkdir -p "$st" "$tw"
}
watch() { FAKE_STATE="$st" PATH="$here/fake:/usr/bin:/bin" /bin/bash "$SC/watch.sh" -T "$tw" "$@"; }
send() { FAKE_STATE="$st" PATH="$here/fake:/usr/bin:/bin" /bin/bash "$SC/send.sh" -T "$tw" "$@"; }
log() { /bin/bash "$SC/log.sh" "$@"; }

# --- watch.sh: 質問
reset
child a
child b
printf '質問: 色は赤でよいか\n推し: 赤\n' >"$fx/wt-a/.tower/ask-tower.md"
out=$(watch -t 5)
check "watch: 知らせたら 0 で終わる" 0 "$?"
has "watch: 質問は、だれの、どのファイルかを出す" "質問 a: $fx/wt-a/.tower/ask-tower.md" "$out"
has "watch: 質問の中身を出す" "推し: 赤" "$out"
lacks "watch: 何も起きていない子は出さない" " b" "$out"

out=$(watch -t 0)
has "watch: 同じ質問は、二度知らせない" "定時" "$out"

printf '質問: 幅は 8 でよいか\n' >>"$fx/wt-a/.tower/ask-tower.md"
out=$(watch -t 5)
has "watch: 足された行を知らせる" "幅は 8 でよいか" "$out"
lacks "watch: 前に知らせた行は出さない" "色は赤でよいか" "$out"

reset
child a
echo '質問: 途中で止められた見張りが見たもの' >"$fx/wt-a/.tower/ask-tower.md"
mkdir -p "$tw/watch"
cp "$fx/wt-a/.tower/ask-tower.md" "$tw/watch/a.ask.new"
has "watch: 出す前に止められた見張りの分も、次に知らせる" "途中で止められた見張りが見たもの" "$(watch -t 5)"

reset
child a
child b
mkdir -p "$tw/watch"
echo IDLE >"$tw/watch/a.told.new"
echo '質問: b から' >"$fx/wt-b/.tower/ask-tower.md"
watch -t 5 >/dev/null
screen a "$IDLE"
has "watch: 知らせる前に止められた見張りの印を、知らせた印にしない" "IDLE a" "$(watch -t 5)"

# --- watch.sh: 子の画面の状態
for want in IDLE PROMPT GONE UNREACHABLE; do
  reset
  child a
  case $want in
    IDLE) screen a "$IDLE" ;;
    PROMPT) screen a "$PROMPT" ;;
    *) screen a "$want" ;;
  esac
  has "watch: ${want} を知らせる" "$want a" "$(watch -t 5)"
  lacks "watch: ${want} のままなら、二度知らせない" "$want a: " "$(watch -t 0)"
done

reset
child a
screen a "$IDLE"
watch -t 5 >/dev/null
screen a "$BUSY"
watch -t 0 >/dev/null
screen a "$IDLE"
has "watch: 作業に戻ってから同じ状態になれば、また知らせる" "IDLE a" "$(watch -t 5)"

reset
child a
screen a "$PROMPT"
watch -t 5 >/dev/null
screen a "$IDLE"
has "watch: 作業を挟まなくても、別の状態に変われば知らせる" "IDLE a" "$(watch -t 5)"

reset
child a
screen a "$WAITING"
out=$(watch -t 0)
lacks "watch: 裏の処理を待っている子を、止まったとは言わない" "WAITING a: " "$out"
has "watch: 定時には、待っていると出す" "== a | WAITING" "$out"

reset
child a
rm "$st/screen-of.block:a"
printf '%s\n' "$IDLE" >"$st/screen.1"
printf '%s\n' "$BUSY" >"$st/screen"
lacks "watch: 一瞬だけ止まって見えた子は、知らせない" "IDLE a" "$(watch -t 1)"

reset
child a
screen a '✻ Waiting for 1 background agent to finish
⏺ subagent が完了した
❯ '
echo '{"records":[{"state":"done","app":"claude-code"}]}' >"$st/status-of.block:a"
has "watch: subagent を使って終わった子を、定時を待たずに知らせる" "IDLE a" "$(watch -t 5)"

reset
child a
child b
screen a "$IDLE"
screen b "$PROMPT"
out=$(watch -t 5)
has "watch: 同時に起きたことは、まとめて出す（1人目）" "IDLE a" "$out"
has "watch: 同時に起きたことは、まとめて出す（2人目）" "PROMPT b" "$out"

reset
child a
watch -t 20 >"$fx/late.out" &
pid=$!
sleep 1
child b
screen b "$IDLE"
wait "$pid"
has "watch: 見張っている間に起こした子も見る" "IDLE b" "$(cat "$fx/late.out")"

# --- watch.sh: 定時
reset
child a
child b
git -C "$fx/wt-a" init -q
git -C "$fx/wt-a" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m '表を足した'
printf '一\n二\n三\n四\n' >"$fx/wt-a/.tower/progress.md"
out=$(watch -t 0)
check "watch: 定時も 0 で終わる" 0 "$?"
has "watch: 定時に、子の状態を出す" "== a | BUSY" "$out"
has "watch: 定時に、最後のコミットを出す" "表を足した" "$out"
has "watch: 定時に、進みの終わりの3行を出す" "二
三
四" "$out"
lacks "watch: 定時に、進みの古い行は出さない" "一" "$out"
has "watch: 進みの記録が無い子は、無いと出す" "（進みの記録が無い）" "$out"

reset
child a
echo '質問: 1つ目' >"$fx/wt-a/.tower/ask-tower.md"
watch -t 2 >/dev/null
sleep 2
echo '質問: 2つ目' >>"$fx/wt-a/.tower/ask-tower.md"
out=$(watch -t 2)
has "watch: 質問が続いて定時まで待てなくても、時間が来ていれば質問と一緒に出す（質問）" "2つ目" "$out"
has "watch: 質問が続いて定時まで待てなくても、時間が来ていれば質問と一緒に出す（定時）" "== a | BUSY" "$out"

# --- room.sh: Mac の余裕。偽の sysctl と df で値を決める
mac="$fx/mac"
mkdir -p "$mac"
cat >"$mac/sysctl" <<'FAKE'
#!/bin/sh
[ -n "$LOAD5" ] || exit 1
if [ "${LC_ALL:-}" = C ]; then echo "{ 1.00 $LOAD5 1.00 }"; else echo "{ 1.00 $LOAD5 1.00 }" | tr . ,; fi
echo 10
echo 34359738368
echo "$COMPRESSED"
echo "$PRESSURE"
FAKE
cat >"$mac/df" <<'FAKE'
#!/bin/sh
echo 'Filesystem 1G-blocks Used Available Capacity iused ifree %iused Mounted on'
echo "/dev/disk3s1s1 460 12 $DISK 40% 486811 203184800 0% /"
FAKE
chmod +x "$mac/sysctl" "$mac/df"
quarter=8589934592 tenth_gb=107374183
room() {
  local load5=$1 compressed_bytes=$2 pressure_level=$3 disk_free_gb=$4
  LOAD5=$load5 COMPRESSED=$compressed_bytes PRESSURE=$pressure_level DISK=$disk_free_gb \
    LC_ALL=de_DE.UTF-8 PATH="$mac:/usr/bin:/bin" /bin/bash "$SC/room.sh"
}
verdict() { room "$@" | sed 's/ |.*//'; }

while IFS='|' read -r name load mem pressure disk want; do
  check "room: $name" "$want" "$(verdict "$load" "$mem" "$pressure" "$disk")"
done <<TABLE
どれも足りていれば、余裕あり|35.20|4189831168|1|19|余裕あり
負荷がコア数の10倍ちょうどなら、まだ余裕あり|100.00|0|1|19|余裕あり
負荷がコア数の10倍を超えたら、余裕なし|101.00|0|1|19|余裕なし（負荷）
メモリの圧縮が搭載量の4分の1ちょうどなら、まだ余裕あり|1.00|$quarter|1|19|余裕あり
メモリの圧縮が搭載量の4分の1を超えたら、余裕なし|1.00|$((quarter + tenth_gb))|1|19|余裕なし（メモリ）
圧縮が少なくても、OS が不足と言えば、余裕なし|1.00|0|2|19|余裕なし（メモリ）
ディスクの空きが 10GB なら、まだ余裕あり|1.00|0|1|10|余裕あり
ディスクの空きが 10GB を切ったら、余裕なし|1.00|0|1|9|余裕なし（ディスク）
出る値が上限と同じに見えるなら、余裕なしとは言わない（負荷）|100.01|0|1|19|余裕あり
出る値が上限と同じに見えるなら、余裕なしとは言わない（メモリ）|1.00|$((quarter + 1))|1|19|余裕あり
いくつも足りなければ、全部を言う|300.00|$((quarter * 2))|4|0|余裕なし（負荷・メモリ・ディスク）
TABLE
has "room: 判定のもとになった値も出す" "負荷 35（上限 100）| メモリの圧縮 4.0GB（上限 8.0）、OS の知らせ なし | ディスクの空き 19GB（下限 10）" "$(room 35.20 4294967296 1 19)"

out=$(room "" 0 1 19)
check "room: 値が読めなければ 1 で終わる" 1 "$?"
has "room: 値が読めないのを、余裕ありとは言わない" "余裕は分からない" "$out"
unknown="余裕は分からない（sysctl か df が読めない）"
check "room: 負荷が数でなければ、余裕ありとは言わない" "$unknown" "$(verdict N/A 0 1 19)"
check "room: メモリの圧縮が数でなければ、余裕ありとは言わない" "$unknown" "$(verdict 1.00 N/A 1 19)"
check "room: ディスクの空きが読めなくても、余裕ありとは言わない" "$unknown" "$(verdict 1.00 0 1 "")"

reset
child a
watch_on_mac() { LOAD5=$1 COMPRESSED=0 PRESSURE=1 DISK=19 FAKE_STATE="$st" PATH="$mac:$here/fake:/usr/bin:/bin" /bin/bash "$SC/watch.sh" -T "$tw" -t 0; }
has "watch: 定時に、Mac の余裕を出す" "余裕なし（負荷）" "$(watch_on_mac 300.00)"
out=$(watch_on_mac "")
check "watch: Mac の余裕が読めなくても、定時は 0 で終わる" 0 "$?"
has "watch: Mac の余裕が読めなくても、子の状態は出す" "== a | BUSY" "$out"

# --- watch.sh: 見る相手がいないまま、黙って待たない
refuses() { # refuses <説明> <出るはずの文>
  local err rc
  err=$(watch -t 5 2>&1 >/dev/null)
  rc=$?
  check "watch: ${1}なら 1 で終わる" 1 "$rc"
  has "watch: ${1}なら理由を言う" "$2" "$err"
}
reset
refuses "子の一覧が無い" "子の一覧が読めない"
: >"$tw/children.jsonl"
refuses "子の一覧が空" "見る子がいない"
echo '{"label":"a","worktree":"/tmp","session":"s"}' >"$tw/children.jsonl"
refuses "block の無い行がある" "子の一覧が読めない"
reset
child a
rm -r "$fx/wt-a"
refuses "worktree が無い" "行を消す"
reset
child a
FAKE_STATE="$st" PATH="$here/fake:/usr/bin:/bin" /bin/bash "$SC/watch.sh" -T "$tw" -t 20 >/dev/null &
pid=$!
sleep 1
refuses "ほかの見張りが動いている" "ほかの見張りが動いている"
kill "$pid"
wait "$pid" 2>/dev/null
out=$(watch -t 0)
check "watch: 前の見張りが止められた後は、また見張れる" 0 "$?"

# --- send.sh
reset
child a
echo '1. 赤にする' >"$fx/answer-1.md"
out=$(send -l a -f "$fx/answer-1.md")
check "send: 終了コード" 0 "$?"
check "send: 子の .tower/ に写す" "1. 赤にする" "$(cat "$fx/wt-a/.tower/answer-1.md")"
check "send: 司令塔の側にも控えを残す" "1. 赤にする" "$(cat "$tw/sent/a/answer-1.md")"
sent=$(cat "$st/send.log")
has "send: その子のペインに送る" "arg=session:a
arg=-b
arg=block:a" "$sent"
has "send: 場所を送る" "answer-1.md" "$sent"
has "send: 送った後に Enter を押す" "arg=\$'\\r'" "$sent"
send -l a -f "$fx/answer-1.md" >/dev/null
check "send: 同じ中身なら、もう一度送れる" 0 "$?"

screen a "$IDLE"
watch -t 5 >/dev/null
send -l a -f "$fx/answer-1.md" >/dev/null
has "send: 送った後にまた止まったら、見張りが知らせる（見張りの合間に終わった子を見落とさない）" "IDLE a" "$(watch -t 5)"

not_sent() { # not_sent <説明> <終了コード> <ラベル>
  local rc
  rm -f "$st/send.log"
  send -l "$3" -f "$fx/answer-2.md" >/dev/null 2>&1
  rc=$?
  check "send: ${1}なら ${2} で終わる" "$2" "$rc"
  check "send: ${1}なら何も送らない" "" "$(cat "$st/send.log" 2>/dev/null)"
}
echo '2. 青にする' >"$fx/answer-2.md"
screen a "$PROMPT"
not_sent "確認の画面" 3 a
check "send: 確認の画面なら、ファイルも置かない" "" "$(cat "$fx/wt-a/.tower/answer-2.md" 2>/dev/null)"
screen a GONE
not_sent "セッションが無い" 1 a
not_sent "一覧に無い子" 1 z
screen a UNREACHABLE
not_sent "Rex に繋がらない" 1 a
screen a "$IDLE"
echo '子が書いたもの' >"$fx/wt-a/.tower/answer-2.md"
not_sent "同じ名前で中身の違うファイルがある" 1 a
check "send: 子の側のファイルを上書きしない" "子が書いたもの" "$(cat "$fx/wt-a/.tower/answer-2.md")"

reset
child a
row=$(cat "$tw/children.jsonl")
printf '%s\n%s\n' "$row" "$row" >"$tw/children.jsonl"
not_sent "同じラベルが2行ある（だれに届くか決まらない）" 1 a
echo '{"label":"a","worktree":"'"$fx"'/wt-a","session":"session:a"}' >"$tw/children.jsonl"
not_sent "一覧に block が無い" 1 a

reset
child a
rm -r "$fx/wt-a"
not_sent "worktree が無い" 1 a
if [ -e "$fx/wt-a" ]; then ng "send: 消えた worktree を作り直さない"; else ok "send: 消えた worktree を作り直さない"; fi

reset
child a
rm "$st/screen-of.block:a"
printf '%s\n' "$IDLE" >"$st/screen.1"
printf '%s\n' "$PROMPT" >"$st/screen"
send -l a -f "$fx/answer-1.md" >/dev/null 2>&1
check "send: 字を送った後に確認の画面が出たら 3 で終わる" 3 "$?"
lacks "send: 字を送った後に確認の画面が出たら、Enter を押さない（画面の答えになる）" "arg=\$'\\r'" "$(cat "$st/send.log")"

reset
child a
mkdir -p "$tw/watch"
echo IDLE >"$tw/watch/a.told.new"
send -l a -f "$fx/answer-1.md" >/dev/null
check "send: 動いている見張りの、確定前の印も消す" "" "$(cat "$tw/watch/a.told.new" 2>/dev/null)"

# --- log.sh
reset
before=$(date '+%Y-%m-%d %H:%M')
log -T "$tw" "a に" "返事をした
2行目"
after=$(date '+%Y-%m-%d %H:%M')
line=$(cat "$tw/log.md")
case $line in
  "- $before a に 返事をした 2行目" | "- $after a に 返事をした 2行目") ok "log: 時計の時刻を付けて、1行で足す" ;;
  *) ng "log: 時計の時刻を付けて、1行で足す — [$line]" ;;
esac
log -T "$tw" "次"
check "log: 前の行を残して足す" 2 "$(wc -l <"$tw/log.md" | tr -d ' ')"
log -T "$fx/nosuch" "x" 2>/dev/null
check "log: フォルダが無ければ、作らずに 1 で終わる（名前の書き間違いに気づくため）" 1 "$?"
log -T "$tw" 2>/dev/null
check "log: 本文が無ければ 2 で終わる" 2 "$?"

finish
