#!/usr/bin/env bash
# 重い処理（ビルド、テスト、検査、フックの付いた git commit と git push、シミュレータの起動）を、この Mac で1本ずつ回す。
# 何人もの子が同時に回すと、時間切れや、固定のポートの取り合いで落ちる（2026-11-21）。別のリポジトリの子とも同じ CPU を取り合い、
# シミュレータのアプリが起動しきれずに、強制終了のダイアログが利用者の画面に出た（2026-12-22）。
#
# 使い方: heavy.sh -l <ラベル> [-t 待つ上限の秒] -- <コマンド...>
#   例: heavy.sh -l 101 -- git push -u origin HEAD
#       heavy.sh -l 102 -- env LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 git commit -F /path/to/msg
#       heavy.sh -l 103 -- ./gradlew --max-workers=4 test
#       heavy.sh -l tower -- sh -c 'while kill -0 <pid> 2>/dev/null; do sleep 10; done'   （先に走っていた処理が終わるまで鍵を持つ）
# 鍵を取った後も、負荷（1分の平均）がコア数の3倍を超えている間は、始めずに待つ（5分まで）。
# 鍵を持った処理の中でもう一度呼ぶと、待たずにそのまま走る。中で並列に動かした分や、裏に残した分は、1本ずつにならない。
#
# 鍵の持ち主は /tmp/tower-heavy-<利用者の番号>.lock/owner。持ち主のプロセスが消えていれば外して取る。
#   置き場所が /tmp なのは、TMPDIR がセッションごとに違っても同じ場所になり、再起動で消えるから（残ると、同じ pid の別のプロセスを持ち主と間違える）。
#   外すのは1人ずつ（鍵の名前に .break を付けたフォルダを作れた人だけ）で、その中で持ち主を読み直してから外す。
#   2人が同時に外しにいくと、先に取り直した人の鍵を後の人が消して、2本が重なる。
#   後始末は自分の鍵だけを消す。持ち主が自分でなくなっていたら触らない。
# 待ちの間隔は2秒。TOWER_HEAVY_POLL で変えられる（テスト用）。
#
# 知っている穴: この包みのシェルだけが SIGKILL されると、中の処理が生きていても「持ち主が消えた」と見なされ、次が入る。
#   中の処理を & で起こして pid を持ち主に書けば見分けられるが、ジョブ制御の無い bash では & で起こした子は
#   SIGINT を無視するので、割り込みで止まらなくなる（確かめた）。前面で動かす形は変えない。
set -euo pipefail

usage() { sed -n '/^# 使い方/,/^#  *heavy.sh -l tower/p' "$0" >&2; }

label=""
max_wait=7200
while getopts "l:t:" o; do
  case $o in
    l) label=$OPTARG ;;
    t) max_wait=$OPTARG ;;
    *)
      usage
      exit 2
      ;;
  esac
done
shift $((OPTIND - 1))
[ "${1:-}" = "--" ] && shift
if [ -z "$label" ] || [ $# -eq 0 ]; then
  usage
  exit 2
fi

lock="/tmp/tower-heavy-$(id -u).lock"
breaker="$lock.break"
poll=${TOWER_HEAVY_POLL:-2}

# 持ち主の pid。cmd= に改行入りの引数が書かれていても、最初の pid= だけを読む
owner_pid() { sed -n 's/^pid=//p' "$lock/owner" 2>/dev/null | head -1 || true; }

# 環境変数で伝えると、env -i を挟んだときに切れ、鍵を返した後も残った子に伝わったままになるので、プロセスの親子で見る
owned_by_ancestor() {
  local pid
  pid=$(owner_pid)
  [ -n "$pid" ] && ps -axo pid=,ppid= | awk -v me="$$" -v owner="$pid" '
    { parent[$1] = $2 }
    END { while (me > 1 && me != owner) me = parent[me]; exit me != owner }'
}

# pid= の無い owner は、手で作った鍵。消えたかどうか分からないので外さない
abandoned() {
  local pid
  pid=$(owner_pid)
  if [ -n "$pid" ]; then
    ! kill -0 "$pid" 2>/dev/null
  else
    [ ! -e "$lock/owner" ] && [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]
  fi
}

if owned_by_ancestor; then
  exec -- "$@"
fi

waited=0
missing=0
until mkdir "$lock" 2>/dev/null; do
  # 鍵が無いのに作れない。1回なら、見る直前に返されただけのことがある
  if [ -e "$lock" ]; then missing=0; else missing=$((missing + 1)); fi
  if [ "$missing" -ge 3 ]; then
    echo "鍵を作れない: ${lock}" >&2
    exit 73
  fi
  owner=$({ tr '\n' ' ' <"$lock/owner"; } 2>/dev/null || echo "?")
  if abandoned; then
    # 外す途中で落ちた人の印が残っていたら片付ける（ふつうは一瞬で消える）
    if [ -n "$(find "$breaker" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then rmdir "$breaker" 2>/dev/null || true; fi
    if mkdir "$breaker" 2>/dev/null; then
      if abandoned; then
        echo "持ち主のプロセスが消えた鍵を外す: ${owner}" >&2
        rm -rf "$lock"
      fi
      rmdir "$breaker" 2>/dev/null || true
      continue
    fi
    # ほかの人が外している最中。下で待ってから見直す
  fi
  if [ "$waited" -ge "$max_wait" ]; then
    echo "待ちきれなかった（${max_wait} 秒）。持ち主: ${owner}" >&2
    exit 75
  fi
  if [ $((waited % 300)) -eq 0 ]; then
    echo "鍵が空くのを待つ（${waited} 秒）。持ち主: ${owner}" >&2
  fi
  sleep "$poll"
  waited=$((waited + poll))
done

held=1
release() {
  [ "$held" = 1 ] || return 0
  held=0
  p=$(owner_pid)
  # 持ち主が書かれる前（空）か、自分のときだけ消す。外されて、ほかの人が取り直していたら触らない
  if [ -z "$p" ] || [ "$p" = "$$" ]; then rm -rf "$lock"; fi
}
trap release EXIT
# 止める合図を受けたら、鍵を返して終わる（返した後に、鍵を持たないまま先へ進まない）。
# 中の処理が動いている間に届いた合図は、bash がその処理の終わりまで待ってから扱うので、鍵は処理が終わるまで持ったまま
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
printf 'label=%s\npid=%s\nsince=%s\ncmd=%s\n' "$label" "$$" "$(date '+%m-%d %H:%M:%S')" "$(printf '%s' "$*" | tr '\n' ' ')" >"$lock/owner"
echo "鍵を取った（${label}）: $*" >&2

# 負荷がコア数の3倍を超えていたら、いまの値と上限を書く。読めない環境では何も書かない（待たない）
overload() {
  PATH="$PATH:/usr/sbin" sysctl -n vm.loadavg hw.ncpu 2>/dev/null |
    awk 'NR == 1 { load = $2 } NR == 2 && load > $1 * 3 { printf "いま %s。%d 以下で始める", load, $1 * 3 }'
}
calming=0
while over=$(overload) && [ -n "$over" ] && [ "$calming" -lt 300 ]; do
  [ "$calming" -gt 0 ] || echo "負荷が下がるのを待つ（${over}）" >&2
  sleep "$poll"
  calming=$((calming + poll))
done

command -- "$@"
