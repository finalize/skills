#!/usr/bin/env python3
"""実装を1か所ずつ壊してテストを流し、壊しても落ちないものを出す。1件ごとに元へ戻す。

  mutate.py [-C 場所] [-t 秒] [-s 番目/全体] [-f 正規表現] 壊し方.json -- テストのコマンド...
  例: mutate.py -C ../app-copy mutations.json -- node_modules/.bin/vitest run src/price.test.ts

壊し方.json は次の形の配列。リポジトリの外（一時フォルダ）に置く。
from は、file（UTF-8）の中で1か所だけに当たる文字列。複数行でもよい。
tests は無くてもよい。書くと、その1件だけ、コマンドの後ろに足して流す。ファイル、テストの名前、--filter など、道具に渡せる引数なら何でもよい。
  [{"name": "上限を見ない", "file": "src/price.ts", "from": "n > max", "to": "false", "tests": ["src/price.test.ts"]}]

結果は4つ。落ちたと数えるのは、落ちたテストの名前が出力にあるときだけ。
  落ちた / 落ちなかった / 時間切れ / 確かめになっていない（コンパイルできない、テストの前で止まった、など）
終了コード: 0 全部落ちた、1 それ以外の結果がある、2 流せない、128+番号 合図で止められた
"""

import argparse
import base64
import contextlib
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import List, NamedTuple

FAILED_TEST = {
    "vitest": r"^\s*FAIL\s+(\S.* > .+)$",
    "Gradle": r"^([^>\s].* > .+) FAILED$",
    "Swift Testing": r"^✘ Test (?!run with )(.+) failed after ",
    "XCTest": r"^Test [Cc]ase '(.+)' failed",
    "go test": r"^\s*--- FAIL: (.+) \([\d.]+s\)$",
    "pytest": r"^FAILED (.+?::.+?)(?: - .*)?$",
    "unittest": r"^(?:FAIL|ERROR): (test\w* \((?!unittest\.loader\.).+\))",
    "node --test": r"^\s*✖ (?!.*\.[cm]?[jt]sx? \()(.+) \([\d.]+ms\)$",
    "TAP": r"^\s*not ok \d+ - (?!\S+\.[cm]?[jt]sx?$)(.+)$",
}
ANSI_COLOR = re.compile(r"\x1b\[[0-9;]*m")
ERROR_LINE = re.compile(r"error\b|^e: ", re.IGNORECASE)

KILLED, SURVIVED, TIMED_OUT, UNPROVEN = "落ちた", "落ちなかった", "時間切れ", "確かめになっていない"
SHOWN_NAMES = 10


class Outcome(NamedTuple):
    result: str
    failed_tests: List[str]
    output: List[str]


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(2)


class Runner:
    def __init__(self, root, command, failed_test):
        self.root = root
        self.command = command
        self.failed_test = failed_test
        self.process = None
        self.stopped_by = None
        for number in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(number, self.stop)

    def stop(self, number, _frame):
        self.stopped_by = number
        self.kill()

    def kill(self):
        if self.process and self.process.poll() is None:
            with contextlib.suppress(ProcessLookupError):
                os.killpg(self.process.pid, signal.SIGKILL)

    def run(self, tests, timeout=None):
        with tempfile.TemporaryFile() as out:
            self.process = subprocess.Popen(
                [*self.command, *tests],
                cwd=self.root,
                stdin=subprocess.DEVNULL,
                stdout=out,
                stderr=subprocess.STDOUT,
                start_new_session=True,
            )
            if self.stopped_by:
                self.kill()
            timed_out = False
            try:
                self.process.wait(timeout)
            except subprocess.TimeoutExpired:
                timed_out = True
                self.kill()
                self.process.wait()
            out.seek(0)
            text = ANSI_COLOR.sub("", out.read().decode("utf-8", "replace"))
        lines = [line.rstrip() for line in text.splitlines() if line.strip()]
        matches = (self.failed_test.search(line) for line in lines)
        failed = list(dict.fromkeys(next(filter(None, m.groups()), m[0]) for m in matches if m))
        if self.process.returncode == 0:
            return Outcome(UNPROVEN if failed else SURVIVED, failed, lines)
        if failed:
            return Outcome(KILLED, failed, lines)
        return Outcome(TIMED_OUT if timed_out else UNPROVEN, failed, lines)


def write(path, content):
    """入れ替えで書き、途中までの中身を残さない。mtime の秒は必ず変える（Python の .pyc などは、秒と長さが同じなら前の中身を使い回す）。"""
    draft = path.with_name(f".{path.name}.mutate")
    draft.write_bytes(content)
    shutil.copymode(path, draft)
    changed_at = max(time.time(), int(path.stat().st_mtime) + 1)
    os.utime(draft, (changed_at, changed_at))
    draft.replace(path)


class Journal:
    """壊す前の中身の控え。SIGKILL で戻せずに終わったとき、次の回が戻す。同じ場所で2つ同時に動かさない鍵も兼ねる。"""

    def __init__(self, root):
        name = hashlib.sha256(os.fsencode(root)).hexdigest()[:16]
        self.path = Path(tempfile.gettempdir()) / f"mutate-{name}.json"
        self.file = open(self.path, "a+", encoding="utf-8")
        try:
            fcntl.flock(self.file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            fail(f"別の mutate.py が、同じ場所で動いている: {root}\n並べて流すなら、写しを分けて -C で渡す")
        restored = self.restore()
        if restored:
            print(f"前の回が途中で止まり、壊れたままだったので、元に戻した: {restored}")

    def restore(self):
        """控えがあれば元に戻し、戻したファイルを返す。ほかの人の書き換えは消さない。"""
        self.file.seek(0)
        text = self.file.read()
        if not text:
            return None
        try:
            entry = json.loads(text)
        except ValueError:
            self.file.truncate(0)
            return None
        path = Path(entry["path"])
        original, broken = (base64.b64decode(entry[key]) for key in ("original", "broken"))
        now = path.read_bytes() if path.exists() else None
        if now not in (original, broken):
            fail(
                f"壊している間に、ほかから書き換えられたので、元に戻していない: {path}\n"
                f"壊した跡が残っていないかを見る。壊す前の中身は {self.path} の original（base64）。\n"
                "見終わったら、その控えを消して流し直す"
            )
        if now == broken:
            write(path, original)
        self.file.truncate(0)
        return path if now == broken else None

    @contextlib.contextmanager
    def broken(self, path, original, content):
        entry = {
            "path": str(path),
            "original": base64.b64encode(original).decode(),
            "broken": base64.b64encode(content).decode(),
        }
        self.file.write(json.dumps(entry))
        self.file.flush()
        try:
            write(path, content)
            yield
        finally:
            self.restore()


def load(spec, root):
    try:
        mutations = json.loads(Path(spec).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        fail(f"壊し方を読めない: {spec}: {error}")
    if not isinstance(mutations, list) or not mutations:
        fail(f"壊し方が1件も無い: {spec}")
    problems = []
    for index, mutation in enumerate(mutations, 1):
        problem = find_problem(mutation, root)
        if problem:
            name = mutation.get("name") if isinstance(mutation, dict) else None
            problems.append(f"  {index}. {name or '（名前なし）'}: {problem}")
    if problems:
        fail("当てられない壊し方がある（まだ何も流していない）\n" + "\n".join(problems))
    return mutations


def find_problem(mutation, root):
    keys = ("name", "file", "from", "to")
    if not isinstance(mutation, dict) or not all(isinstance(mutation.get(key), str) for key in keys):
        return "name・file・from・to を文字列で書く"
    tests = mutation.get("tests", [])
    if not isinstance(tests, list) or not all(isinstance(test, str) for test in tests):
        return "tests は文字列の配列で書く"
    if not mutation["from"] or mutation["from"] == mutation["to"]:
        return "from が空か、to と同じ"
    path = (root / mutation["file"]).resolve()
    if root not in path.parents:
        return f"file が {root} の外を指している: {path}"
    if not path.is_file():
        return f"file が無い: {path}"
    count = count_matches(path.read_bytes(), mutation["from"])
    if count != 1:
        return f"from が {count} か所に当たる。1か所だけに当たる長さにする"
    return None


def count_matches(content, text):
    return len(re.findall(b"(?=" + re.escape(text.encode()) + b")", content))


def find_failure_unbroken(runner, groups, label):
    started = time.monotonic()
    for tests in groups:
        outcome = runner.run(tests)
        if runner.stopped_by:
            return []
        if outcome.result != SURVIVED:
            return [f"{label}: 通らない {' '.join(tests)}".rstrip(), *explain(outcome)]
    kinds = f"{len(groups)} 通り、" if len(groups) > 1 else ""
    print(f"{label}: 通った（{kinds}{time.monotonic() - started:.0f} 秒）", flush=True)
    return []


def explain(outcome):
    names = outcome.failed_tests
    if names:
        more = [f"    ほか {len(names) - SHOWN_NAMES} 件"] if len(names) > SHOWN_NAMES else []
        return [f"    ← {name[:200]}" for name in names[:SHOWN_NAMES]] + more
    lines = [line for line in outcome.output if ERROR_LINE.search(line)] or outcome.output[-5:]
    return [f"    {line[:200]}" for line in lines[:5]]


def try_mutation(runner, journal, mutation, timeout):
    path = (runner.root / mutation["file"]).resolve()
    original = path.read_bytes()
    before, after = mutation["from"].encode(), mutation["to"].encode()
    if count_matches(original, mutation["from"]) != 1:
        return UNPROVEN, ["    流している間に、file の中身が変わった"]
    line = original[: original.index(before)].count(b"\n") + 1
    where = f"    {mutation['file']}:{line}"
    with journal.broken(path, original, original.replace(before, after)):
        outcome = runner.run(mutation.get("tests", []), timeout)
        was_undone = path.read_bytes() == original
    if was_undone:
        return UNPROVEN, [where, "    流している間に、テストのコマンドが元の中身に戻した"]
    if outcome.result == KILLED:
        return KILLED, explain(outcome)
    return outcome.result, [where] if outcome.result == SURVIVED else [where, *explain(outcome)]


def parse_shard(text):
    match = re.fullmatch(r"(\d+)/(\d+)", text)
    if not match or not 1 <= int(match[1]) <= int(match[2]):
        raise argparse.ArgumentTypeError("1/3 のように、番目/全体 で書く")
    return int(match[1]), int(match[2])


def parse_arguments():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("-C", dest="root", default=".", help="壊す場所（写しの根）。既定は今の場所")
    parser.add_argument("-t", dest="timeout", type=float, default=120, help="壊した1件ごとの上限の秒。既定は120。壊す前と戻した後には効かない")
    parser.add_argument("-s", dest="shard", type=parse_shard, default=(1, 1), help="1/3 なら、3つに分けた1つ目だけを流す")
    parser.add_argument("-f", dest="failed_test", help=f"落ちたテストの行。無ければ {'・'.join(FAILED_TEST)} の形")
    parser.add_argument("spec", help="壊し方.json")
    parser.add_argument("command", nargs=argparse.REMAINDER, help="-- の後ろに、テストのコマンド")
    arguments = parser.parse_args()
    if arguments.command[:1] == ["--"]:
        arguments.command = arguments.command[1:]
    if not arguments.command:
        parser.error("-- の後ろに、テストのコマンドを書く")
    return arguments


def main():
    arguments = parse_arguments()
    root = Path(arguments.root).resolve()
    try:
        failed_test = re.compile(arguments.failed_test or "|".join(FAILED_TEST.values()))
    except re.error as error:
        fail(f"-f の正規表現を読めない: {error}")
    journal = Journal(root)
    turn, total = arguments.shard
    mutations = load(arguments.spec, root)[turn - 1 :: total]
    if not mutations:
        fail(f"-s {turn}/{total} に当たる壊し方が無い")
    groups = [list(tests) for tests in dict.fromkeys(tuple(m.get("tests", [])) for m in mutations)]
    runner = Runner(root, arguments.command, failed_test)
    started = time.monotonic()

    trouble = find_failure_unbroken(runner, groups, "壊す前")
    if trouble:
        fail("\n".join(trouble))

    counts = dict.fromkeys((KILLED, SURVIVED, TIMED_OUT, UNPROVEN), 0)
    for mutation in mutations:
        if runner.stopped_by:
            break
        result, details = try_mutation(runner, journal, mutation, arguments.timeout)
        if runner.stopped_by:
            break
        counts[result] += 1
        print("\n".join([f"{result}  {mutation['name']}", *details]), flush=True)

    trouble = [] if runner.stopped_by else find_failure_unbroken(runner, groups, "元に戻した後")
    if runner.stopped_by:
        print("止められたので、元に戻して終わる", file=sys.stderr)
        sys.exit(128 + runner.stopped_by)
    if trouble:
        fail("\n".join([*trouble, "上の結果は当てにならない（テストが、前の回の残したものに左右されている）"]))
    summary = "、".join(f"{result} {count}" for result, count in counts.items())
    print(f"壊した {len(mutations)}: {summary}（{time.monotonic() - started:.0f} 秒）")
    sys.exit(0 if counts[KILLED] == len(mutations) else 1)


if __name__ == "__main__":
    try:
        main()
    except OSError as error:
        fail(f"流せない: {error}")
