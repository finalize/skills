# effective-tests の実例

`SKILL.md` の手順を支える、コードの形・差し替えの対応表・罠。迷った所の節だけを読む。

## 固定するものの形

### 設計の判断

選んだほうと理由は、名前に書く。

```swift
check("今日まだやっていなくても、昨日やっていれば続いている（0 と出すと、途切れたと見える）", streak(days: [yesterday], asOf: today), 1)
check("昨日もやっていなければ途切れる", streak(days: [twoDaysAgo], asOf: today), 0)
```

### 外部仕様は出典の参照値

```ts
test("RFC 4648 の 10 節のテストベクタと一致する", () => {
  expect(base64("foobar")).toBe("Zm9vYmFy");
  expect(base64("fooba")).toBe("Zm9vYmE=");
});
```

### 実際に壊れた入力

いつ・どこで壊れたかは、コミットか PR に書く。

```ts
test("月末の 23:59 の予定は、翌月でなく当月に入る", () => {
  expect(monthOf(at(2026, 3, 31, 23, 59))).toBe("2026-03");
});
```

### 優先順位は表

```go
tests := []struct{ name string; cancelled, shipped bool; want Status }{
	{"取り消しは何より先", true, true, StatusCancelled},
	{"出荷済みは支払い待ちより先", false, true, StatusShipped},
	{"何も無ければ支払い待ち", false, false, StatusAwaitingPayment},
}
```

### 取れないときの契約

```go
srv := httptest.NewServer(handler)
closedURL := srv.URL
srv.Close()
sum := run(closedURL)
if len(sum.Latencies) != 0 {
	t.Errorf("失敗した分の遅延は積まない: %d", len(sum.Latencies))
}
```

### 保存形式はファイルの中身を読む

```swift
let text = try String(contentsOf: file, encoding: .utf8)
check("日時が、cat で読める ISO 8601 で書かれている（秒数の小数ではない）", text.contains("2026-04-01T"), true)
```

### 実装を写せない形（性質）

QuickCheck、Hypothesis、Wlaschin の7分類、metamorphic testing。

| 性質 | 書き方 |
|---|---|
| 道が違っても着く先は同じ | `f(a, b) == f(b, a)`、`sort(shuffle(xs)) == sort(xs)` |
| 行って戻る | `decode(encode(x)) == x` を代表値で回す |
| 変わらないもの | 変換の前後で要素数・合計・並びが保たれる |
| 2度やっても1度と同じ | `f(f(x)) == f(x)`。同じ種なら同じ結果 |
| 求めるのは難しいが確かめるのは易しい | 並べ替えの結果が非減少で、元と同じ要素を持つ |
| 別の実装と照らす | 遅いが素直な実装、または前の版と同じ答えを返す |
| 並び順が実装の都合なら集合で比べる | `sorted(result) == sorted(expected)` |
| 出力の全部が条件を満たす | 出力を回して1つずつ確かめる。「提案した色は、関わる全ての組で 4.5:1 以上」 |
| 並行の両側 | 最大同時数が上限を**超えない** かつ **2 以上**（本当に並行している） |
| 返ってくること | 別 goroutine で走らせ、`time.After` で打ち切る。返らないのは close 忘れか待つ相手の間違い |
| 混ざらないこと | 並行に書いたログの各行が `msg=` をちょうど1つ含む。`-race` 付きで |

```go
var inflight, peak atomic.Int64
srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
	cur := inflight.Add(1)
	for { old := peak.Load(); if cur <= old || peak.CompareAndSwap(old, cur) { break } }
	time.Sleep(10 * time.Millisecond)
	inflight.Add(-1)
}))
run(srv.URL, Concurrency: 5)
switch got := peak.Load(); {
case got > 5: t.Errorf("同時に走った最大 = %d, 上限を超えている", got)
case got < 2: t.Errorf("同時に走った最大 = %d, 並行に撃てていない", got)
}
```

### 描画・出力も性質で

- 端末の表は「見出しは全角2文字＋2スペース」のように**幅の規則**で見る。`[]rune` で切る（表示幅はバイト数でもルーン数でもない）
- 色を付ける出力は、色あり／なしの両方で桁が揃うことを見る（詰めてから色を付けているか）
- 画像は `nil` でないことを見ても検査にならない。**描いてから塗られた割合を数える。** 「縁より塗りのほうが多い」のような関係で書く

### 書かないテストの実例

- `fetch` を差し替えて `mock.calls[0]` の body を `toEqual` するのは実装の写し。残すなら
  「このヘッダが無いと 400 が返る」のように**無いと何が起きるか**をテストの名前に書く。書けないなら消す
- 週の始まりは地域で変わる。「どの曜日から」ではなく
  `zip(grid, grid.dropFirst()).allSatisfy { $0.day + 1 == $1.day }` で「揃っているか」を見る
- 「速くて信頼できる」は本物の時計では両立しない（Go blog, synctest）

## 外に出ないための差し替え

| 出たくなるもの | 差し替え |
|---|---|
| HTTP の相手 | ローカルの偽サーバ。必要な endpoint だけ返す構造体を1つ（Go: `httptest.NewServer`） |
| HTTP ハンドラ | listen しない（Go: `httptest.NewRecorder` + `httptest.NewRequest`） |
| 環境変数 | `getenv` を引数で受け、テストは `map` を引く関数を渡す（下の罠） |
| 時計 | `now func() time.Time` を持つ／今日を引数で受ける |
| ファイル | 一時ディレクトリを注入し、別のインスタンスで開き直して書けたことを見る |
| 設定の保存先 | 名前つきの別の入れ物（`UserDefaults(suiteName: "test-\(UUID())")` + `defer removeSuite`） |
| キーボード・入力イベント | 判定を `process(event)` に切り出し、合成したイベントの列を流す |
| 画面・ハードウェア | 幾何を数字だけの関数にして、手元に無い実機の寸法を渡す |
| 乱数 | 生成器を引数で受け、テストは種つき（下） |
| 通信の層 | `(Request) async throws -> (Data, Response)` を注入 |
| 署名の検証 | **モックにしない。** 鍵を作って本物の署名の札を作り、宛先違いを弾くか見る |
| DB | 手書きの偽物（インメモリの表）。モックより fake（Google: 本物に近く振る舞う） |

差し替えるのは**管理外の依存**（他所のサービス、時計、乱数）だけ。自分で管理している DB やファイルは本物か fake を使う（Khorikov）。

入力イベントの形。イベント列と、起きてよいことの対応を表で流す。

```swift
static func check(_ name: String, _ events: [Event], expect: [Side]) {
    let watcher = Watcher()
    var fired: [Side] = []
    watcher.onTap = { fired.append($0) }
    for event in events { watcher.process(event) }
    ...
}
check("左⌘ 単独押し", [flags(CMD | LCMD), flags(0)], expect: [.left])
check("⌘C", [flags(CMD | LCMD), keyDown(CMD | LCMD), flags(0)], expect: [])
check("⌘C の直後の 左⌘ 単独（⌘C の状態を持ち越さない）", [flags(CMD | LCMD), keyDown(CMD | LCMD), flags(0), flags(CMD | LCMD), flags(0)], expect: [.left])
```

種を渡せない乱数（Swift の `SystemRandomNumberGenerator` など）は同じ問題を2度作れない。テスト側に置く。

```swift
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
```

「同じ種なら同じ結果」を1ケース入れておく。ここが崩れると他のテストが毎回別の入力になる。

## 罠（実際に踏んだもの）

- **比較の補助関数は実際と期待を同じ型に縛る。** `check(_ name: String, _ actual: T, _ expected: T)`。
  別々の型にすると `Int?` と `Int` を渡せて、中身が同じでも `Optional(1)` と `1` で食い違って落ちる。
  Optional を比べるときは期待側を `.some(1)` と書く。
- **常に 0 を返す乱数を `shuffled(using:)` に渡すと返ってこない**（棄却法が終わらない）。
  並びを固定したいなら乱数を殺すのではなく、順序を渡す口（`ordered:`）を足す。
- **`os.Setenv` を使うテストは並列で壊れる。** 環境変数はプロセス全体で共有される。
  `Load(getenv func(string) string)` の形にして注入する。
- **画像は描くまで中身が無い。** SF Symbols の名前を打ち間違えても `nil` になるだけで何も言われず、
  「抜く」処理を間違えて全部消えていても画像は作れる。描いて数える。
- **UI の枠組みの拡張は、本体だけを別にコンパイルして初めて落ちる。** SwiftUI が足している
  `remove(atOffsets:)` を Foundation の型で使っても、同じモジュールに SwiftUI を import するファイルが
  あればアプリのビルドは通る。画面を持たないファイルだけを `swiftc` に渡すテストが検出器。
- **偽の DB を配列で持つなら、消すときはその場で削る。** 配列を作り直すと `Object.assign` で写した参照が古いまま。
- **`-race` は必ず付ける。** 集計を1つの goroutine に閉じ込め損ねると、テストは通っても `-race` が競合として見つける。
- **残す判定のテストは「残った」でなく「残すと判定した」を見る。** `git worktree remove` は未コミットの変更や
  lock があると自分で断るので、判定を消してもディレクトリは残り、テストは通る。壊して確かめて初めて分かった。
  一覧の「残す:」の側に出ることを見る形に直した。
- **`String(format: "%.1f")` は、ちょうど半分を偶数の側へ丸める。** 1.25 が「1.2」になり、`rounded()`（半分は切り上げ）で
  丸めた整数の側と揃わない。四捨五入と決めたなら `(x * 10).rounded() / 10` で丸めてから書く。
  仕様だけを見て書いたテストが拾った。実装を読んで書いていれば「1.2」を期待値に写していた。
- **座標を割合で写すなら、行き先の始点からの距離を丸める。** 座標そのものを丸めると、始点が負の画面では .5 ちょうどが
  逆向きに丸まり、格子の境目と 1pt ずれる。仕様だけを見たエージェントが「どちらで丸めるのか」を要確認で返し、
  詰めたら誤りだった。

## 壊して確かめる（`scripts/mutate.py`）

壊し方は、守っているはずの決めごと1つにつき1件。`name` には、壊れた後の振る舞いを書く。

```json
[
  {"name": "上限と同じ数でも通す", "file": "src/price.ts", "from": "n >= max", "to": "n > max"},
  {"name": "空の署名を許す", "file": "src/headers.ts", "from": ".min(1)", "to": "", "tests": ["src/headers.test.ts"]}
]
```

```
壊す前: 通った（1 秒）
壊す前: 通った（1 秒）src/headers.test.ts
落ちた  上限と同じ数でも通す
    ← src/price.test.ts > 上限と同じ数は断る
落ちなかった  空の署名を許す
    src/headers.ts:12
元に戻した後: 通った（1 秒）
元に戻した後: 通った（1 秒）src/headers.test.ts
壊した 2: 落ちた 1、落ちなかった 1、時間切れ 0、確かめになっていない 0（6 秒）
```

- **件数が多いか、1回が長いときは、写しを分けて同時に流す。** 写しごとに `-s 1/3`・`-s 2/3`・`-s 3/3` を付ける。
  同時に流す数は2〜3まで。コンパイルの要るものは、道具の並列数も絞る（`--max-workers=3`、`--jobs 4`）
- **macOS（APFS）では、写しを `cp -cR` で作る。** 中身を共有するので、`node_modules` 込みの 278MB が 2.4 秒、増えた容量は 3MB だった（2026-12-23）
- テストが DB やポートを使うなら、写しごとに分ける。分けられなければ、同時に流さない

「落ちなかった」を調べたら、テストの穴ではなかったもの（2026-12）:

| 壊し方 | 落ちなかった理由 | どうしたか |
|---|---|---|
| DB のユーザーに、読めてはいけない列を読む権限を足した | テスト用の DB は、壊す前に作り終えていた | DB を作り直すところから流すと落ちた |
| 条件だけを外した | その先で投げる例外が、代わりに守っていた | 判定を丸ごと外すと落ちた |
| 24時間を過ぎたかの判定を外した | 送る直前にも同じ判定があった | 害なし。そのままにした |
| 待たずに送り直す条件を1つ外した | その条件の枝では、壊しても動きが変わらなかった | 害なし。そのままにした |

「落ちた」が当てにならなかったもの:

- 引数の検査を外したら、「API 仕様のファイルは、定義から作り直したものと同じ」で落ちた。検査を外すと仕様も変わるため。
  検査そのもののテストがあるかは、名前を見ないと分からない
- 空の一覧に替えたら、型を決められずにコンパイルできなかった（Kotlin の `listOf()`）。型の通る形に直して流し直す
- **手で壊すなら、Python の `.pyc` に気をつける。** 秒と長さしか見ないので、`<` を `>` に替えてすぐ流すと、
  前の中身で走って「落ちなかった」と出る（Python 3.9.6 で3回とも。2026-12-23）。`mutate.py` は、書くたびに時刻を1秒以上進める

## 走らせ方の補足

- 割合の目安は unit 8割・結合 1.5割・端から端 0.5割（Google）。上に行くほど少なく
- iOS でも Foundation だけの `Day` / `Store` は macOS 上で `swiftc` でコンパイルして走る
- ブラウザが要るテスト（実測、描画）は Node のテストと別の project に分け、要るときだけ回す
- 変異スコアの道具: PIT、Stryker、Go の `gremlins` 等
