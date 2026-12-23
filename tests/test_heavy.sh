#!/usr/bin/env bash
# dispatch-tasks の heavy.sh: 鍵の取り合い。使い捨てのリポジトリで流す。待ちの間隔は1秒に縮める。
# 鍵の名前は利用者の番号で決まる。本物の鍵を取らないように、偽の id で別の名前にする。負荷も偽の sysctl で決める。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/.." && pwd -P)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
HEAVY=${HEAVY_SH:-$repo/skills/dispatch-tasks/scripts/heavy.sh}

fx=$(new_tmp) || exit 1
user=$(basename "$fx")
lock="/tmp/tower-heavy-$user.lock"
/bin/sleep 600 &
alive_pid=$!
disown # 下の wait が、これを待たないように
trap 'kill "$alive_pid" 2>/dev/null; rm -rf "$fx" "$lock" "$lock.break"' EXIT
git init -q "$fx/repo"
git init -q "$fx/other"
log="$fx/log"
export TOWER_HEAVY_POLL=1
mkdir -p "$fx/bin"
printf '#!/bin/sh\necho %s\n' "$user" >"$fx/bin/id"
cat >"$fx/bin/sysctl" <<SH
#!/bin/sh
for key; do
  case "\$key" in
    hw.ncpu) echo 10 ;;
    vm.loadavg) echo "{ \$(cat "$fx/load") 1.00 1.00 }" ;;
  esac
done
SH
chmod +x "$fx/bin/id" "$fx/bin/sysctl"
export PATH="$fx/bin:$PATH"
echo 2.50 >"$fx/load"

# 仕事: 始めと終わりの時刻（秒）を log に書く。$0 = 名前、$1 = log、$2 = 秒
job='echo "$0 start $(date +%s)" >>"$1"; sleep "$2"; echo "$0 end $(date +%s)" >>"$1"'
heavy() { (cd "$fx/repo" && /bin/bash "$HEAVY" "$@"); }
at() { awk -v n="$1" -v w="$2" '$1 == n && $2 == w { print $3 }' "$log"; } # at <名前> start|end
dead_pid() { # 確実に消えた pid
  /bin/sleep 0 &
  wait $!
  echo $!
}
no_overlap() { # no_overlap <説明> <名前1> <名前2> : 2つの仕事の時間が重なっていないこと
  local s1 e1 s2 e2
  s1=$(at "$2" start) e1=$(at "$2" end) s2=$(at "$3" start) e2=$(at "$3" end)
  if [ -z "$s1" ] || [ -z "$e1" ] || [ -z "$s2" ] || [ -z "$e2" ]; then
    ng "$1 — 記録が足りない: $(tr '\n' ' ' <"$log")"
  elif [ "$s2" -ge "$e1" ] || [ "$s1" -ge "$e2" ]; then
    ok "$1"
  else
    ng "$1 — 重なった: $2 ${s1}〜${e1}、$3 ${s2}〜${e2}"
  fi
}

# --- 同時に2本 → 1本ずつ
: >"$log"
heavy -l A -- /bin/sh -c "$job" A "$log" 2 2>/dev/null &
heavy -l B -- /bin/sh -c "$job" B "$log" 2 2>/dev/null &
wait
no_overlap "同時に出した2本は重ならない" A B
check "終わったら鍵が残らない" "" "$(ls -d "$lock" 2>/dev/null)"

: >"$log"
heavy -l A -- /bin/sh -c "$job" A "$log" 2 2>/dev/null &
(cd "$fx/other" && TMPDIR="$fx/bin" /bin/bash "$HEAVY" -l B -- /bin/sh -c "$job" B "$log" 2 2>/dev/null) &
wait
no_overlap "別のリポジトリ・別の TMPDIR からでも重ならない（同じ Mac の CPU を取り合うため）" A B

: >"$log"
mkdir -p "$fx/nogit"
heavy -l A -- /bin/sh -c "$job" A "$log" 2 2>/dev/null &
(cd "$fx/nogit" && /bin/bash "$HEAVY" -l B -- /bin/sh -c "$job" B "$log" 2 2>/dev/null) &
wait
no_overlap "git の外からでも重ならない" A B

# --- 入れ子。包んだスクリプトの中で、もう一度 heavy.sh を呼ぶことがある
heavy -l outer -- /bin/bash "$HEAVY" -l inner -t 2 -- /bin/sh -c 'cat "$1/owner"; exit 4' sh "$lock" >"$fx/out" 2>/dev/null
check "鍵を持った処理の中で呼ぶと、待たずに走る: 終了コード" 4 "$?"
has "鍵を持った処理の中で呼んでも、持ち主は外のまま" "label=outer" "$(cat "$fx/out")"
heavy -l outer -- /bin/sh -c '/bin/bash "$1" -l inner -t 2 -- /usr/bin/true; ls -d "$2"' sh "$HEAVY" "$lock" >"$fx/out" 2>/dev/null
check "中の処理が終わっても、外の鍵を返さない" "$lock" "$(cat "$fx/out")"
heavy -l outer -- /usr/bin/env -i PATH="$PATH" /bin/bash "$HEAVY" -l inner -t 2 -- /bin/echo ran >"$fx/out" 2>/dev/null
has "間で環境変数を消しても、入れ子だと分かる" "ran" "$(cat "$fx/out")"
heavy -l outer -- /bin/sh -c 'sleep 1; /bin/bash "$1" -l late -t 2 -- /bin/echo ran >"$2" 2>&1; echo "$?" >>"$2"' sh "$HEAVY" "$fx/plain" 2>/dev/null
has "（比べる相手）鍵を持った処理の中なら、走る" "ran" "$(cat "$fx/plain")"
heavy -l outer -- /bin/sh -c '(sleep 2; /bin/bash "$1" -l late -t 2 -- /bin/echo ran >"$2" 2>&1; echo "$?" >>"$2") &' sh "$HEAVY" "$fx/late" 2>/dev/null
mkdir "$lock"
printf 'label=alive\npid=%s\nsince=x\ncmd=x\n' "$alive_pid" >"$lock/owner"
sleep 5.5
check "鍵を返した処理が残した子は、今の持ち主を待つ" 75 "$(tail -1 "$fx/late")"
rm -rf "$lock"

# --- 負荷が高い間は、鍵を持ったまま待つ
echo 30.01 >"$fx/load"
: >"$log"
heavy -l L -- /bin/sh -c "$job" L "$log" 0 2>"$fx/err" &
sleep 1.5
check "負荷がコア数の3倍を超えていたら、始めない" "" "$(cat "$log")"
check "負荷を待つ間も、鍵を持つ（待つ人が何人もいると、下がった時に一斉に始まるため）" "$lock" "$(ls -d "$lock" 2>/dev/null)"
echo 30.00 >"$fx/load"
wait
has "負荷が下がったら始める" "L end" "$(cat "$log")"
has "負荷を待っていることを言う" "負荷が下がるのを待つ" "$(cat "$fx/err")"
echo 99.00 >"$fx/load"
mkdir -p "$fx/nosleep"
printf '#!/bin/sh\necho x >>"%s"\n' "$fx/slept" >"$fx/nosleep/sleep"
chmod +x "$fx/nosleep/sleep"
PATH="$fx/nosleep:$PATH" heavy -l M -- /bin/echo ran >"$fx/out" 2>/dev/null
has "負荷が下がらなくても、いつかは始める" "ran" "$(cat "$fx/out")"
check "負荷を待つのは5分まで" 300 "$(wc -l <"$fx/slept" | tr -d ' ')"
echo 2.50 >"$fx/load"
mkdir -p "$fx/nosysctl"
printf '#!/bin/sh\nexit 1\n' >"$fx/nosysctl/sysctl"
chmod +x "$fx/nosysctl/sysctl"
out=$(PATH="$fx/nosysctl:$PATH" heavy -l N -- /bin/echo ran 2>/dev/null)
check "負荷を読めない環境でも、コマンドは走らせる" "ran" "$out"

# --- コマンドの名前を、包みの側の都合で読み替えない
printf '#!/bin/sh\necho "本物 $*"\n' >"$fx/bin/release"
cp "$fx/bin/release" "$fx/bin/-c"
chmod +x "$fx/bin/release" "$fx/bin/-c"
check "包みの中の関数と同じ名前のコマンドも走る" "本物 a" "$(heavy -l x -- release a 2>/dev/null)"
check "- で始まるコマンドを、オプションと読まない" "本物 b" "$(heavy -l x -- -c b 2>/dev/null)"
check "- で始まるコマンドを、入れ子でもオプションと読まない" "本物 b" "$(heavy -l x -- /bin/bash "$HEAVY" -l y -t 2 -- -c b 2>/dev/null)"

# --- 終了コードをそのまま返す
heavy -l x -- /bin/sh -c 'exit 3' 2>/dev/null
check "コマンドの終了コードを返す" 3 "$?"
check "失敗しても鍵を返す" "" "$(ls -d "$lock" 2>/dev/null)"

# --- 持ち主の書き方
heavy -l "ラベル" -- /bin/sh -c 'cat "$1" >"$2"' sh "$lock/owner" "$fx/owner.copy" "改行を
含む引数" 2>/dev/null
check "持ち主は4行（改行入りの引数でも増えない）" 4 "$(wc -l <"$fx/owner.copy" | tr -d ' ')"
check "pid= は1行" 1 "$(grep -c '^pid=' "$fx/owner.copy")"
has "ラベルを書く" "label=ラベル" "$(cat "$fx/owner.copy")"

# --- 持ち主が消えた鍵は外して取る
mkdir "$lock"
printf 'label=dead\npid=%s\nsince=x\ncmd=x\n' "$(dead_pid)" >"$lock/owner"
out=$(heavy -l C -- /bin/echo ran 2>&1)
check "持ち主が消えた鍵: 終了コード" 0 "$?"
has "持ち主が消えた鍵: 外したと言う" "持ち主のプロセスが消えた鍵を外す" "$out"
has "持ち主が消えた鍵: 走る" "ran" "$out"

# --- 持ち主が生きている鍵は待つ。上限で 75
mkdir "$lock"
printf 'label=alive\npid=%s\nsince=x\ncmd=x\n' "$alive_pid" >"$lock/owner"
heavy -l D -t 2 -- /bin/echo ran >"$fx/out" 2>&1
check "待ちの上限: 終了コード" 75 "$?"
lacks "待ちの上限: 走らない" "ran" "$(cat "$fx/out")"
check "待ちの上限: 人の鍵を消さない" "$lock" "$(ls -d "$lock" 2>/dev/null)"
rm -rf "$lock"

# --- pid= の無い持ち主（手で作った鍵）は外さない
mkdir "$lock"
dead_pid >"$lock/owner"
touch -t "$(date -v-3M '+%Y%m%d%H%M.%S')" "$lock"
heavy -l E -t 2 -- /bin/echo ran >"$fx/out" 2>&1
check "pid= の無い鍵は外さない" 75 "$?"
rm -rf "$lock"

# --- 持ち主を書く前に落ちた人の鍵。作ったばかりの鍵は、いま書くところかもしれないので待つ
mkdir "$lock"
heavy -l E -t 1 -- /bin/echo ran >"$fx/out" 2>&1
check "作ったばかりの、持ち主の無い鍵は外さない" 75 "$?"
touch -t "$(date -v-3M '+%Y%m%d%H%M.%S')" "$lock"
out=$(heavy -l E -t 1 -- /bin/echo ran 2>/dev/null)
check "1分たっても持ち主の無い鍵は外す" "ran" "$out"
rm -rf "$lock"

# --- 鍵を作れない場所なら、待たずに止まる
mkdir -p "$fx/badid"
printf '#!/bin/sh\necho no-such-dir/x\n' >"$fx/badid/id"
chmod +x "$fx/badid/id"
PATH="$fx/badid:$PATH" heavy -l x -t 20 -- /bin/echo ran >"$fx/out" 2>&1
check "鍵を作れない: 終了コード" 73 "$?"
has "鍵を作れない: 場所を言う" "no-such-dir/x" "$(cat "$fx/out")"
lacks "鍵を作れない: 走らない" "ran" "$(cat "$fx/out")"

# --- 持ち主が消えた鍵を、2人が同時に外しにいく。片方の rm を3秒遅らせて窓を広げる
: >"$log"
mkdir -p "$fx/slowbin"
printf '#!/bin/sh\nsleep 3\nexec /bin/rm "$@"\n' >"$fx/slowbin/rm"
chmod +x "$fx/slowbin/rm"
mkdir "$lock"
printf 'label=dead\npid=%s\nsince=x\ncmd=x\n' "$(dead_pid)" >"$lock/owner"
(cd "$fx/repo" && PATH="$fx/slowbin:$PATH" /bin/bash "$HEAVY" -l S -- /bin/sh -c "$job" S "$log" 3 2>/dev/null) &
sleep 1
heavy -l F -- /bin/sh -c "$job" F "$log" 3 2>/dev/null &
sleep 5
heavy -l G -- /bin/sh -c "$job" G "$log" 1 2>/dev/null &
wait
no_overlap "外す所の競合: 遅い人と速い人が重ならない" S F
no_overlap "外す所の競合: 3人目も重ならない（S と）" S G
no_overlap "外す所の競合: 3人目も重ならない（F と）" F G
check "外す所の競合: 印が残らない" "" "$(ls -d "$lock.break" 2>/dev/null)"

# --- 後始末は自分の鍵だけ。走っている間に持ち主が変わっていたら、終わっても消さない
heavy -l H -- /bin/sh -c 'printf "label=other\npid=%s\n" "$2" >"$1/owner"; sleep 1' sh "$lock" "$alive_pid" 2>/dev/null
check "持ち主が変わった鍵は消さない" "$lock" "$(ls -d "$lock" 2>/dev/null)"
rm -rf "$lock"

# --- 包みのシェルに TERM が届いても、中の処理が終わるまで鍵を持つ
: >"$log"
(cd "$fx/repo" && exec /bin/bash "$HEAVY" -l T -- /bin/sh -c "$job" T "$log" 3) 2>/dev/null &
wpid=$!
sleep 1
kill -TERM "$wpid" 2>/dev/null
sleep 1
check "TERM の後も、中の処理が動いている間は鍵がある" "$lock" "$(ls -d "$lock" 2>/dev/null)"
wait "$wpid" 2>/dev/null
check "TERM を受けた包みは 143 で終わる" 143 "$?"
check "中の処理が終わったら鍵を返す" "" "$(ls -d "$lock" 2>/dev/null)"
has "中の処理は最後まで走る" "T end" "$(cat "$log")"

# --- 引数が足りない
heavy -l X 2>/dev/null
check "コマンドが無い: 終了コード" 2 "$?"

finish
