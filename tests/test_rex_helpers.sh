#!/usr/bin/env bash
# dispatch-tasks の peek.sh と launch.sh。偽の rex と偽の claude で流す（本物の Rex には何も送らない）。
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd "$here/.." && pwd -P)
# shellcheck source=tests/lib.sh
. "$here/lib.sh"
SC=${TOWER_SCRIPTS:-$repo/skills/dispatch-tasks/scripts}

fx=$(new_tmp)
trap 'rm -rf "$fx"' EXIT
st="$fx/st"
mkdir -p "$fx/work dir"
export TOWER_PEEK_POLL=1

reset() {
  rm -rf "$st"
  mkdir -p "$st"
}
peek() { FAKE_STATE="$st" PATH="$here/fake:/usr/bin:/bin" /bin/bash "$SC/peek.sh" "$@"; }
launch() { FAKE_STATE="$st" PATH="$here/fake:/usr/bin:/bin" TOWER_CLAUDE_BIN=claude /bin/bash "$SC/launch.sh" "$@"; }

# --- peek.sh: 画面をそのまま見る
reset
printf 'line1\n\nline2\n' >"$st/screen"
out=$(peek -s S -b B)
check "peek: 終了コード" 0 "$?"
check "peek: 空行を除いて出す" "line1
line2" "$out"

reset
printf '\n\n   \n' >"$st/screen"
out=$(peek -s S -b B)
check "peek: 画面が空でも終了コード 0" 0 "$?"
check "peek: 画面が空なら何も出さない" "" "$out"

reset
echo GONE >"$st/screen"
out=$(peek -s S -b B 2>/dev/null)
check "peek: セッションが無ければ終了コード 1" 1 "$?"
check "peek: セッションが無ければ GONE" "GONE" "$out"

# --- peek.sh -w: 止まるか、確認の画面が出るまで待つ
reset
printf 'working\n  esc to interrupt\n' >"$st/screen.1"
printf 'working\n  esc to interrupt\n' >"$st/screen.2"
printf 'done\n❯ \n' >"$st/screen"
check "peek -w: 目印が消えたら IDLE" "IDLE" "$(peek -s S -b B -w -t 30 | head -1)"

reset
printf 'working\n  esc to interrupt\n' >"$st/screen"
check "peek -w: 動き続けていれば TIMEOUT" "TIMEOUT" "$(peek -s S -b B -w -t 3 | head -1)"

# 確認の画面は、Claude Code 2.1.354 の本物の画面の写し（2026-12-22。上の会話と、幅いっぱいの罫線は縮めた）
reset
cat >"$st/screen" <<'EOF'
⏺ Pushing the current HEAD to origin once
  ⎿  $ git push origin HEAD
──────────────────────────────
 Bash command
 Push the current HEAD to origin once

 Do you want to proceed?
 ❯ 1. Yes
   2. Yes, and don’t ask again for: git push *
   3. Yes, and switch to auto mode · auto mode handles these prompts for you
   4. No

 tab to amend · ctrl+x r to report unwanted prompt · esc to cancel
────────────────── label ─
EOF
check "peek -w: 許可の画面は PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"

reset
cat >"$st/screen" <<'EOF'
 Trust this folder?
 /work/app
 Files here can run code without asking. Learn more

 ❯ No, exit
   Yes, I trust this folder

 enter to confirm · esc to cancel
EOF
check "peek -w: フォルダの信頼の画面は PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"

reset
cat >"$st/screen" <<'EOF'
  Ask · 色
  どちらの色にしますか？
  ❯ 1. 赤
       赤を選びます
    2. 青
       青を選びます
    3. Type something else

  ↑/↓ to navigate · enter to select · esc to cancel
────────────────── label ─
EOF
out=$(peek -s S -b B -w -t 30)
check "peek -w: 見つけたら終了コード 0" 0 "$?"
check "peek -w: 質問の画面は PROMPT（2.1.354 では、止まったと取り違えていた）" "PROMPT" "$(head -1 <<<"$out")"
has "peek -w: 状態の後に、画面も出す" "どちらの色にしますか？" "$out"

# 狭いペインでは、ほかのキーの案内が落ちて、これだけが残る（30桁の本物の画面の写し）
reset
cat >"$st/screen" <<'EOF'
  Ask · 色
  どちらの色にしますか？
  ❯ 1. 赤
       赤を選択
    2. 青
       青を選択
    3. Type something else
  esc to cancel
────────────────── label ─
EOF
check "peek -w: 狭いペインの質問の画面も PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"

# いちばん下の案内の文言が変わっても見分けられるように、残してある条件（本物の画面ではない）
reset
printf ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n' >"$st/screen"
check "peek -w: 案内が無くても、問いと番号つきの選択肢があれば PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"
reset
printf ' Switch model?\n ❯ 1. Yes, switch\n   2. No, go back\n' >"$st/screen"
check "peek -w: モデルの切り替えの画面は PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"

reset
cat >"$st/screen" <<'EOF'
⏺ 「Do you want to proceed?」と「Yes, I trust this folder」の画面は変えていない。
  案内の文は "Enter to confirm · Esc to cancel" と "Enter to select · esc to cancel" にそろえた
──────────────────────────────
❯ 
────────────────── label ─
  ⏸ manual mode on · ← 2 agents
EOF
check "peek -w: 本文に案内と同じ英語があるだけなら IDLE" "IDLE" "$(peek -s S -b B -w -t 30 | head -1)"

reset
printf '⏺ PR の説明を書いた。見出しは "Do you want the menu to stay open?" にした\n  次にテストを流す\n  esc to interrupt\n' >"$st/screen"
check "peek -w: 本文に同じ英語があるだけなら PROMPT にしない" "TIMEOUT" "$(peek -s S -b B -w -t 3 | head -1)"

reset
printf 'x\n  esc to interrupt\n' >"$st/screen.1"
printf 'x\n  esc to interrupt\n' >"$st/screen.2"
echo GONE >"$st/screen"
out=$(peek -s S -b B -w -t 30 2>/dev/null)
check "peek -w: 待っている途中で消えても終了コード 1" 1 "$?"
check "peek -w: 待っている途中で消えたら GONE" "GONE" "$out"

peek -s S >/dev/null 2>&1
check "peek: 引数が足りない" 2 "$?"

# --- peek.sh -S: 今の状態を1語で。案内の行は Claude Code 2.1.358 の本物の画面の写し（2026-12-30）
footer() { # footer <会話の終わり> <いちばん下の案内>
  reset
  printf '%s\n\n──────────────── label ─\n❯ \n────────────────\n  ⏵⏵ auto mode on · %s\n' "$1" "$2" >"$st/screen"
}
footer '✶ Tempering… (57s · ↓ 6.4k tokens)' '1 shell · esc to interrupt · ← 2 agents · ↓ to manage'
check "peek -S: 考えている間は、裏の処理があっても BUSY" "BUSY" "$(peek -s S -b B -S)"
footer '✻ Cooked for 5s · done 12:30 · 1 shell still running' '1 shell · ← 2 agents · ↓ to manage'
check "peek -S: 止まっていて、裏の処理が残っていれば WAITING" "WAITING" "$(peek -s S -b B -S)"
footer '✻ Cooked for 5s · done 12:30' 'PR #12 · 3 monitors'
check "peek -S: 案内の終わりが裏の見張りの数でも WAITING" "WAITING" "$(peek -s S -b B -S)"
footer '✻ Waiting for 1 background agent to finish' '← 2 agents'
check "peek -S: 裏のエージェントを待っていれば WAITING" "WAITING" "$(peek -s S -b B -S)"
footer '✻ Cooked for 5s · done 12:30 · 1 shell still running' '← 2 agents'
check "peek -S: 裏の処理が終わった後に会話に残る「still running」では WAITING にしない" "IDLE" "$(peek -s S -b B -S)"
reset
printf ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n esc to cancel\n' >"$st/screen"
check "peek -S: 確認の画面は PROMPT" "PROMPT" "$(peek -s S -b B -S)"
reset
echo GONE >"$st/screen"
check "peek -S: セッションが無ければ GONE" "GONE" "$(peek -s S -b B -S 2>/dev/null)"
reset
echo UNREACHABLE >"$st/screen"
check "peek -S: Rex に繋がらないだけなら、GONE と言わない（生きている子を起こし直さないため）" "UNREACHABLE" "$(peek -s S -b B -S 2>/dev/null)"

# --- peek.sh: 子が Rex に申告した状態（program_status）。JSON と画面は、Claude Code 2.1.358 と Rex 0.1.0-preview.25 の本物の写し（2026-12-31）
reports() { # reports <state> [記録に足す項目] [ほかの記録]
  printf '{"records":[{"state":"%s"%s,"app":"claude-code","effective_app":"claude-code","updated_at":"2026-12-31T01:12:56.407491+09:00","owner":{"pid":32539,"name":"claude"}}%s]}\n' \
    "$1" "${2:-}" "${3:-}" >"$st/status"
}
background=',{"id":"af16f8bfffa6d1726","state":"working","effective_app":"claude-code","updated_at":"2026-12-31T01:12:39.1+09:00","owner":{"pid":32539,"name":"claude"}}'

reset
cat >"$st/screen" <<'EOF'
⏺ 起こした
✻ Waiting for 1 background agent to finish
⏺ Agent "Foreground sleep then reply ok" finished · 17s
⏺ subagent が完了し、結果は「ok」でした。
✻ Crunched for 20s · done 1:12
────────────────── label ─
❯ 結果を教えて
──────────────────────────
  ⏸ manual mode on · ← 2 agents
EOF
reports "done"
check "peek -S: 裏のエージェントが終わった後に「Waiting for 1 background agent」が画面に残っていても IDLE" "IDLE" "$(peek -s S -b B -S)"

footer '✻ Cooked for 5s · done 12:30' '← 2 agents'
reports blocked ',"kind":"permission","msg":"approve Bash: git push"'
check "peek -S: 知らない文言の確認の画面でも、子が blocked と申告していれば PROMPT" "PROMPT" "$(peek -s S -b B -S)"
check "peek -w: 知らない文言の確認の画面でも、子が blocked と申告していれば PROMPT" "PROMPT" "$(peek -s S -b B -w -t 30 | head -1)"

footer '✶ Tempering… (57s)' '← 2 agents'
reports working
check "peek -S: 作業中の案内が画面に無くても、子が working と申告していれば BUSY" "BUSY" "$(peek -s S -b B -S)"
check "peek -w: 作業中の案内が画面に無くても、子が working と申告していれば待ち続ける" "TIMEOUT" "$(peek -s S -b B -w -t 4 | head -1)"

footer '✻ Cooked for 5s · done 12:30 · 1 shell still running' '1 shell · ← 2 agents · ↓ to manage'
reports working ',"msg":"1 shell still running"' "$background"
check "peek -S: 裏の処理を待つ子も working と申告するので、画面で見分けて WAITING" "WAITING" "$(peek -s S -b B -S)"
check "peek -w: 裏の処理だけが残っている子は、止まったとみなす" "IDLE" "$(peek -s S -b B -w -t 30 | head -1)"

for state in idle "done" error; do
  footer '⏺ 案内の「esc to interrupt」の文言を直した' '← 2 agents'
  reports "$state"
  check "peek -S: 会話に「esc to interrupt」とあっても、子が ${state} と申告していれば IDLE" "IDLE" "$(peek -s S -b B -S)"
done
check "peek -w: 会話に「esc to interrupt」とあっても、止まったと申告した子を待ち続けない" "IDLE" "$(peek -s S -b B -w -t 6 | head -1)"

reset
printf ' Switch model?\n ❯ 1. Yes, switch\n   2. No, go back\n' >"$st/screen"
reports idle
check "peek -S: 申告が idle でも、確認の画面が見えていれば PROMPT（send.sh の字が、画面の答えになるのを防ぐ）" "PROMPT" "$(peek -s S -b B -S)"

footer '✶ Tempering… (57s)' '1 shell · esc to interrupt · ← 2 agents'
reports working
printf ' Do you want to proceed?\n ❯ 1. Yes\n   2. No\n\n esc to cancel\n' >"$st/screen-after-status"
check "peek -S: 申告を聞いている間に確認の画面が出ても PROMPT" "PROMPT" "$(peek -s S -b B -S)"

unusable_status() { # unusable_status <なぜ使えないか> <program_status の返事>
  footer '✶ Tempering… (57s)' '1 shell · esc to interrupt · ← 2 agents'
  printf '%s\n' "$2" >"$st/status"
  check "peek -S: ${1}ときは、画面で見分ける" "BUSY" "$(peek -s S -b B -S)"
}
unusable_status "申告が無い" '{"records":[]}'
unusable_status "返事が JSON でない" 'not json'
unusable_status "返事が途中から壊れている" '{"records":[{"state":"done","app":"claude-code"}]} {"records":'
unusable_status "知らない状態を申告された" '{"records":[{"state":"paused","app":"claude-code"}]}'
unusable_status "申告したのが Claude Code でない" '{"records":[{"state":"done","app":"cargo"}]}'
unusable_status "申告が裏の処理の分だけの" '{"records":[{"id":"bebswx3yd","state":"done","app":"claude-code"}]}'
footer '✶ Tempering… (57s)' '1 shell · esc to interrupt · ← 2 agents'
reports "done"
echo 1 >"$st/status-rc"
check "peek -S: 申告を聞くのに失敗したら、返事の中身があっても使わず、画面で見分ける" "BUSY" "$(peek -s S -b B -S)"

# --- launch.sh
reset
cat >"$fx/brief.md" <<'EOF'
101 を担当してください（"引用符" と 'これ' と $(date) と `id` と $HOME を含む）。
2行目 \n はそのまま。
EOF
out=$(launch -l "101 メニュー" -C "$fx/work dir" -m opus -i "$fx/brief.md" -e xhigh)
check "launch: 終了コード" 0 "$?"
check "launch: session と block を返す" '{"session":"session:fake","block":"block:fake"}' "$out"
has "launch: ラベルを rex に渡す" "arg=101 メニュー" "$(cat "$st/rexnew.log")"
has "launch: 作業フォルダを rex に渡す" "arg=$fx/work dir" "$(cat "$st/rexnew.log")"
child=$(cat "$st/child.out")
has "launch: 引数は9つ（指示文は1つの引数）" "argc=9" "$child"
has "launch: モデルを渡す" "argv[2]=<<opus>>" "$child"
has "launch: 権限モードの既定は auto" "argv[4]=<<auto>>" "$child"
has "launch: effort を渡す" "argv[8]=<<xhigh>>" "$child"
has "launch: 指示文を崩さない" "argv[9]=<<$(cat "$fx/brief.md")>>" "$child"

# --- launch.sh -T: 起こした子を、司令塔の一覧に足す
reset
mkdir -p "$fx/tower"
out=$(cd "$fx" && launch -l "101 メニュー" -C "work dir" -m opus -i "$fx/brief.md" -T "$fx/tower")
check "launch -T: 出すものは変わらない" '{"session":"session:fake","block":"block:fake"}' "$out"
row='{"label":"101 メニュー","worktree":"'"$fx"'/work dir","session":"session:fake","block":"block:fake"}'
check "launch -T: 一覧に、絶対パスの worktree つきで足す" "$row" "$(cat "$fx/tower/children.jsonl")"
launch -l "102" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/tower" >/dev/null
check "launch -T: 2人目は、前の行を残して足す" "101 メニュー
102" "$(jq -r .label "$fx/tower/children.jsonl")"
reset
err=$(launch -l "102" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/tower" 2>&1 >/dev/null)
check "launch -T: 同じラベルの子が一覧にいれば止まる" 1 "$?"
has "launch -T: 閉じた子なら行を消すよう言う" "その行を消してから" "$err"
launch -l "103" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/nosuch" >/dev/null 2>&1
check "launch -T: 司令塔のフォルダが無ければ止まる" 1 "$?"
for bad in "a/b" ".a" ".."; do
  launch -l "$bad" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/tower" >/dev/null 2>&1
  check "launch -T: 印と控えのファイルの名前にできないラベルは断る [$bad]" 1 "$?"
done
mkdir -p "$fx/broken" "$fx/readonly"
echo '{"label":"101' >"$fx/broken/children.jsonl"
launch -l "104" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/broken" >/dev/null 2>&1
check "launch -T: 一覧が壊れていれば止まる" 1 "$?"
: >"$fx/readonly/children.jsonl"
chmod 444 "$fx/readonly/children.jsonl"
launch -l "105" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/readonly" >/dev/null 2>&1
check "launch -T: 一覧に書けなければ止まる" 1 "$?"
check "launch -T: 止まるときは、子を起こす前に止まる" "" "$(cat "$st/rexnew.log" 2>/dev/null)"

reset
mkdir -p "$fx/reuse/watch"
echo IDLE >"$fx/reuse/watch/101.told"
launch -l "101" -C "$fx/work dir" -m opus -i "$fx/brief.md" -T "$fx/reuse" >/dev/null
check "launch -T: 同じラベルの前の子の印を、新しい子に引き継がない" "" "$(cat "$fx/reuse/watch/101.told" 2>/dev/null)"

launch -l x -C "$fx/work dir" -i "$fx/brief.md" >/dev/null 2>&1
check "launch: モデルを渡さなければ止まる" 2 "$?"
launch -l x -C "$fx/nosuch" -m opus -i "$fx/brief.md" >/dev/null 2>&1
check "launch: 作業フォルダが無い" 1 "$?"
: >"$fx/empty.md"
launch -l x -C "$fx/work dir" -m opus -i "$fx/empty.md" >/dev/null 2>&1
check "launch: 指示文が空" 1 "$?"

finish
