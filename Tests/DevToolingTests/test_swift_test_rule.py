from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[2]
HEADLESS = ROOT / "Tests/OmniWMHeadlessTests"
TESTS = [ROOT / "Tests/OmniWMTests", HEADLESS]
SKIP = re.compile(r"\bXCTSkip")
LITERAL_TIMEOUT = re.compile(r"\b(?:timeout:|executionTimeAllowance\s*=)\s*\.?[0-9]")


class SwiftTestRuleTests(unittest.TestCase):
    def offenders(self, pattern):
        return [
            f"{path.name}:{number}"
            for directory in TESTS
            for path in sorted(directory.rglob("*.swift"))
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1)
            if pattern.search(line)
        ]

    def test_headless_sources_stay_within_the_model_modules(self):
        modules = {"OmniWMAutomation", "OmniWMIPC", "OmniWMShellCore"}
        for directory in [HEADLESS, *(ROOT / "Sources" / name for name in modules)]:
            for path in directory.rglob("*.swift"):
                imports = set(re.findall(r"\bimport\s+(\w+)", path.read_text()))
                self.assertFalse(imports - modules - {"Foundation", "XCTest"}, f"{path}: {imports}")
        for path in HEADLESS.rglob("*.swift"):
            self.assertNotRegex(path.read_text(), r"\b(?:Process|NSAppleScript|DistributedNotificationCenter)\b"
                                                  r"|(?<!\.)\b(?:socket|dlopen|posix_spawn|system)\s*\(", str(path))

    def test_no_test_skips_itself(self):
        self.assertEqual(self.offenders(SKIP), [], "Fail with MissingTestPrerequisite, or gate on OMNIWM_LIVE_CHECKS")

    def test_timeouts_use_a_named_value(self):
        self.assertEqual(self.offenders(LITERAL_TIMEOUT), [], "Bound waits with failureBound, or name the fixture input")


if __name__ == "__main__":
    unittest.main()
