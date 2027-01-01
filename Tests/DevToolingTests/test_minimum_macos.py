import plistlib
import re
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[2]


class MinimumMacOSTests(unittest.TestCase):
    def setUp(self):
        package = (SOURCE / "Package.swift").read_text()
        self.minimum = re.search(r"\.macOS\(\.v(\d+)\)", package)[1] + ".0"

    def test_app_declares_the_package_minimum(self):
        with (SOURCE / "Info.plist").open("rb") as handle:
            self.assertEqual(plistlib.load(handle)["LSMinimumSystemVersion"], self.minimum)

    def test_build_tools_target_the_package_minimum(self):
        scripts = {path: re.findall(r"arm64-apple-macosx?([\d.]+)", path.read_text())
                   for path in (SOURCE / "Scripts").rglob("*.sh")}
        targets = {path.name: set(found) for path, found in scripts.items() if found}
        self.assertTrue(targets)
        self.assertEqual(targets, dict.fromkeys(targets, {self.minimum}))


if __name__ == "__main__":
    unittest.main()
