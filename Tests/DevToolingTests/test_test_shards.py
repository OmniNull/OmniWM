from pathlib import Path
import argparse
import importlib.util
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


class TestShardsTests(unittest.TestCase):
    def test_outcomes_read_every_finished_case_once(self):
        self.assertEqual(shards.outcomes(LOG), [(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed"), (BETA_SKIPPED, "skipped")])

    def test_problems_name_failed_missing_repeated_unknown_and_empty_shards(self):
        found = shards.problems(
            [ALPHA_ONE, ALPHA_TWO, GAMMA_NEVER],
            [[(ALPHA_ONE, "passed"), (ALPHA_TWO, "failed")], [(ALPHA_ONE, "passed"), (BETA_SKIPPED, "skipped")], []],
        )
        self.assertEqual(found["failed"], [ALPHA_TWO])
        self.assertEqual(found["missing"], [GAMMA_NEVER])
        self.assertEqual(found["repeated"], [ALPHA_ONE])
        self.assertEqual(found["unknown"], [BETA_SKIPPED])
        self.assertEqual(found["empty shards"], ["shard 3"])
        self.assertEqual(found["discovery"], [])

    def test_a_complete_run_has_no_problems(self):
        found = shards.problems([ALPHA_ONE, BETA_SKIPPED], [[(ALPHA_ONE, "passed")], [(BETA_SKIPPED, "skipped")]])
        self.assertFalse(any(found.values()))

    def test_an_empty_run_never_passes(self):
        found = shards.problems([], [[]])
        self.assertTrue(found["discovery"])
        self.assertEqual(found["empty shards"], ["shard 1"])

    def test_shard_counts_must_be_positive(self):
        self.assertEqual(shards.positive("2"), 2)
        with self.assertRaises(argparse.ArgumentTypeError):
            shards.positive("0")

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

    def test_full_plan_uses_the_requested_shard_count_and_skips_the_rest_in_the_last(self):
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            tests = root / "Tests/OmniWMTests"
            tests.mkdir(parents=True)
            names = ["AlphaTests", "BetaTests", "GammaTests"]
            for name in names:
                (tests / f"{name}.swift").write_text(f"final class {name}: XCTestCase {{}}\n")
            groups = shards.ci_test_plan.full(root, len(names) - 1)
        self.assertEqual([group["flag"] for group in groups], ["--filter"] * (len(names) - 2) + ["--skip"])
        self.assertEqual(groups[-1]["pattern"], groups[0]["pattern"])


if __name__ == "__main__":
    unittest.main()
