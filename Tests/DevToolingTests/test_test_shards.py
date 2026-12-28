from pathlib import Path
import argparse
import importlib.util
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts"))
SPEC = importlib.util.spec_from_file_location("test_shards", ROOT / "Scripts/test_shards.py")
shards = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(shards)

ALPHA_ONE = "OmniWMTests.AlphaTests/testOne"
ALPHA_TWO = "OmniWMTests.AlphaTests/testTwo"
BETA_SKIPPED = "OmniWMTests.BetaTests/testSkipped"
GAMMA_NEVER = "OmniWMTests.GammaTests/testNever"
ALPHA_SUITE = ALPHA_ONE.partition("/")[0]
BETA_SUITE = BETA_SKIPPED.partition("/")[0]
GAMMA_SUITE = GAMMA_NEVER.partition("/")[0]
CATALOG_SUITE = "OmniWMCatalogTests.AlphaTests"
HEADLESS_SUITE = "OmniWMHeadlessTests.AlphaTests"
PROCESS_TIMEOUT_SECONDS = 10

LOG = """Test Suite 'AlphaTests' started at 2026-11-29 15:00:00.000.
Test Case '-[OmniWMTests.AlphaTests testOne]' started.
Test Case '-[OmniWMTests.AlphaTests testOne]' passed (0.001 seconds).
Test Case '-[OmniWMTests.AlphaTests testTwo]' started.
/tmp/AlphaTests.swift:9: error: -[OmniWMTests.AlphaTests testTwo] : XCTAssertTrue failed
Test Case '-[OmniWMTests.AlphaTests testTwo]' failed (0.002 seconds).
Test Case '-[OmniWMTests.BetaTests testSkipped]' started.
Test Case '-[OmniWMTests.BetaTests testSkipped]' skipped (0.000 seconds).
"""

FAKE_XCTEST = """import json
from pathlib import Path
import sys
exit_codes, test_option, cases, bundle = sys.argv[1:]
specifiers = cases.split(",")
assert test_option == "-XCTest", sys.argv
for specifier in specifiers:
    assert Path(bundle).stem == specifier.partition(".")[0], sys.argv
    print(f"Test Case '-[{specifier} testOne]' passed (0.001 seconds).")
sys.exit(max(json.loads(exit_codes)[suite] for suite in specifiers))
"""

BLOCKING_XCTEST = r"""import json
import os
from pathlib import Path
import socket
import subprocess
import sys

fixture_root = Path(os.environ.get("OMNIWM_TEST_SHELL_FIXTURE_ROOT", sys.argv[2]))
fixture_root.mkdir(exist_ok=True)
(fixture_root / "copied-shell").mkdir()
with socket.create_connection(("127.0.0.1", int(sys.argv[1]))) as connection:
    fd = connection.fileno()
    descendant = subprocess.Popen(
        [sys.executable, "-c", "import os, sys; os.read(int(sys.argv[1]), 1)", str(fd)], pass_fds=(fd,),
    )
    connection.sendall(json.dumps([os.getpid(), os.getpgrp(), str(fixture_root)]).encode() + b"\n")
    connection.recv(1)
    descendant.wait()
"""

RUNNER_WITH_FAKE_XCTEST = """import contextlib
import os
from pathlib import Path
import sys

scripts, scratch, case, port, fake = sys.argv[1:]
sys.path.insert(0, scripts)
import test_shards as shards

os.environ["OMNIWM_ISOLATED_DESKTOP"] = "1"
os.environ.pop("OMNIWM_LIVE_CHECKS", None)
shards.hold_build = lambda *_: contextlib.nullcontext()
shards.discover = lambda *_: [case]
shards.xctest_launch = lambda *_: (
    [sys.executable, "-c", fake, port, str(Path(scratch) / "unmanaged-fixture")],
    {"OmniWMTests": Path(scratch) / "OmniWMTests.xctest"},
    dict(os.environ),
)
sys.argv = [sys.argv[0], "--prebuilt", "--shards", "1", "--scratch-path", scratch]
sys.exit(shards.main())
"""


def queued(queue):
    batches = []
    while (batch := queue.take()) is not None:
        batches.append(batch)
    return batches


class TestShardsTests(unittest.TestCase):
    def test_even_prebuilt_shards_require_explicit_desktop_opt_in(self):
        for value in ("", "0", "true"):
            with patch.dict(os.environ, {"OMNIWM_ISOLATED_DESKTOP": value}), \
                    patch.object(sys, "argv", ["test_shards.py", "--prebuilt"]), \
                    patch.object(shards, "hold_build") as build:
                with self.assertRaisesRegex(SystemExit, "OMNIWM_ISOLATED_DESKTOP=1"):
                    shards.main()
                build.assert_not_called()

    def test_prebuilt_shards_refuse_live_checks(self):
        with patch.dict(os.environ, {"OMNIWM_ISOLATED_DESKTOP": "1", "OMNIWM_LIVE_CHECKS": "1"}), \
                patch.object(sys, "argv", ["test_shards.py", "--prebuilt"]):
            with self.assertRaisesRegex(SystemExit, "OMNIWM_LIVE_CHECKS"):
                shards.main()

    def test_outcomes_read_every_finished_case_once(self):
        self.assertEqual(shards.outcomes(LOG), [(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed"), (BETA_SKIPPED, "skipped")])

    def test_problems_name_failed_missing_repeated_unknown_and_empty_processes(self):
        logs = ["1-1.log", "2-1.log", "2-2.log"]
        found = shards.problems(
            [ALPHA_ONE, ALPHA_TWO, GAMMA_NEVER],
            [[(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed")], [(ALPHA_ONE, "passed"), (BETA_SKIPPED, "skipped")], []],
            logs,
        )
        self.assertEqual(found["failed"], [ALPHA_TWO])
        self.assertEqual(found["missing"], [GAMMA_NEVER])
        self.assertEqual(found["repeated"], [ALPHA_ONE])
        self.assertEqual(found["unknown"], [BETA_SKIPPED])
        self.assertEqual(found["empty processes"], [logs[-1]])
        self.assertEqual(found["discovery"], [])

    def test_a_complete_run_has_no_problems(self):
        found = shards.problems([ALPHA_ONE, BETA_SKIPPED], [[(ALPHA_ONE, "passed")], [(BETA_SKIPPED, "skipped")]], ["a", "b"])
        self.assertFalse(any(found.values()))

    def test_an_empty_run_never_passes(self):
        log = "1-1.log"
        found = shards.problems([], [[]], [log])
        self.assertTrue(found["discovery"])
        self.assertEqual(found["empty processes"], [log])

    def test_shard_counts_must_be_positive(self):
        valid_count = 2
        self.assertEqual(shards.positive(str(valid_count)), valid_count)
        with self.assertRaises(argparse.ArgumentTypeError):
            shards.positive("0")

    def test_discovery_keeps_xctest_ids_and_refuses_any_it_cannot_run(self):
        self.assertEqual(shards.xctest_ids(f"{ALPHA_ONE}\n\n{BETA_SKIPPED}\n"), [ALPHA_ONE, BETA_SKIPPED])
        with self.assertRaises(SystemExit):
            shards.xctest_ids(f"{ALPHA_ONE}\nOmniWMTests.SwiftTestingSuite/example()\n")

    def test_catalog_and_app_suites_keep_distinct_ids_from_discovery_to_results(self):
        catalog_test = CATALOG_SUITE + "/" + ALPHA_ONE.partition("/")[2]
        cases = [ALPHA_ONE, catalog_test]
        discovered = shards.xctest_ids("\n".join(cases))
        self.assertEqual(discovered, cases)
        units = shards.units(discovered, len(cases), lambda _: shards.ci_test_plan.DEFAULT_SECONDS)
        self.assertEqual(sorted(names for names, _ in units), [[CATALOG_SUITE], [ALPHA_SUITE]])
        log = "\n".join(f"Test Case '-[{case.replace('/', ' ')}]' passed (0.001 seconds)." for case in cases)
        self.assertEqual(shards.outcomes(log), [(case, "passed") for case in cases])

    def test_every_discovered_suite_is_one_unit_and_the_shell_suites_share_one(self):
        shell = sorted(shards.ci_test_plan.SHELL_SUITES)[:2]
        seconds_per_suite = 1.0
        discovered = [ALPHA_ONE, ALPHA_TWO, BETA_SKIPPED] + [f"{name}/testShell" for name in shell]
        self.assertEqual(shards.units(discovered, 1, lambda _: seconds_per_suite), [
            (shell, len(shell) * seconds_per_suite),
            ([ALPHA_SUITE], seconds_per_suite),
            ([BETA_SUITE], seconds_per_suite),
        ])

    def test_a_cache_of_zero_second_suites_keeps_each_suite_whole(self):
        cached_seconds = 0.0
        suites = [ALPHA_SUITE, BETA_SUITE]
        self.assertEqual(
            shards.units([ALPHA_ONE, ALPHA_TWO, BETA_SKIPPED], len(suites), lambda _: cached_seconds),
            [([suite], cached_seconds) for suite in suites],
        )

    def test_a_suite_heavier_than_a_batch_splits_into_parts_of_whole_tests(self):
        shard_count = 2
        expected_part_size = shards.MIN_TESTS_PER_PART
        test_count = shard_count * expected_part_size
        heavy_name, light_name = "OmniWMTests.HeavyTests", "OmniWMTests.LightTests"
        heavy = [f"{heavy_name}/test{index:02}" for index in range(test_count)]
        shell = sorted(shards.ci_test_plan.SHELL_SUITES)[0]
        shell_tests = [f"{shell}/test{index:02}" for index in range(test_count)]
        seconds = {heavy_name: 90.0, shell: 90.0, light_name: 10.0}
        found = shards.units(heavy + shell_tests + [f"{light_name}/testOne"], shard_count, seconds.get)
        expected_part_seconds = seconds[heavy_name] / shard_count
        self.assertEqual(found, [
            ([shell], seconds[shell]),
            (heavy[:expected_part_size], expected_part_seconds),
            (heavy[expected_part_size:], expected_part_seconds),
            ([light_name], seconds[light_name]),
        ])

    def test_a_suite_never_splits_into_parts_smaller_than_the_minimum(self):
        suite = "OmniWMTests.HeavyTests"
        suite_seconds = 100.0
        heavy = [f"{suite}/test{index:02}" for index in range(shards.MIN_TESTS_PER_PART * 2 - 1)]
        self.assertEqual(shards.units(heavy, shards.SHARDS, lambda _: suite_seconds), [([suite], suite_seconds)])

    def test_an_uneven_split_spreads_the_remainder_and_keeps_every_part_at_the_minimum(self):
        part_count = 3
        size = shards.MIN_TESTS_PER_PART
        remainder = 1
        heavy = [f"OmniWMTests.HeavyTests/test{index:02}" for index in range(size * part_count + remainder)]
        parts = [part for part, _ in shards.units(heavy, part_count, lambda _: 100.0)]
        self.assertEqual([len(part) for part in parts], [size + remainder] + [size] * (part_count - 1))
        self.assertEqual([test for part in parts for test in part], heavy)

    def test_a_cancelled_queue_hands_out_nothing_more(self):
        heavy, light = ["Heavy"], ["Light"]
        queue = shards.SuiteQueue([(heavy, 60.0), (light, 6.0)], 1)
        self.assertEqual(queue.take(), heavy)
        queue.cancel()
        self.assertIsNone(queue.take())

    def test_cancellation_refuses_to_launch_a_batch_already_taken(self):
        queue = shards.SuiteQueue([([ALPHA_SUITE], shards.MIN_BATCH_SECONDS)], 1)
        specifiers = queue.take()
        queue.cancel()
        command = shards.xctest_command(["xctest"], specifiers, Path("Test.xctest"))
        with patch.object(shards.subprocess, "Popen") as launch:
            self.assertIsNone(queue.run_child(command, {}, None))
        launch.assert_not_called()

    def test_the_queue_hands_out_every_unit_once_heaviest_first(self):
        shard_count = 2
        heavy, shell = ["Heavy"], ["ShellA", "ShellB"]
        test_units = [(["Light"], 6.0), (heavy, 60.0), (["Medium"], 20.0), (shell, 0.2)]
        test_units += [([f"Tiny{index}"], 0.1) for index in range(30)]
        batches = queued(shards.SuiteQueue(test_units, shard_count))
        self.assertEqual(batches[0], heavy)
        self.assertEqual(sorted(name for batch in batches for name in batch), sorted(name for unit, _ in test_units for name in unit))
        shell_batch = next(batch for batch in batches if shell[0] in batch)
        shell_start = shell_batch.index(shell[0])
        self.assertEqual(shell_batch[shell_start:shell_start + len(shell)], shell)
        self.assertLess(len(batches), len(test_units) / (shard_count * shards.BATCHES_PER_SHARD))

    def test_the_queue_groups_small_suites_up_to_the_minimum_batch(self):
        shard_count = 4
        seconds_per_suite = 0.25
        expected_batch_size = int(shards.MIN_BATCH_SECONDS / seconds_per_suite)
        expected_batch_count = shard_count * shards.BATCHES_PER_SHARD - 1
        test_units = [([f"Tiny{index:02}"], seconds_per_suite) for index in range(expected_batch_size * expected_batch_count)]
        batches = queued(shards.SuiteQueue(test_units, shard_count))
        self.assertEqual([len(batch) for batch in batches], [expected_batch_size] * expected_batch_count)

    def test_the_xctest_environment_matches_what_swift_test_gives_xctest(self):
        developer = Path("/Xcode/Platforms/MacOSX.platform/Developer")
        bin_path, testing_library = Path("/build/Debug"), Path("/toolchain/testing")
        base = {"PATH": "/bin"}
        environment = shards.xctest_environment(base, bin_path, testing_library, developer.parent)
        self.assertEqual(environment["PATH"], base["PATH"])
        self.assertEqual(environment["DYLD_FRAMEWORK_PATH"],
                         f"{developer}/Library/Frameworks:{developer}/Library/PrivateFrameworks")
        self.assertEqual(environment["DYLD_LIBRARY_PATH"], f"{bin_path}:{testing_library}:{developer}/usr/lib")
        self.assertEqual((environment["NO_COLOR"], environment["SWIFT_TESTING_ENABLED"],
                          environment["SWIFT_TESTING_XCTEST_INTEROP_MODE"]), ("1", "0", "complete"))

    def test_the_xctest_environment_prefers_inherited_search_paths_and_interop(self):
        developer = Path("/Xcode/Platforms/MacOSX.platform/Developer")
        bin_path, testing_library = Path("/build/Debug"), Path("/toolchain/testing")
        base = {
            "DYLD_FRAMEWORK_PATH": "/existing/frameworks",
            "DYLD_LIBRARY_PATH": "/existing/libraries",
            "SWIFT_TESTING_XCTEST_INTEROP_MODE": "minimal",
        }
        environment = shards.xctest_environment(base, bin_path, testing_library, developer.parent)
        self.assertEqual(environment["DYLD_FRAMEWORK_PATH"],
                         f"{base['DYLD_FRAMEWORK_PATH']}:{developer}/Library/Frameworks:{developer}/Library/PrivateFrameworks")
        self.assertEqual(environment["DYLD_LIBRARY_PATH"],
                         f"{base['DYLD_LIBRARY_PATH']}:{bin_path}:{testing_library}:{developer}/usr/lib")
        self.assertEqual(environment["SWIFT_TESTING_XCTEST_INTEROP_MODE"], base["SWIFT_TESTING_XCTEST_INTEROP_MODE"])

    def test_xctest_runs_the_queued_suites_and_tests_from_the_bundle(self):
        command, specifiers, bundle = ["/x/xctest"], [ALPHA_SUITE, ALPHA_ONE], Path("/b/T.xctest")
        self.assertEqual(shards.xctest_command(command, specifiers, bundle),
                         [*command, "-XCTest", ",".join(specifiers), str(bundle)])

    def test_the_bin_path_must_hold_one_bundle_for_each_target(self):
        with tempfile.TemporaryDirectory() as raw:
            bin_path = Path(raw)
            with self.assertRaises(SystemExit):
                shards.test_bundles(bin_path)
            bundles = {target: bin_path / f"{target}.xctest" for target in shards.ci_test_plan.TEST_TARGETS}
            bundles["OmniWMTests"].mkdir()
            with self.assertRaises(SystemExit):
                shards.test_bundles(bin_path)
            for name, path in bundles.items():
                if name != "OmniWMTests":
                    path.mkdir()
            self.assertEqual(shards.test_bundles(bin_path), bundles)
            (bin_path / "Other.xctest").mkdir()
            with self.assertRaises(SystemExit):
                shards.test_bundles(bin_path)

    def test_a_shard_runs_batches_until_the_queue_is_empty_and_keeps_each_exit_code(self):
        with tempfile.TemporaryDirectory() as raw:
            work = Path(raw)
            fake = work / "xctest.py"
            fake.write_text(FAKE_XCTEST)
            suite_exit_codes = {ALPHA_SUITE: 0, BETA_SUITE: 3, GAMMA_SUITE: 0}
            queue = shards.SuiteQueue([([suite], shards.MIN_BATCH_SECONDS) for suite in suite_exit_codes], len(suite_exit_codes))
            shard_index = 1
            command = [sys.executable, str(fake), json.dumps(suite_exit_codes)]
            bundles = {"OmniWMTests": work / "OmniWMTests.xctest"}
            runs = shards.run_shard(shard_index, queue, command, bundles, dict(os.environ), work)
            self.assertEqual([run.specifiers for run in runs], [[suite] for suite in suite_exit_codes])
            self.assertEqual([run.exit_code for run in runs], list(suite_exit_codes.values()))
            self.assertEqual([run.log.name for run in runs],
                             [f"{shard_index}-{batch}.log" for batch in range(1, len(suite_exit_codes) + 1)])
            for run, suite in zip(runs, suite_exit_codes):
                self.assertEqual(shards.outcomes(run.log.read_text()), [(f"{suite}/testOne", "passed")])

    def test_a_mixed_batch_launches_each_targets_specs_with_its_bundle(self):
        with tempfile.TemporaryDirectory() as raw:
            work = Path(raw)
            suite_exit_codes = {ALPHA_SUITE: 0, BETA_SUITE: 0, CATALOG_SUITE: 0, HEADLESS_SUITE: 0}
            queue = shards.SuiteQueue(
                [([suite], shards.MIN_BATCH_SECONDS / len(suite_exit_codes)) for suite in suite_exit_codes], 1,
            )
            with patch.object(queue, "take", wraps=queue.take) as take_batch:
                command = [sys.executable, "-c", FAKE_XCTEST, json.dumps(suite_exit_codes)]
                bundles = {target: work / f"{target}.xctest" for target in shards.ci_test_plan.TEST_TARGETS}
                runs = shards.run_shard(1, queue, command, bundles, dict(os.environ), work)
                self.assertEqual(take_batch.call_count, 2)
            self.assertEqual([run.specifiers for run in runs], [[CATALOG_SUITE], [HEADLESS_SUITE], [ALPHA_SUITE, BETA_SUITE]])
            self.assertEqual([run.exit_code for run in runs], [0] * len(bundles))

    def test_signalling_only_the_runner_ends_the_xctest_group_and_removes_its_fixture_root(self):
        for signum in (signal.SIGINT, signal.SIGTERM):
            with self.subTest(signum=signum), tempfile.TemporaryDirectory() as raw:
                with socket.create_server(("127.0.0.1", 0)) as server:
                    server.settimeout(PROCESS_TIMEOUT_SECONDS)
                    port = str(server.getsockname()[1])
                    runner = subprocess.Popen(
                        [sys.executable, "-c", RUNNER_WITH_FAKE_XCTEST, str(ROOT / "Scripts"), raw, ALPHA_ONE, port, BLOCKING_XCTEST],
                        stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True,
                    )
                    try:
                        connection, _ = server.accept()
                        with connection, connection.makefile() as observer:
                            connection.settimeout(PROCESS_TIMEOUT_SECONDS)
                            child_pid, child_group, fixture_root = json.loads(observer.readline())
                            marker = Path(fixture_root) / "copied-shell"
                            self.assertTrue(marker.is_dir())
                            self.assertEqual(child_group, child_pid)
                            self.assertNotEqual(child_group, runner.pid)
                            runner.send_signal(signum)
                            self.assertEqual(observer.read(1), "")
                        _, stderr = runner.communicate(timeout=PROCESS_TIMEOUT_SECONDS)
                        self.assertEqual(runner.returncode, 128 + signum, stderr)
                        with self.assertRaises(ProcessLookupError):
                            os.kill(child_pid, 0)
                        self.assertFalse(Path(fixture_root).exists())
                    finally:
                        if runner.poll() is None:
                            runner.kill()
                        runner.communicate(timeout=PROCESS_TIMEOUT_SECONDS)

    def test_recorded_seconds_add_up_each_suites_parts_and_replace_the_last_run(self):
        with tempfile.TemporaryDirectory() as raw:
            path = Path(raw) / "suite-seconds.json"
            self.assertEqual(shards.recorded_seconds(path), {})
            path.write_text("{")
            self.assertEqual(shards.recorded_seconds(path), {})
            suite = ALPHA_SUITE.removeprefix("OmniWMTests.")
            other = BETA_SUITE.removeprefix("OmniWMTests.")
            previous = {suite: 9.0, other: 2.0}
            seconds_per_part = 1.3
            log = (f"Test Suite '{suite}' passed at 2026-11-29 15:00:01.000.\n"
                   f"\t Executed 2 tests, with 0 failures (0 unexpected) in {seconds_per_part} (1.35) seconds\n")
            logs = [log, log]
            shards.record_seconds(path, previous, logs)
            self.assertEqual(json.loads(path.read_text()), {**previous, suite: seconds_per_part * len(logs)})

    def test_the_build_lock_is_the_file_swiftpm_names_after_the_scratch_path(self):
        scratch = Path("/tmp/project/.build")
        lock = shards.swiftpm_lock(scratch)
        self.assertEqual(lock.parent, Path(tempfile.gettempdir()))
        self.assertEqual(lock.name, str(scratch).replace("/", "_") + ".lock")

    def test_holding_a_build_uses_the_lock_swiftpm_created_and_never_creates_it(self):
        with tempfile.TemporaryDirectory() as raw:
            scratch = Path(raw) / ".build"
            lock = shards.swiftpm_lock(scratch)
            with self.assertRaises(SystemExit):
                shards.hold_build("/usr/bin/true", scratch)
            self.assertFalse(lock.exists())
            lock.touch()
            self.addCleanup(lock.unlink)
            with shards.hold_build("/usr/bin/false", scratch) as held:
                self.assertEqual(os.fstat(held.fileno()).st_ino, lock.stat().st_ino)


if __name__ == "__main__":
    unittest.main()
