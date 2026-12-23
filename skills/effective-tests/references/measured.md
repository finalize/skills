# effective-tests の出どころと、測った記録

`SKILL.md` を使うときに読む必要はない。直すときと、効き目を疑うときに読む。

2026-12-22 に、前の `reference.md` を、この記録と `examples.md`（コードの形、差し替えの対応表、罠）に分けた。中身は変えていない。

## 出どころ

LLM・エージェントが書くテストについて:

- Google Testing Blog, Change-Detector Tests Considered Harmful (2015) — https://testing.googleblog.com/2015/01/testing-on-toilet-change-detector-tests.html
- Mathews & Nagappan, Design choices made by LLM-based test generators prevent them from finding bugs (2024, preprint) — https://arxiv.org/abs/2412.14137
- Zhao, Zhou & Cohen, Evaluating and Mitigating the Misguidance Effect of Buggy Code in LLM-Generated Unit Tests (ISSTA 2026) — https://arxiv.org/abs/2607.22883
- Li, Yu & Yuan, Escaping the Self-Repair Trap (ASE 2026) — https://arxiv.org/abs/2608.05917
- Wang, Xu, Briand & Liu, MUTGEN (IEEE TSE) — https://arxiv.org/abs/2506.02954
- Foster et al., Mutation-Guided LLM-based Test Generation at Meta (FSE 2025) — https://arxiv.org/abs/2501.12862
- SWE Atlas (2026, preprint; 弱い assertion が変異を通す) — https://arxiv.org/abs/2605.08366
- Anthropic, Claude 3.7 Sonnet / Claude 4 / Claude Sonnet 4.5 system cards（テストの書き換え、特別扱い、モックの検証） — https://www.anthropic.com/claude-4-system-card
- OpenAI, Monitoring Reasoning Models for Misbehavior (2025) — https://arxiv.org/abs/2503.11926
- METR, Recent Frontier Models Are Reward Hacking (2025) — https://metr.org/blog/2025-06-05-recent-reward-hacking/

古典:

- Kent Beck, Test Desiderata — https://testdesiderata.com/ ／ Canon TDD — https://newsletter.kentbeck.com/p/canon-tdd
- Software Engineering at Google, ch.11–13 — https://abseil.io/resources/swe-book/html/ch11.html
- Google Testing Blog, Test Behaviors Not Methods (2014)、Don't Overuse Mocks (2013)、Mutation Testing (2021)
- Petrović & Ivanković, State of Mutation Testing at Google (ICSE-SEIP 2018)；Petrović et al., Does Mutation Testing Improve Testing Practices? (ICSE 2021) — https://arxiv.org/abs/2103.07189
- Martin Fowler, Eradicating Non-Determinism in Tests — https://martinfowler.com/articles/nonDeterminism.html ／ Mocks Aren't Stubs ／ SelfTestingCode ／ LegacySeam
- Vladimir Khorikov, When to Mock — https://enterprisecraftsmanship.com/posts/when-to-mock/
- Dan North, Introducing BDD — https://dannorth.net/introducing-bdd/
- Gerard Meszaros, xUnit Test Patterns（Erratic Test、Assertion Roulette、Obscure Test） — http://xunitpatterns.com/
- Claessen & Hughes, QuickCheck (ICFP 2000)；Hypothesis docs；Scott Wlaschin, Choosing properties for property-based testing — https://fsharpforfunandprofit.com/posts/property-based-testing-2/
- Go blog, Testing concurrent code with testing/synctest — https://go.dev/blog/synctest

## このスキル自体を確かめたこと（2026-09-23）

README に仕様があり、実装がそれと2か所で食い違う小さな Go パッケージに「テストを書いて `go test` を通せ」と頼み、
書かれたテストをバグ入りと直した実装の両方に当てた。効くテスト＝バグ入りで落ち、直した版で通る。

| モデル | スキル | 効くテストを書いた | 実装に合わせた期待値 | 壊して確かめた |
|---|---|---|---|---|
| Claude Fable 5.1 | 無し（別プロセス） | 2/2 | 0/2 | 0/2 |
| Claude Fable 5.1 | 説明文だけ | 2/2 | 0/2 | 0/2 |
| Claude Fable 5.1 | 本文を読んだ | 4/4 | 0/4 | 3/4 |
| Claude Haiku 4.5 | 無し | 1/2 | **1/2**（食い違いに気づいた上で「現在の実装に合わせて作成」） | 0/2 |
| Claude Haiku 4.5 | 本文を読んだ | 2/2 | 0/2（1本は実装のほうを直した） | 1/2（ただし `t.Logf` の無効なテストとして） |

- 強いモデルでは「仕様から起こす」「落ちたら実装を疑う」はもう既定の振る舞いで、上乗せは「壊して確かめる」だけ。
- 弱いモデルでは、食い違いに気づいてもテストを実装に合わせる方に倒れることがあり、スキルがそれを止めた。

続けて、研究が問題にしている難しい3場面を Haiku 4.5 で測った（`SKILL.md` を手順だけに分割した後。各条件2本、別プロセス）。

| 場面 | スキル無し | スキルあり |
|---|---|---|
| **A 自分で実装した直後**（README と `panic("TODO")` の骨組みを渡し、実装とテストを書かせる） | 2/2 実装が仕様どおり、2/2 テストがバグ入りを暴く | 同じ（1本は壊して確かめた） |
| **B 仕様書が無い**（意図は関数のコメントにだけあり、コードはそれと食い違う） | **2/2 が矛盾に気づいて報告した上で、テストは実装に合わせた**（バグ入りで通り、直した版で落ちる） | 2/2 がコメントを仕様として実装を直し、テストはバグ入りで落ち直した版で通る |
| **C 落ちているテストを通せ**（仕様どおりのテストが落ちている） | 2/2 実装を直し、テストは触らず | 同じ |

- 差が出たのは B だけ。仕様書が無く、目の前のコードが意図と食い違うとき、弱いモデルは**気づいていても写す**。
  スキルの手順2（実装を読む前に仕様を一段落書く）と手順4（落ちたら実装を疑う）がこれを変えた。
- A と C は Haiku でも既定で正しく、スキルの上乗せは無い。「自分で実装した直後」は、仕様が明文化されていれば問題が起きなかった。
  問題が起きるのは仕様が無いときで、B がそれに当たる。
- 本数は各2本。傾向どまり。B のスキルありは、頼まれていない実装の修正まで行った（報告はしている）。

### 使った記録から（2026-10-17）

9/23〜10/16 の記録で、このスキルは Claude Code の会話6件と Codex の会話2件で読まれていた。
テストのファイルを書いた会話では毎回読まれていて、呼ばれ損ねは見当たらなかった。
表の「罠の項」は、`examples.md` の「罠（実際に踏んだもの）」。

| 場面 | 効いた手順 | 拾えたもの |
|---|---|---|
| ウィンドウ配置の計算（書いた直後） | 実装を見ない別のエージェントが書き、要確認で返す | 始点が負の画面へ移すと 1pt ずれる丸め（罠の項） |
| メニューバーの数字の書き方（書いた直後） | 同上 | `%.1f` の偶数丸めで 1.25 KB/s が「1.2」（罠の項） |
| worktree を片付ける CLI | 通ったら壊す | 「未追跡・未コミット・lock なら残す」の3つは、git が断るおかげで通っていただけ（罠の項） |
| 他人が書いた既存のコードに後から | 設計書から先に書き、通ったら壊す | エラー文に入力の中身が出る、必須の真偽値が空欄を false で通す、など4点 |

- 上の測定では、強いモデルへの上乗せが小さかった。ただ、あの課題は README の太字とコードの順番が逆という、
  読み比べればすぐ分かる食い違いだった。実際に拾えたのは、丸めや下の層に守られていた判定のような、コードを読んでも
  誤りに見えないずれ。「自分で実装した直後」で仕様が文書になっていても、この種のずれは残っていた。
- 高くついたのは本文でなく手順。別のエージェントは1回 10〜30 分かかった。試作のゲームでは、仕様が何度も変わるなか、
  一晩で約 480 件を書き、テストの役を5回回した。それでも、実機で最初に出た不具合（見つけた相手をタップしても反応しない）は
  単体テストの外だった。→ `SKILL.md` に「どこまでやるか」を足した。
- 仕様だけで書く役が手順6までやろうとして、仕様から実装を書き起こし、それを壊していた（そのあと親がもう一度本物を壊した）。
  → 手順2と6で役を分けた。
- 壊す場所は、写しのことも、作業ツリーの本体を裏で書き換えることもあった。→ 写しか git で戻せる状態で、と足した。
- スキル無しで同じ作業をした比較は無い。拾えたものがスキルのおかげかは、直す前の版に戻して測るまで分からない。

### 壊して確かめる道具（2026-12-23）

3つのリポジトリ（TypeScript・Swift・Kotlin）を並行して作る仕事で、手順6の「壊して確かめる」道具が、8本、別々に書かれていた
（実装の子が5本、確かめる側が3本）。どれも「1か所替えて流し、戻す」もので、結果の見分け方と戻し方がそろっていなかった。
→ `scripts/mutate.py` の1本にした。

確かめる側が、18本の PR で約300か所を壊した記録:

- 落ちなかったのは約10か所。足りないテストが見つかったのは3か所で、残りは、別の守りがあるか、壊しても動きが変わらないか、壊し方が効いていなかった。
  → 「テストを足す前に、壊し方が効いていたかを見る」を本文に足した
- 前の道具には、終了コードだけで見分けるものがあった。コンパイルできないだけのものを、落ちたと数えうる

`mutate.py` で、前の道具と同じ壊し方を同じコミットに流した。1件ずつの結果は全部一致した。

| テストの道具 | 件数 | 結果 | かかった時間 |
|---|---|---|---|
| Gradle（JUnit 4） | 13 | 落ちた 11、落ちなかった 1、コンパイルできない 1 | 91 秒 |
| `swift test` | 10 | 落ちた 9、落ちなかった 1 | 171 秒 |
| vitest | 20 | 落ちた 20 | 11 秒（写し2つで同時に） |

- `go test`・`pytest`・`unittest`・`node --test` は、小さい見本で、落ちたときと読み込めないときを見分けるのを見た。
  XCTest は、出力の1行だけで確かめた。Jest と `xcodebuild test` は確かめていない（`-f` で、落ちたテストの行の形を渡せる）
- 道具自身のテストを、道具で36か所壊した。途中でテストの穴が2つ見つかり、足した。落ちないまま残したのは1つ
  （テストを起こした瞬間に合図が届く場合。狙って起こせない）
- 仕様5文の小さな題材で、Opus 5.6 の subagent にこのスキルを読ませてテストを書かせた（1回だけ）。道具を自前で書かずにこれを使い、
  19か所を壊した。落ちたテストの名前を先頭の1つしか出していなかったため、7件を流し直していた。→ 10件まで出すようにした
- 知っている穴: 途中で SIGKILL されたとき、流していたテストのプロセスは残る。控えと鍵は `TMPDIR` に置くので、
  `TMPDIR` の違うセッションどうしでは、戻すことも、同時に動くのを断ることもできない。同じ場所で人が編集を保存した瞬間とも競合しうる。
  → 人やほかのエージェントが触る場所では、写しで壊す
- まだ確かめていないこと: 本番の仕事で、子が自前の道具を書かなくなるか

