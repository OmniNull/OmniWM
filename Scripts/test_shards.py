"""Run the Swift test suite on concurrent serial XCTest processes that take suites, or parts of the largest, from a shared queue."""

import argparse
import collections
import concurrent.futures
from contextlib import closing
import fcntl
import json
import math
import os
import re
import select
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import ci_test_plan

ROOT = Path(__file__).resolve().parents[1]
PINNED_SWIFT = Path(os.environ.get("SWIFTLY_HOME_DIR", Path.home() / ".swiftly")) / "bin/swift"
SHARDS = 8
TEST_MODULE = "(?:" + "|".join(map(re.escape, ci_test_plan.TEST_TARGETS)) + ")"
TEST_SUITE = rf"{TEST_MODULE}\.\w+"
TEST_ID = re.compile(rf"{TEST_SUITE}/\w+")
CASE = re.compile(rf"Test Case '-\[({TEST_SUITE}) (\w+)\]' (passed|failed|skipped)")
BATCHES_PER_SHARD = 2
MIN_BATCH_SECONDS = 5.0
MIN_TESTS_PER_PART = 16

Run = collections.namedtuple("Run", "specifiers exit_code seconds log")


def positive(value):
    count = int(value)
    if count < 1:
        raise argparse.ArgumentTypeError("needs at least one shard")
    return count


def discover(swift, scratch):
    listed = subprocess.run(
        [swift, "test", "list", "--skip-build", "--arch", "arm64", "--scratch-path", str(scratch), "--experimental-skip-acquiring-lock"],
        cwd=ROOT, check=True, capture_output=True, text=True,
    ).stdout
    return xctest_ids(listed)


def xctest_ids(listed):
    tests = [line for line in listed.splitlines() if line.strip()]
    others = [line for line in tests if not TEST_ID.fullmatch(line)]
    if others:
        raise SystemExit(f"swift test list printed {len(others)} ids that xctest cannot run here: " + ", ".join(others[:20]))
    return tests


def units(discovered, shards, seconds):
    tests = collections.defaultdict(list)
    for test in sorted(discovered):
        tests[test.partition("/")[0]].append(test)
    shells = [name for name in sorted(tests) if name in ci_test_plan.SHELL_SUITES]
    found = [(shells, sum(map(seconds, shells)))] if shells else []
    limit = sum(map(seconds, tests)) / (shards * BATCHES_PER_SHARD) or math.inf
    for name in sorted(set(tests) - set(shells)):
        parts = max(1, min(len(tests[name]) // MIN_TESTS_PER_PART, math.ceil(seconds(name) / limit)))
        if parts == 1:
            found.append(([name], seconds(name)))
            continue
        size, extra = divmod(len(tests[name]), parts)
        start = 0
        for index in range(parts):
            part = tests[name][start:start + size + (index < extra)]
            start += len(part)
            found.append((part, seconds(name) * len(part) / len(tests[name])))
    return found


class SuiteQueue:
    def __init__(self, test_units, shards):
        self.pending = collections.deque(sorted(test_units, key=lambda unit: (-unit[1], unit[0])))
        self.remaining = sum(cost for _, cost in self.pending)
        self.shards = shards
        self.lock = threading.RLock()
        self.children = set()
        self.cancelled = False

    def take(self):
        with self.lock:
            if not self.pending:
                return None
            target = max(self.remaining / (self.shards * BATCHES_PER_SHARD), MIN_BATCH_SECONDS)
            batch, load = self.pending.popleft()
            batch = list(batch)
            while self.pending and load + self.pending[0][1] <= target:
                specifiers, cost = self.pending.popleft()
                batch += specifiers
                load += cost
            self.remaining -= load
            return batch

    def cancel(self):
        with self.lock:
            self.cancelled = True
            self.pending.clear()
            for pid in self.children:
                stop_group(pid)

    def run_child(self, command, environment, log):
        with self.lock:
            if self.cancelled:
                return None
            child = subprocess.Popen(
                command, cwd=ROOT, env=environment, stdout=log, stderr=subprocess.STDOUT, start_new_session=True,
            )
            self.children.add(child.pid)
        try:
            wait_for_child_exit(child.pid)
        finally:
            with self.lock:
                try:
                    stop_group(child.pid)
                    exit_code = child.wait()
                finally:
                    self.children.remove(child.pid)
        return exit_code


def wait_for_child_exit(pid):
    if hasattr(os, "waitid"):
        os.waitid(os.P_PID, pid, os.WEXITED | os.WNOWAIT)
        return
    exit_event = select.kevent(pid, filter=select.KQ_FILTER_PROC, fflags=select.KQ_NOTE_EXIT)
    with closing(select.kqueue()) as events:
        try:
            events.control([exit_event], 0)
        except ProcessLookupError:
            return
        events.control(None, 1)


def stop_group(pid):
    try:
        os.killpg(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except PermissionError:
        if sys.platform == "darwin":
            try:
                os.getpgid(pid)
            except ProcessLookupError:
                return
        raise


def recorded_seconds(path):
    try:
        return json.loads(path.read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return {}


def record_seconds(path, recorded, logs):
    measured = collections.Counter()
    for log in logs:
        measured.update(ci_test_plan.measured_seconds(log))
    measured = {suite: round(seconds, 1) for suite, seconds in measured.items()}
    staged = path.with_suffix(f".{os.getpid()}.tmp")
    staged.write_text(json.dumps(dict(sorted({**recorded, **measured}.items())), indent=2) + "\n")
    staged.replace(path)


def outcomes(log):
    return [(f"{suite}/{test}", status) for suite, test, status in CASE.findall(log)]


def problems(discovered, run_outcomes, labels):
    ran = [outcome for run in run_outcomes for outcome in run]
    counts = collections.Counter(test for test, _ in ran)
    return {
        "discovery": [] if discovered else ["no tests discovered"],
        "empty processes": [label for label, run in zip(labels, run_outcomes) if not run],
        "failed": sorted(test for test, status in ran if status == "failed"),
        "missing": sorted(set(discovered) - set(counts)),
        "repeated": sorted(test for test, count in counts.items() if count > 1),
        "unknown": sorted(set(counts) - set(discovered)),
    }


def swiftpm_lock(scratch):
    return Path(tempfile.gettempdir()) / f"{str(scratch).replace('/', '_')}.lock"


def hold_build(swift, scratch):
    path = swiftpm_lock(scratch)
    if not path.exists():
        subprocess.run([swift, "package", "describe", "--scratch-path", str(scratch)], cwd=ROOT, check=True, capture_output=True)
    try:
        handle = os.fdopen(os.open(path, os.O_RDWR), "r+")
    except FileNotFoundError:
        raise SystemExit(f"SwiftPM did not create its lock for {scratch} at {path}") from None
    fcntl.flock(handle, fcntl.LOCK_EX)
    return handle


def output(command):
    return subprocess.run(command, cwd=ROOT, check=True, capture_output=True, text=True).stdout.strip()


def test_bundles(bin_path):
    bundles = {path.stem: path for path in bin_path.glob("*.xctest")}
    if set(bundles) != set(ci_test_plan.TEST_TARGETS):
        raise SystemExit(f"expected test bundles for {', '.join(ci_test_plan.TEST_TARGETS)} in {bin_path}, "
                         f"found {[bundles[target].name for target in sorted(bundles)]}")
    return bundles


def xctest_environment(base, bin_path, testing_library, platform):
    def paths(key, *entries):
        defaults = os.pathsep.join(map(str, entries))
        return f"{base[key]}{os.pathsep}{defaults}" if key in base else defaults

    developer = platform / "Developer"
    return {
        **base,
        "DYLD_FRAMEWORK_PATH": paths("DYLD_FRAMEWORK_PATH", developer / "Library/Frameworks", developer / "Library/PrivateFrameworks"),
        "DYLD_LIBRARY_PATH": paths("DYLD_LIBRARY_PATH", bin_path, testing_library, developer / "usr/lib"),
        "NO_COLOR": "1",
        "SWIFT_TESTING_ENABLED": "0",
        "SWIFT_TESTING_XCTEST_INTEROP_MODE": base.get("SWIFT_TESTING_XCTEST_INTEROP_MODE", "complete"),
    }


def xctest_launch(swift, scratch):
    bin_path = Path(output([swift, "build", "--show-bin-path", "--arch", "arm64", "--scratch-path", str(scratch),
                            "--experimental-skip-acquiring-lock"]))
    resources = Path(json.loads(output([swift, "-print-target-info"]))["paths"]["runtimeResourcePath"])
    platform = Path(output(["xcrun", "--sdk", "macosx", "--show-sdk-platform-path"]))
    environment = xctest_environment(dict(os.environ), bin_path, resources / "macosx/testing", platform)
    return [output(["xcrun", "--find", "xctest"])], test_bundles(bin_path), environment


def xctest_command(xctest, specifiers, bundle):
    return [*xctest, "-XCTest", ",".join(specifiers), str(bundle)]


def run_shard(index, queue, xctest, bundles, environment, work):
    runs = []
    while (batch := queue.take()) is not None:
        by_target = collections.defaultdict(list)
        for specifier in batch:
            by_target[specifier.partition(".")[0]].append(specifier)
        for target, specifiers in by_target.items():
            log_path = work / f"{index}-{len(runs) + 1}.log"
            started = time.monotonic()
            with log_path.open("w") as log:
                exit_code = queue.run_child(xctest_command(xctest, specifiers, bundles[target]), environment, log)
            if exit_code is None:
                return runs
            runs.append(Run(specifiers, exit_code, time.monotonic() - started, log_path))
    return runs


def run_shards(count, queue, xctest, bundles, environment, work):
    interruption = None

    def interrupt(signum, _):
        nonlocal interruption
        if interruption is None:
            interruption = signum
            queue.cancel()

    handlers = {}
    try:
        for signum in (signal.SIGINT, signal.SIGTERM):
            handlers[signum] = signal.signal(signum, interrupt)
        with tempfile.TemporaryDirectory(prefix="omniwm-test-shell-") as fixture_root, concurrent.futures.ThreadPoolExecutor(count) as pool:
            child_environment = dict(environment, OMNIWM_TEST_SHELL_FIXTURE_ROOT=fixture_root)
            try:
                futures = {
                    pool.submit(run_shard, index + 1, queue, xctest, bundles, child_environment, work): index
                    for index in range(count)
                }
                results = [None] * count
                for future in concurrent.futures.as_completed(futures):
                    results[futures[future]] = future.result()
            finally:
                queue.cancel()
    finally:
        for signum, handler in handlers.items():
            signal.signal(signum, handler)
    return results, interruption


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shards", type=positive, default=SHARDS, help="XCTest processes to run at once")
    parser.add_argument("--swift", default=str(PINNED_SWIFT))
    parser.add_argument("--scratch-path", type=Path, default=ROOT / ".build" / "desktop")
    parser.add_argument("--prebuilt", action="store_true", help="test the existing build instead of building the tests first")
    args = parser.parse_args()

    if os.environ.get("OMNIWM_ISOLATED_DESKTOP") != "1":
        raise SystemExit("Run shards with OMNIWM_ISOLATED_DESKTOP=1 inside a disposable macOS VM or CI runner.")
    if os.environ.get("OMNIWM_LIVE_CHECKS") == "1":
        raise SystemExit("Run live checks separately. Unset OMNIWM_LIVE_CHECKS before running shards.")

    scratch = args.scratch_path.resolve()
    work = scratch / "test-shards" / f"{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    work.mkdir(parents=True)
    timings = scratch / "test-shards" / "suite-seconds.json"
    recorded = recorded_seconds(timings)

    started = time.monotonic()
    with hold_build(args.swift, scratch):
        if not args.prebuilt:
            subprocess.run(
                [args.swift, "build", "--build-tests", "--arch", "arm64", "--scratch-path", str(scratch), "--experimental-skip-acquiring-lock"],
                cwd=ROOT, check=True,
            )
        discovered = discover(args.swift, scratch)
        xctest, bundles, environment = xctest_launch(args.swift, scratch)
        queue = SuiteQueue(units(discovered, args.shards, lambda name: ci_test_plan.seconds(name, recorded)), args.shards)
        shards, interruption = run_shards(args.shards, queue, xctest, bundles, environment, work)
        if interruption is not None:
            return 128 + interruption
    elapsed = time.monotonic() - started

    runs = [run for shard in shards for run in shard]
    logs = [run.log.read_text(errors="replace") for run in runs]
    run_outcomes = [outcomes(log) for log in logs]
    record_seconds(timings, recorded, logs)
    by_log = dict(zip((run.log for run in runs), run_outcomes))
    for index, shard in enumerate(shards, 1):
        statuses = collections.Counter(status for run in shard for _, status in by_log[run.log])
        print(f"shard {index}: {len(shard)} processes, {sum(statuses.values())} tests, {statuses['failed']} failed, "
              f"{statuses['skipped']} skipped, {sum(run.seconds for run in shard):.1f} s")
    for run in runs:
        if run.exit_code:
            print(f"exit {run.exit_code}: {len(run.specifiers)} suites or tests, {run.seconds:.1f} s, log {run.log}")
    found = problems(discovered, run_outcomes, [str(run.log) for run in runs])
    for label, items in found.items():
        if items:
            print(f"{label} ({len(items)}): " + ", ".join(items[:20]))
    ok = all(run.exit_code == 0 for run in runs) and not any(found.values())
    total = sum(map(len, run_outcomes))
    print(f"{'passed' if ok else 'FAILED'}: {total} results for {len(discovered)} discovered tests in {len(runs)} processes "
          f"on {args.shards} shards, {elapsed:.1f} s, logs {work}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
