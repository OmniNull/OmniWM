from pathlib import Path
import argparse
import importlib.util
import json
import os
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts"))
SPEC = importlib.util.spec_from_file_location("test_shards", ROOT / "Scripts/test_shards.py")
shards = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(shards)

ALPHA_ONE = "OmniWMTests.AlphaTests/testOne"
ALPHA_TWO = "OmniWMTests.AlphaTests/testTwo"
BETA_SKIPPED = "OmniWMTests.BetaTests/testSkipped"
GAMMA_NEVER = "OmniWMTests.GammaTests/testNever"

LOG = """Test Suite 'AlphaTests' started at 2026-11-29 15:00:00.000.
Test Case '-[OmniWMTests.AlphaTests testOne]' started.
Test Case '-[OmniWMTests.AlphaTests testOne]' passed (0.001 seconds).
Test Case '-[OmniWMTests.AlphaTests testTwo]' started.
/tmp/AlphaTests.swift:9: error: -[OmniWMTests.AlphaTests testTwo] : XCTAssertTrue failed
Test Case '-[OmniWMTests.AlphaTests testTwo]' failed (0.002 seconds).
Test Case '-[OmniWMTests.BetaTests testSkipped]' started.
Test Case '-[OmniWMTests.BetaTests testSkipped]' skipped (0.000 seconds).
"""

FAKE_XCTEST = """import sys
specifiers, bundle = sys.argv[2].split(","), sys.argv[3]
assert sys.argv[1] == "-XCTest" and bundle.endswith(".xctest"), sys.argv
for specifier in specifiers:
    suite = specifier.removeprefix("OmniWMTests.")
    print(f"Test Case '-[OmniWMTests.{suite} testOne]' passed (0.001 seconds).")
sys.exit(3 if "BetaTests" in sys.argv[2] else 0)
"""


def queued(queue):
    batches = []
    while (batch := queue.take()) is not None:
        batches.append(batch)
    return batches


class TestShardsTests(unittest.TestCase):
    def test_outcomes_read_every_finished_case_once(self):
        self.assertEqual(shards.outcomes(LOG), [(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed"), (BETA_SKIPPED, "skipped")])

    def test_problems_name_failed_missing_repeated_unknown_and_empty_processes(self):
        found = shards.problems(
            [ALPHA_ONE, ALPHA_TWO, GAMMA_NEVER],
            [[(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed")], [(ALPHA_ONE, "passed"), (BETA_SKIPPED, "skipped")], []],
            ["1-1.log", "2-1.log", "2-2.log"],
        )
        self.assertEqual(found["failed"], [ALPHA_TWO])
        self.assertEqual(found["missing"], [GAMMA_NEVER])
        self.assertEqual(found["repeated"], [ALPHA_ONE])
        self.assertEqual(found["unknown"], [BETA_SKIPPED])
        self.assertEqual(found["empty processes"], ["2-2.log"])
        self.assertEqual(found["discovery"], [])

    def test_a_complete_run_has_no_problems(self):
        found = shards.problems([ALPHA_ONE, BETA_SKIPPED], [[(ALPHA_ONE, "passed")], [(BETA_SKIPPED, "skipped")]], ["a", "b"])
        self.assertFalse(any(found.values()))

    def test_an_empty_run_never_passes(self):
        found = shards.problems([], [[]], ["1-1.log"])
        self.assertTrue(found["discovery"])
        self.assertEqual(found["empty processes"], ["1-1.log"])

    def test_shard_counts_must_be_positive(self):
        self.assertEqual(shards.positive("2"), 2)
        with self.assertRaises(argparse.ArgumentTypeError):
            shards.positive("0")

    def test_discovery_keeps_xctest_ids_and_refuses_any_it_cannot_run(self):
        self.assertEqual(shards.xctest_ids(f"{ALPHA_ONE}\n\n{BETA_SKIPPED}\n"), [ALPHA_ONE, BETA_SKIPPED])
        with self.assertRaises(SystemExit):
            shards.xctest_ids(f"{ALPHA_ONE}\nOmniWMTests.SwiftTestingSuite/example()\n")

    def test_every_discovered_suite_is_one_unit_and_the_shell_suites_share_one(self):
        shell = sorted(shards.ci_test_plan.SHELL_SUITES)[:2]
        discovered = [ALPHA_ONE, ALPHA_TWO, BETA_SKIPPED] + [f"OmniWMTests.{name}/testShell" for name in shell]
        self.assertEqual(shards.units(discovered, 1, lambda name: 1.0), [
            ([f"OmniWMTests.{name}" for name in shell], 2.0), (["OmniWMTests.AlphaTests"], 1.0), (["OmniWMTests.BetaTests"], 1.0),
        ])

    def test_a_cache_of_zero_second_suites_keeps_each_suite_whole(self):
        self.assertEqual(shards.units([ALPHA_ONE, ALPHA_TWO, BETA_SKIPPED], 2, lambda name: 0.0), [
            (["OmniWMTests.AlphaTests"], 0.0), (["OmniWMTests.BetaTests"], 0.0),
        ])

    def test_a_suite_heavier_than_a_batch_splits_into_parts_of_whole_tests(self):
        heavy = [f"OmniWMTests.HeavyTests/test{index:02}" for index in range(40)]
        shell = sorted(shards.ci_test_plan.SHELL_SUITES)[0]
        shell_tests = [f"OmniWMTests.{shell}/test{index:02}" for index in range(40)]
        seconds = {"HeavyTests": 90.0, shell: 90.0, "LightTests": 10.0}
        found = shards.units(heavy + shell_tests + ["OmniWMTests.LightTests/testOne"], 2, seconds.get)
        self.assertEqual(found, [
            ([f"OmniWMTests.{shell}"], 90.0), (heavy[:20], 45.0), (heavy[20:], 45.0), (["OmniWMTests.LightTests"], 10.0),
        ])

    def test_a_suite_never_splits_into_parts_smaller_than_the_minimum(self):
        heavy = [f"OmniWMTests.HeavyTests/test{index:02}" for index in range(shards.MIN_TESTS_PER_PART * 2 - 1)]
        self.assertEqual(shards.units(heavy, 8, lambda name: 100.0), [(["OmniWMTests.HeavyTests"], 100.0)])

    def test_an_uneven_split_spreads_the_remainder_and_keeps_every_part_at_the_minimum(self):
        heavy = [f"OmniWMTests.HeavyTests/test{index:02}" for index in range(shards.MIN_TESTS_PER_PART * 3 + 1)]
        parts = [part for part, _ in shards.units(heavy, 8, lambda name: 100.0)]
        self.assertEqual([len(part) for part in parts], [17, 16, 16])
        self.assertEqual([test for part in parts for test in part], heavy)

    def test_a_cancelled_queue_hands_out_nothing_more(self):
        queue = shards.SuiteQueue([(["Heavy"], 60.0), (["Light"], 6.0)], 1)
        self.assertEqual(queue.take(), ["Heavy"])
        queue.cancel()
        self.assertIsNone(queue.take())

    def test_the_queue_hands_out_every_unit_once_heaviest_first(self):
        test_units = [(["Light"], 6.0), (["Heavy"], 60.0), (["Medium"], 20.0), (["ShellA", "ShellB"], 0.2)]
        test_units += [([f"Tiny{index}"], 0.1) for index in range(30)]
        batches = queued(shards.SuiteQueue(test_units, 2))
        self.assertEqual(batches[0], ["Heavy"])
        self.assertEqual(sorted(name for batch in batches for name in batch), sorted(name for unit, _ in test_units for name in unit))
        self.assertTrue(any("ShellA" in batch and batch.index("ShellB") == batch.index("ShellA") + 1 for batch in batches))
        self.assertLess(len(batches), len(test_units) / 4)

    def test_the_queue_groups_small_suites_up_to_the_minimum_batch(self):
        batches = queued(shards.SuiteQueue([([f"Tiny{index:02}"], 0.25) for index in range(100)], 4))
        self.assertEqual([len(batch) for batch in batches], [20] * 5)

    def test_the_xctest_environment_matches_what_swift_test_gives_xctest(self):
        platform = Path("/Xcode/Platforms/MacOSX.platform")
        environment = shards.xctest_environment(
            {"PATH": "/bin", "DYLD_LIBRARY_PATH": "/existing"}, Path("/build/Debug"), Path("/toolchain/testing"), platform,
        )
        self.assertEqual(environment["PATH"], "/bin")
        self.assertEqual(environment["DYLD_FRAMEWORK_PATH"],
                         f"{platform}/Developer/Library/Frameworks:{platform}/Developer/Library/PrivateFrameworks")
        self.assertEqual(environment["DYLD_LIBRARY_PATH"], f"/build/Debug:/toolchain/testing:{platform}/Developer/usr/lib:/existing")
        self.assertEqual((environment["NO_COLOR"], environment["SWIFT_TESTING_ENABLED"],
                          environment["SWIFT_TESTING_XCTEST_INTEROP_MODE"]), ("1", "0", "complete"))

    def test_xctest_runs_the_queued_suites_and_tests_from_the_bundle(self):
        self.assertEqual(shards.xctest_command(["/x/xctest"], ["OmniWMTests.AlphaTests", ALPHA_ONE], Path("/b/T.xctest")),
                         ["/x/xctest", "-XCTest", f"OmniWMTests.AlphaTests,{ALPHA_ONE}", "/b/T.xctest"])

    def test_the_bin_path_must_hold_exactly_one_test_bundle(self):
        with tempfile.TemporaryDirectory() as raw:
            bin_path = Path(raw)
            with self.assertRaises(SystemExit):
                shards.test_bundle(bin_path)
            (bin_path / "OmniWMTests.xctest").mkdir()
            self.assertEqual(shards.test_bundle(bin_path), bin_path / "OmniWMTests.xctest")
            (bin_path / "Other.xctest").mkdir()
            with self.assertRaises(SystemExit):
                shards.test_bundle(bin_path)

    def test_a_shard_runs_batches_until_the_queue_is_empty_and_keeps_each_exit_code(self):
        with tempfile.TemporaryDirectory() as raw:
            work = Path(raw)
            fake = work / "xctest.py"
            fake.write_text(FAKE_XCTEST)
            suites = [[f"OmniWMTests.{name}"] for name in ("AlphaTests", "BetaTests", "GammaTests")]
            queue = shards.SuiteQueue([(suite, 10.0) for suite in suites], 1)
            runs = shards.run_shard(1, queue, [sys.executable, str(fake)], work / "T.xctest", dict(os.environ), work)
            self.assertEqual([run.specifiers for run in runs], suites)
            self.assertEqual([run.exit_code for run in runs], [0, 3, 0])
            self.assertEqual([run.log.name for run in runs], ["1-1.log", "1-2.log", "1-3.log"])
            self.assertEqual(shards.outcomes(runs[1].log.read_text()), [("OmniWMTests.BetaTests/testOne", "passed")])

    def test_recorded_seconds_add_up_each_suites_parts_and_replace_the_last_run(self):
        with tempfile.TemporaryDirectory() as raw:
            path = Path(raw) / "suite-seconds.json"
            self.assertEqual(shards.recorded_seconds(path), {})
            path.write_text("{")
            self.assertEqual(shards.recorded_seconds(path), {})
            log = ("Test Suite 'AlphaTests' passed at 2026-11-29 15:00:01.000.\n"
                   "\t Executed 2 tests, with 0 failures (0 unexpected) in 1.3 (1.35) seconds\n")
            shards.record_seconds(path, {"AlphaTests": 9.0, "BetaTests": 2.0}, [log, log])
            self.assertEqual(json.loads(path.read_text()), {"AlphaTests": 2.6, "BetaTests": 2.0})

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
