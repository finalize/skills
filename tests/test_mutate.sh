#!/usr/bin/env bash
# effective-tests の mutate.py: 結果の見分けと、必ず元に戻すこと。使い捨てのフォルダと Python の unittest で流す。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/.." && pwd -P)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
MUTATE=${MUTATE_PY:-$repo/skills/effective-tests/scripts/mutate.py}

fx=$(new_tmp) || exit 1
trap 'rm -rf "$fx"' EXIT
export TMPDIR="$fx/tmp"
mkdir -p "$TMPDIR"

app="$fx/app"
source_text='def fits(n, high):
    return n < high


def label(n):
    return "多い" if n > 100 else "少ない"'
fresh() { # 実装とテストを作り直す
  rm -rf "$app"
  mkdir -p "$app"
  printf '%s\n' "$source_text" >"$app/price.py"
  cat >"$app/test_price.py" <<'PY'
import unittest
from price import fits, label
class Price(unittest.TestCase):
    def test_上限と同じなら入らない(self):
        self.assertFalse(fits(5, 5))
    def test_上限より小さければ入る(self):
        self.assertTrue(fits(4, 5))
    def test_文字を返す(self):
        self.assertIsInstance(label(1), str)
PY
}
spec() { printf '%s' "$1" >"$fx/spec.json"; }
mutate() { # mutate [オプション...] -- コマンド...  出力は out に、終了コードは code に入る
  local options=()
  while [ "$1" != "--" ]; do
    options+=("$1")
    shift
  done
  out=$(python3 "$MUTATE" -C "$app" ${options[@]+"${options[@]}"} "$fx/spec.json" "$@" 2>&1)
  code=$?
}
source_now() { cat "$app/price.py"; }
wait_for() { # wait_for <ファイル> : できるまで待つ（最大10秒）
  local tries=0
  until [ -s "$1" ] || [ "$tries" -ge 100 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
  [ -s "$1" ]
}
UNIT=(-- python3 -m unittest)

# --- 結果の見分け
fresh
spec '[{"name": "上限と同じでも入れる", "file": "price.py", "from": "n < high", "to": "n <= high"}]'
mutate "${UNIT[@]}"
check "全部落ちれば 0 で終わる" 0 "$code"
has "落ちた: 名前を出す" "落ちた  上限と同じでも入れる" "$out"
has "落ちた: 落ちたテストを出す（狙ったテストかを見るため）" "test_上限と同じなら入らない" "$out"
check "落ちた後、元に戻っている" "$source_text" "$(source_now)"

spec '[{"name": "何でも入れる", "file": "price.py", "from": "n < high", "to": "n"}, {"name": "何も入れない", "file": "price.py", "from": "return n < high", "to": "raise ValueError"}]'
mutate "${UNIT[@]}"
has "落ちた: 2つ目からの名前も出す（狙ったテストが先頭とは限らないため）" "test_上限より小さければ入る" "$(printf '%s' "$out" | sed -n '/何も入れない/,$p')"
has "落ちた: 2つ目からの名前も出す（もう片方）" "test_上限と同じなら入らない" "$(printf '%s' "$out" | sed -n '/何も入れない/,$p')"

spec '[{"name": "百を境にしない", "file": "price.py", "from": "n > 100", "to": "False"}]'
mutate "${UNIT[@]}"
check "落ちないものがあれば 1 で終わる" 1 "$code"
has "落ちなかった: 名前を出す" "落ちなかった  百を境にしない" "$out"
has "落ちなかった: 場所を出す" "price.py:6" "$out"

spec '[{"name": "文法を壊す", "file": "price.py", "from": "return n < high", "to": "return n <"}]'
mutate "${UNIT[@]}"
check "読み込めないだけの壊し方は、落ちたと数えない: 終了コード" 1 "$code"
has "読み込めないだけの壊し方は、落ちたと数えない: 結果" "確かめになっていない  文法を壊す" "$out"
has "読み込めないだけの壊し方は、理由を出す" "SyntaxError" "$out"
check "読み込めない壊し方の後も、元に戻っている" "$source_text" "$(source_now)"

cat >"$app/hang.sh" <<'SH'
#!/bin/sh
grep -q 'n < high' price.py && exit 0
sleep 300 &
echo $! >"$1"
wait
SH
spec '[{"name": "返ってこない", "file": "price.py", "from": "n < high", "to": "True"}]'
mutate -t 1 -- /bin/sh hang.sh "$fx/grandchild"
check "時間切れ: 終了コード" 1 "$code"
has "時間切れ: 落ちたとも落ちなかったとも言わない" "時間切れ  返ってこない" "$out"
sleep 0.3
if kill -0 "$(cat "$fx/grandchild")" 2>/dev/null; then
  ng "時間切れでは、テストが起こした孫のプロセスも止める（残ると負荷が積もる）"
  kill "$(cat "$fx/grandchild")"
else
  ok "時間切れでは、テストが起こした孫のプロセスも止める（残ると負荷が積もる）"
fi
check "時間切れの後も、元に戻っている" "$source_text" "$(source_now)"

# --- 道具ごとの落ち方。行の形は、本物の道具で落として見たもの（2026-12-23）
shape() { # shape <説明> <期待する結果> <出力>
  printf '%s\n' "$3" >"$app/shape.txt"
  spec '[{"name": "x", "file": "price.py", "from": "n < high", "to": "True"}]'
  mutate -- /bin/sh -c 'grep -q "n < high" price.py || { cat shape.txt; exit 1; }'
  has "$1" "$2  x" "$out"
}
shape "vitest" 落ちた ' FAIL  a.test.ts > 組 > 中の名前'
shape "vitest（色つき）" 落ちた "$(printf '\033[41m\033[1m FAIL \033[22m\033[49m a.test.ts\033[2m > \033[22m外の名前')"
shape "Gradle" 落ちた 'PriceTest > 上限と同じなら、断る FAILED'
shape "Swift Testing" 落ちた '✘ Test "負の数も足せる" failed after 0.001 seconds with 1 issue.'
shape "XCTest" 落ちた "Test Case '-[LibTests.OldTests testOld]' failed (0.058 seconds)."
shape "go test" 落ちた '    --- FAIL: TestAdd/負の数 (0.00s)'
shape "pytest" 落ちた 'FAILED test_a.py::TestK::test_k - RuntimeError: x - y'
shape "pytest（場所に空白がある）" 落ちた 'FAILED tests/price rules/test_a.py::test_limit - AssertionError'
shape "node --test" 落ちた '✖ 足し算 (0.674875ms)'
shape "node --test（TAP）" 落ちた '    not ok 1 - 中'
shape "vitest: 読み込めない" 確かめになっていない ' FAIL  b.test.ts [ b.test.ts ]
Error: Transform failed with 1 error:'
shape "Gradle: コンパイルできない" 確かめになっていない '> Task :app:compileDebugKotlin FAILED
e: file:///app/Price.kt:11:28 Cannot infer type for type parameter T.'
shape "Swift: コンパイルできない" 確かめになっていない "Lib.swift:1:50: error: cannot find 'c' in scope
error: Build failed"
shape "Swift Testing: まとめの行だけでは、落ちたと数えない" 確かめになっていない '✘ Test run with 4 tests in 1 suite failed after 0.001 seconds with 3 issues.'
shape "go test: コンパイルできない" 確かめになっていない './a.go:2:37: undefined: c
FAIL	x [build failed]'
shape "pytest: 読み込めない" 確かめになっていない 'ERROR test_a.py'
shape "node --test: 読み込めない" 確かめになっていない '✖ b.test.mjs (35.671167ms)'
shape "node --test（TAP）: 読み込めない" 確かめになっていない 'not ok 1 - b.test.mjs'
shape "unittest に似た、ビルドの失敗の行" 確かめになっていない 'ERROR: build (failed)'

printf 'BROKEN one\n' >"$app/shape.txt"
mutate -f '^BROKEN (.+)' -- /bin/sh -c 'grep -q "n < high" price.py || { cat shape.txt; exit 1; }'
has "-f で、知らない道具の落ちた行を渡せる" "← one" "$out"

# --- 速いテストで、前のキャッシュを使い回さない（.pyc は秒と長さしか見ない）
fresh
spec '[{"name": "向きを逆にする", "file": "price.py", "from": "n < high", "to": "n > high"}]'
mutate "${UNIT[@]}"
has "同じ長さに壊しても、壊した中身で流れる" "落ちた  向きを逆にする" "$out"
(cd "$app" && python3 -m unittest >/dev/null 2>&1)
check "終わった後に流すと、元の中身で流れる" 0 "$?"

# --- 流す前に止まるもの。テストは1回も流さない
fresh
spec '[{"name": "無い文字列", "file": "price.py", "from": "n << high", "to": ""},
 {"name": "二つある", "file": "price.py", "from": "return", "to": ""},
 {"name": "外のファイル", "file": "../spec.json", "from": "name", "to": ""},
 {"name": "同じ中身", "file": "price.py", "from": "n < high", "to": "n < high"},
 {"file": "price.py"}]'
mutate -- /usr/bin/touch ran
check "当てられないとき: 終了コード" 2 "$code"
has "当てられないとき: 0 か所" "1. 無い文字列: from が 0 か所" "$out"
has "当てられないとき: 2 か所" "2. 二つある: from が 2 か所" "$out"
has "当てられないとき: 写しの外は壊さない" "3. 外のファイル: file が" "$out"
has "当てられないとき: 中身が変わらない" "4. 同じ中身: from が空か、to と同じ" "$out"
has "当てられないとき: 鍵が足りない" "5. （名前なし）: name・file・from・to" "$out"
check "当てられないとき: テストを流さない" "" "$(ls "$app/ran" 2>/dev/null)"

spec '[{"name": "x", "file": "price.py", "from": "n < high", "to": "True"}]'
mutate -- /bin/sh -c 'echo "--- FAIL: TestA (0.00s)"; exit 1'
check "壊す前から落ちていれば止まる" 2 "$code"
has "壊す前から落ちているテストを出す" "TestA" "$out"
lacks "壊す前から落ちていれば、壊して流さない（何を壊しても落ちて見えるため）" "落ちた  x" "$out"
mutate -- /bin/sh -c 'echo "--- FAIL: TestA (0.00s)" | cat'
check "落ちたテストがあるのに 0 で終わるコマンドは、通ったと見なさない（パイプの後ろの終了コードを見ているとき）" 2 "$code"

mutate -- /bin/sh -c 'grep -q "n < high" price.py && [ ! -e dirty ] && exit 0; touch dirty; echo "--- FAIL: TestA (0.00s)"; exit 1'
check "戻した後に落ちれば、結果を信じない: 終了コード" 2 "$code"
has "戻した後に落ちれば、結果を信じない: 理由" "上の結果は当てにならない" "$out"

fresh
mutate -- /bin/sh -c 'grep -q "n < high" price.py || sed -i "" "s/return True/return n < high/" price.py'
has "テストのコマンドが元の中身に作り直したら、落ちなかったと言わない（壊した中身で流れていないため）" "確かめになっていない  x" "$out"

fresh
mutate -- /usr/bin/sed -i '' 's/high/top/' price.py
has "壊す前の流しで中身が変わり、当たらなくなったものは、落ちなかったと言わない" "確かめになっていない  x" "$out"

fresh
mutate -- ./no-such-runner
check "コマンドを起こせないときは 2 で終わる（1 だと、落ちなかったものがあるように見える）" 2 "$code"

fresh
chmod 755 "$app/price.py"
ln "$app/price.py" "$fx/linked.py"
mutate -- /bin/sh -c 'grep -q "n < high" price.py || cp ../linked.py ../seen.py'
check "ハードリンクで作った写しでも、元のファイルは壊さない" "$source_text" "$(cat "$fx/seen.py")"
check "実行権限が変わらない" "-rwxr-xr-x" "$(stat -f %Sp "$app/price.py")"

printf 'x = "aaa"\n' >"$app/overlap.py"
spec '[{"name": "重なって当たる", "file": "overlap.py", "from": "aa", "to": "b"}]'
mutate -- /usr/bin/true
has "重なって2か所に当たるものも断る" "from が 2 か所" "$out"

# --- 一部だけを流す
fresh
spec '[{"name": "一", "file": "price.py", "from": "n < high", "to": "n <= high", "tests": ["test_price.Price.test_上限と同じなら入らない"]},
 {"name": "二", "file": "price.py", "from": "n < high", "to": "n <= high", "tests": ["test_price.Price.test_文字を返す"]},
 {"name": "三", "file": "price.py", "from": "n < high", "to": "False"}]'
mutate "${UNIT[@]}"
has "tests を書いたものは、そのテストだけで見る（落ちる方）" "落ちた  一" "$out"
has "tests を書いたものは、そのテストだけで見る（落ちない方）" "落ちなかった  二" "$out"
mutate -s 1/2 "${UNIT[@]}"
has "-s 1/2 は 1 つ目と 3 つ目" "一 三" "$(printf '%s' "$out" | sed -n 's/^落ち[^ ]*  //p' | tr '\n' ' ')"
mutate -s 2/2 "${UNIT[@]}"
has "-s 2/2 は残り" "壊した 1: 落ちた 0、落ちなかった 1" "$out"
mutate -s 4/4 "${UNIT[@]}"
check "-s で1件も当たらなければ 2 で終わる（0 だと、全部落ちたように見える）" 2 "$code"

# --- 途中で止められたとき。壊れたまま残すと、そのままコミットされうる
cat >"$app/slow.sh" <<'SH'
#!/bin/sh
grep -q 'n < high' price.py && exit 0
sleep 300 &
echo $! >"$1"
wait
SH
spec '[{"name": "x", "file": "price.py", "from": "n < high", "to": "True"}, {"name": "y", "file": "price.py", "from": "n > 100", "to": "True"}]'
start_slow() { # 壊した状態で止まっている mutate.py を起こす。pid は slow に入る
  rm -f "$fx/started"
  python3 "$MUTATE" -C "$app" "$fx/spec.json" -- /bin/sh slow.sh "$fx/started" >"$fx/slow.out" 2>&1 &
  slow=$!
  wait_for "$fx/started" && return
  ng "（前提）テストを起こせない: $(cat "$fx/slow.out")"
  finish
  exit 1
}
start_slow
lacks "（前提）止める前は壊れている" "n < high" "$(source_now)"
kill -TERM "$slow"
wait "$slow"
check "TERM を受けたら 143 で終わる" 143 "$?"
check "TERM を受けたら、元に戻す" "$source_text" "$(source_now)"
lacks "TERM を受けたら、次の壊し方に進まない" "  y" "$(cat "$fx/slow.out")"
lacks "TERM で途中になった1件は、結果に出さない" "  x" "$(cat "$fx/slow.out")"
if kill -0 "$(cat "$fx/started")" 2>/dev/null; then ng "TERM を受けたら、流しているテストも止める"; else ok "TERM を受けたら、流しているテストも止める"; fi

start_slow
mutate -- /usr/bin/touch ran
check "同じ場所で2つ目は動かない（互いの壊した中身で落ちるため）" 2 "$code"
check "2つ目は、テストを流さない" "" "$(ls "$app/ran" 2>/dev/null)"
kill -KILL "$slow"
wait "$slow" 2>/dev/null
kill "$(cat "$fx/started")" 2>/dev/null
lacks "（前提）KILL では壊れたまま残る" "n < high" "$(source_now)"
mutate -- /usr/bin/true
has "KILL で残った壊れは、次の回が戻す" "元に戻した: $app/price.py" "$out"
check "KILL で残った壊れは、次の回が戻す: 中身" "$source_text" "$(source_now)"

for journal in "$TMPDIR"/mutate-*.json; do printf '{"path": "' >"$journal"; done
mutate -- /usr/bin/true
has "控えが書きかけで終わっていても、次の回は動く（控えを書き終えてから壊すので、中身は無傷）" "落ちなかった  x" "$out"

start_slow
echo "# 流している間に、人が足した行" >>"$app/price.py"
kill -TERM "$slow"
wait "$slow"
check "流している間に書き換えられたら、2 で終わる" 2 "$?"
has "流している間に書き換えられたら、その書き換えを消さない" "人が足した行" "$(source_now)"
has "流している間に書き換えられたら、控えの場所を出す" "$TMPDIR/mutate-" "$(cat "$fx/slow.out")"

finish
