"""Run the Swift test suite as concurrent serial shards, one XCTest process each, as CI does."""

import argparse
import collections
import concurrent.futures
import fcntl
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import ci_test_plan

ROOT = Path(__file__).resolve().parents[1]
PINNED_SWIFT = Path(os.environ.get("SWIFTLY_HOME_DIR", Path.home() / ".swiftly")) / "bin/swift"
TEST_ID = re.compile(r"^OmniWMTests\.\w+/\w+$")
CASE = re.compile(r"Test Case '-\[OmniWMTests\.(\w+) (\w+)\]' (passed|failed|skipped)")


def positive(value):
    count = int(value)
    if count < 1:
        raise argparse.ArgumentTypeError("needs at least one shard")
    return count


def discover(swift, scratch):
    listed = subprocess.run(
        [swift, "test", "list", "--skip-build", "--arch", "arm64", "--scratch-path", str(scratch)],
        cwd=ROOT, check=True, capture_output=True, text=True,
    ).stdout
    return [line for line in listed.splitlines() if TEST_ID.match(line)]


def outcomes(log):
    return [(f"OmniWMTests.{suite}/{test}", status) for suite, test, status in CASE.findall(log)]


def problems(discovered, shard_outcomes):
    ran = [outcome for shard in shard_outcomes for outcome in shard]
    counts = collections.Counter(test for test, _ in ran)
    return {
        "discovery": [] if discovered else ["no tests discovered"],
        "empty shards": [f"shard {index}" for index, shard in enumerate(shard_outcomes, 1) if not shard],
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


def clone(scratch, destination, excluded):
    destination.mkdir(parents=True)
    for entry in scratch.iterdir():
        if entry.name != excluded:
            subprocess.run(["cp", "-c", "-R", str(entry), str(destination / entry.name)], check=True)


def run_shard(swift, clone_dir, group, log_path):
    started = time.monotonic()
    with log_path.open("w") as log:
        exit_code = subprocess.run(
            [swift, "test", "--skip-build", "--arch", "arm64", "--scratch-path", str(clone_dir), group["flag"], group["pattern"]],
            cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
        ).returncode
    return exit_code, time.monotonic() - started


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--shards", type=positive, default=ci_test_plan.SHARDS)
    parser.add_argument("--swift", default=str(PINNED_SWIFT))
    parser.add_argument("--scratch-path", type=Path, default=ROOT / ".build")
    parser.add_argument("--prebuilt", action="store_true", help="test the existing build instead of building the tests first")
    args = parser.parse_args()

    scratch = args.scratch_path.resolve()
    groups = ci_test_plan.full(ROOT, args.shards)
    work = scratch / "test-shards" / f"{time.strftime('%Y%m%d-%H%M%S')}-{os.getpid()}"
    clones = [work / str(index) for index in range(1, len(groups) + 1)]
    logs = [work / f"{index}.log" for index in range(1, len(groups) + 1)]

    started = time.monotonic()
    try:
        with hold_build(args.swift, scratch), concurrent.futures.ThreadPoolExecutor(len(groups)) as pool:
            if not args.prebuilt:
                subprocess.run(
                    [args.swift, "build", "--build-tests", "--arch", "arm64", "--scratch-path", str(scratch), "--experimental-skip-acquiring-lock"],
                    cwd=ROOT, check=True,
                )
            list(pool.map(lambda clone_dir: clone(scratch, clone_dir, "test-shards"), clones))
        discovered = discover(args.swift, clones[0])
        with concurrent.futures.ThreadPoolExecutor(len(groups)) as pool:
            results = list(pool.map(lambda shard: run_shard(args.swift, *shard), zip(clones, groups, logs)))
    finally:
        for clone_dir in clones:
            shutil.rmtree(clone_dir, ignore_errors=True)
    elapsed = time.monotonic() - started

    shard_outcomes = [outcomes(log_path.read_text(errors="replace")) for log_path in logs]
    for group, (exit_code, seconds), log_path, ran in zip(groups, results, logs, shard_outcomes):
        statuses = collections.Counter(status for _, status in ran)
        print(f"{group['name']}: {len(ran)} tests, {statuses['failed']} failed, {statuses['skipped']} skipped, "
              f"exit {exit_code}, {seconds:.1f} s, log {log_path}")
    found = problems(discovered, shard_outcomes)
    for label, items in found.items():
        if items:
            print(f"{label} ({len(items)}): " + ", ".join(items[:20]))
    ok = all(exit_code == 0 for exit_code, _ in results) and not any(found.values())
    total = sum(map(len, shard_outcomes))
    print(f"{'passed' if ok else 'FAILED'}: {total} results for {len(discovered)} discovered tests in {len(groups)} shards, {elapsed:.1f} s")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
