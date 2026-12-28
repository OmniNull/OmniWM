"""Plan which Swift test groups a CI run needs.

Reads the changed paths on stdin and prints GITHUB_OUTPUT lines. Pull requests
that change no app files skip the suite, pull requests that only change Swift
test files run the suites those files reach, everything else runs the full
suite split into parallel shards packed by ci-suite-seconds.json. The last
shard skips what the others filter, so every suite runs somewhere.
"""

import json
import math
import re
import sys
from itertools import groupby
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEST_TARGETS = ("OmniWMTests", "OmniWMCatalogTests", "OmniWMHeadlessTests")
SHARDS = 4
UNLOCKED_GROUP = "unlocked desktop"
UNLOCKED_TESTS = (
    "OmniWMTests.CommandPaletteKeyboardLossTests/testAKeyboardLossFromBeforeAPromptEndedLeavesThePaletteOpen",
    "OmniWMTests.CommandPaletteKeyboardLossTests/testAKeyboardLossFromBeforeItOpenedLeavesThePaletteOpen",
    "OmniWMTests.CommandPaletteKeyboardLossTests/testAKeyboardLossWhileItIsOpenClosesThePalette",
    "OmniWMTests.ShellSurfaceDesktopTests/testHiddenMenuDesktopActionsReachItsOwnPopoutAndStore",
    "OmniWMTests.StatusMenuPanelTests/testHardwareArrowKeyMovesMenuFocus",
    "OmniWMTests.StatusMenuPanelTests/testPointerFocusSwitchesLevelsWithoutMovingKeyStatus",
    "OmniWMTests.StatusMenuPanelTests/testArrowKeysMoveTheKeyboardBetweenLevelsOfTheKeyPanel",
    "OmniWMTests.StatusMenuPanelTests/testEscapeFromAClickedSubmenuRestoresFocusOnlyWhenKey",
)
SHELL_SUITES = {
    "OmniWMTests.CLICompletionSelectorTests", "OmniWMTests.CLICompletionTemplateTests",
    "OmniWMTests.LauncherExecutionTests", "OmniWMTests.LauncherTerminalLiveTests",
    "OmniWMTests.NuCompletionTests", "OmniWMTests.WorkspaceMoveIPCContractTests",
}
SECONDS = json.loads((ROOT / "Scripts/ci-suite-seconds.json").read_text())
DEFAULT_SECONDS = 0.1
DECLARATION = re.compile(r"^[ \t]*(?:@\w+[ \t]+)*((?:(?:public|package|internal|open|private|fileprivate|final|nonisolated)[ \t]+)*)"
                         r"(class|struct|enum|protocol|actor|extension)[ \t]+([A-Z]\w*)(?:[ \t]*:[ \t]*(\w+))?",
                         re.MULTILINE)
TOP_LEVEL = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?[ \t]+)*((?:\w+[ \t]+)*)(?:\w+\(set\)[ \t]+)?(?:func|var|let)[ \t]", re.MULTILINE)
IDENTIFIER = re.compile(r"\b[A-Z]\w+\b")
LIVE = re.compile(r"^#if OMNIWM_LIVE_CHECKS\b", re.MULTILINE)
SUITE_END = re.compile(r"Test Suite '(\w+)' (?:passed|failed) at")
EXECUTED = re.compile(r"Executed \d+ tests?, .* in ([\d.]+) \(")


def needs_tests(path):
    if path.startswith(("docs/", "website/", "Tests/DevToolingTests/")):
        return False
    if path.startswith("Scripts/") and path.count("/") == 1 and path.endswith(".py"):
        return False
    return not ("/" not in path and path.endswith(".md"))


def scan(root, target):
    files = {path.relative_to(root).as_posix(): path.read_text(encoding="utf-8", errors="ignore")
             for path in (root / "Tests" / target).glob("*.swift")}
    declared = {name: list(DECLARATION.finditer(text)) for name, text in files.items()}
    parents = {m[3]: m[4] for found in declared.values() for m in found if m[4] and m[2] != "extension"}
    return files, declared, parents


def is_case(name, parents):
    seen = set()
    while name in parents and name not in seen:
        seen.add(name)
        name = parents[name]
    return name == "XCTestCase"


def test_cases(root=ROOT):
    cases = []
    for target in TEST_TARGETS:
        _, _, parents = scan(root, target)
        cases.extend(f"{target}.{name}" for name in parents if is_case(name, parents))
    return sorted(cases)


def reached_suites(changed, root, target):
    files, declared, parents = scan(root, target)
    types = {m[3] for found in declared.values() for m in found if m[2] != "extension"}

    def opaque(path):
        return (LIVE.search(files[path]) is not None
                or any("private" not in m[1] for m in TOP_LEVEL.finditer(files[path]))
                or any(m[2] == "extension" and m[3] not in types and "private" not in m[1] for m in declared[path]))

    users = {}
    for name, text in files.items():
        for identifier in set(IDENTIFIER.findall(text)):
            users.setdefault(identifier, []).append(name)

    pending = list(changed)
    reached = set()
    names = set()
    shared = set()
    while pending:
        path = pending.pop()
        if path in reached:
            continue
        if path not in files or not declared[path] or opaque(path):
            return None
        reached.add(path)
        for match in declared[path]:
            name = match[3]
            names.add(name)
            if "private" not in match[1] and name not in shared:
                shared.add(name)
                pending += users.get(name, [])
    return [f"{target}.{name}" for name in names if is_case(name, parents)]


def seconds(name, recorded=None):
    suite = name.rsplit(".", 1)[-1]
    if recorded is not None and suite in recorded:
        return recorded[suite]
    return SECONDS.get(suite, DEFAULT_SECONDS)


def shard(names, count):
    units = [[name] for name in names if name not in SHELL_SUITES]
    shells = sorted(set(names) & SHELL_SUITES)
    if shells:
        units.append(shells)
    bins = [[] for _ in range(count)]
    load = [0.0] * count
    for unit in sorted(units, key=lambda unit: (-sum(map(seconds, unit)), unit)):
        lightest = load.index(min(load))
        bins[lightest] += unit
        load[lightest] += sum(map(seconds, unit))
    return [sorted(group) for group in bins if group]


def group(name, flag, names, runs):
    return {"name": name, "flag": flag, "pattern": pattern(names), "shells": not SHELL_SUITES.isdisjoint(runs)}


def pattern(names):
    groups = groupby(sorted(names), key=lambda name: name.rsplit(".", 1)[0])
    return "|".join(re.escape(target) + r"\.(" + "|".join(name.rsplit(".", 1)[1] for name in suites) + ")/"
                    for target, suites in groups)


def full(root=ROOT):
    groups = shard(test_cases(root), SHARDS)
    filtered = [group(f"shard {index}", "--filter", members, members) for index, members in enumerate(groups[:-1], 1)]
    skipped = sorted(name for members in groups[:-1] for name in members)
    return filtered + [group(f"shard {len(groups)}", "--skip", skipped, groups[-1])]


def selected(names, cases):
    budget = sum(map(seconds, cases)) / SHARDS
    count = max(1, min(SHARDS, math.ceil(sum(map(seconds, names)) / budget)))
    return [group(f"selected {index}", "--filter", members, members) for index, members in enumerate(shard(names, count), 1)]


def plan(paths, event, root=ROOT):
    paths = [path for path in paths if path]
    if event != "pull_request":
        return full(root)
    app = [path for path in paths if needs_tests(path)]
    if not app:
        return []
    changed = {}
    for path in app:
        parts = Path(path).parts
        if len(parts) != 3 or parts[0] != "Tests" or parts[1] not in TEST_TARGETS or not path.endswith(".swift"):
            return full(root)
        changed.setdefault(parts[1], []).append(path)
    names = []
    for target, files in changed.items():
        suites = reached_suites(files, root, target)
        if suites is None:
            return full(root)
        names.extend(suites)
    cases = test_cases(root)
    if not names or len(names) * 2 > len(cases):
        return full(root)
    return selected(names, cases)


def with_unlocked_desktop(groups):
    if not any(group["flag"] == "--skip" or any(re.search(group["pattern"], case) for case in UNLOCKED_TESTS)
               for group in groups):
        return groups
    exact = "^(" + "|".join(map(re.escape, UNLOCKED_TESTS)) + ")$"
    return [*groups, {"name": UNLOCKED_GROUP, "flag": "--filter", "pattern": exact,
                      "shells": False, "unlocked": True}]


def verify_headless(package):
    headless = "OmniWMHeadlessTests"
    targets = {t["name"]: t for t in package["targets"]}
    if {name for name, t in targets.items() if t["type"] == "test"} != {headless}:
        raise SystemExit(f"Default Swift tests must contain only {headless}.")
    modules = {"OmniWMAutomation", "OmniWMIPC", "OmniWMShellCore"}
    for name in sorted(modules | {headless}):
        for dependency in targets[name]["dependencies"]:
            local = dependency.get("byName") or dependency.get("target")
            if not local or local[0] not in modules:
                raise SystemExit(f"Unexpected headless dependency for {name}: {dependency}")


def verify_targets(listing):
    found = {line.partition(".")[0] for line in listing.splitlines() if "/" in line}
    missing = set(TEST_TARGETS) - found
    if missing:
        raise SystemExit("Missing test targets: " + ", ".join(sorted(missing)))


def verify_unlocked(log):
    locked = re.findall(r"Hidden menu Flex delivery, desktop locked=(\w+)", log)
    key = re.findall(r"Status menu reentry after Escape, session allows key window=(\w+)", log)
    if locked != ["false"] or key != ["true"]:
        raise SystemExit("The runner did not confirm an unlocked desktop for both menu and widget tests.")
    passes = re.findall(r"Test Case '-\[([^ ]+) ([^\]]+)\]' passed \(", log)
    if sorted(f"{suite}/{test}" for suite, test in passes) != sorted(UNLOCKED_TESTS):
        raise SystemExit("The unlocked desktop run did not pass exactly the required test cases.")


def measured_seconds(log):
    measured = {}
    suite = None
    for line in log.splitlines():
        if line.startswith(f"Tests ({UNLOCKED_GROUP})\t"):
            continue
        if match := SUITE_END.search(line):
            suite = match[1]
        elif suite and (match := EXECUTED.search(line)):
            measured[suite] = round(float(match[1]), 1)
            suite = None
    return measured


def refreshed(existing, log):
    merged = {**existing, **measured_seconds(log)}
    return {suite: value for suite, value in sorted(merged.items()) if value >= 0.5}


def main():
    if sys.argv[1:] == ["verify-headless"]:
        verify_headless(json.load(sys.stdin))
        return
    if sys.argv[1:] == ["verify-targets"]:
        verify_targets(sys.stdin.read())
        return
    if sys.argv[1:] == ["verify-unlocked"]:
        verify_unlocked(sys.stdin.read())
        return
    if sys.argv[1:] == ["seconds"]:
        path = ROOT / "Scripts/ci-suite-seconds.json"
        staged = path.with_suffix(".tmp")
        staged.write_text(json.dumps(refreshed(SECONDS, sys.stdin.read()), indent=2) + "\n")
        staged.replace(path)
        return
    groups = plan(sys.stdin.read().splitlines(), sys.argv[1] if len(sys.argv) > 1 else "pull_request")
    groups = with_unlocked_desktop(groups)
    print(f"tests={'true' if groups else 'false'}")
    print(f"matrix={json.dumps({'include': groups or full()})}")


if __name__ == "__main__":
    main()
