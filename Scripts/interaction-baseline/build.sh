#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
tool="$root/Scripts/interaction-baseline"
swiftly_bin="${SWIFTLY_HOME_DIR:-$HOME/.swiftly}/bin"
scratch="${OMNIWM_INTERACTION_BASELINE_SCRATCH:-$root/.build/interaction-baseline}"
products="$scratch/products/out/Products/Release"
bin="$scratch/bin"
fixture=interaction-baseline-fixture
swiftc_flags=(-O -whole-module-optimization -swift-version 6 -warnings-as-errors
    -target arm64-apple-macos26.0 -module-cache-path "$scratch/module-cache")
cd "$root"

export LIBRARY_PATH="$(./Scripts/ghostty-preflight.sh print-library-dir)${LIBRARY_PATH:+:$LIBRARY_PATH}"
"$swiftly_bin/swift" build -c release --arch arm64 --scratch-path "$scratch/products"
for product in OmniWM omniwmctl libOmniWMNowPlaying.dylib OmniWMIPC.o OmniWMAutomation.o; do
    [[ -e "$products/$product" ]] || { echo "missing $products/$product" >&2; exit 1; }
done

mkdir -p "$bin"
"$swiftly_bin/swiftc" "${swiftc_flags[@]}" -I "$products" \
    "$tool"/Driver/*.swift "$products/OmniWMIPC.o" "$products/OmniWMAutomation.o" \
    -o "$bin/interaction-baseline"
"$swiftly_bin/swiftc" "${swiftc_flags[@]}" -parse-as-library "$tool"/Fixture/*.swift -o "$bin/$fixture"

for name in A B; do
    app="$bin/BaselineFixture$name.app"
    plist="$app/Contents/Info.plist"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS"
    cp "$bin/$fixture" "$app/Contents/MacOS/$fixture"
    plutil -create xml1 "$plist"
    plutil -insert CFBundleIdentifier -string "com.omniwm.interaction-baseline.fixture-$(tr AB ab <<<"$name")" "$plist"
    plutil -insert CFBundleName -string "Baseline Fixture $name" "$plist"
    plutil -insert CFBundleDisplayName -string "Baseline Fixture $name" "$plist"
    plutil -insert CFBundleExecutable -string "$fixture" "$plist"
    plutil -insert CFBundlePackageType -string APPL "$plist"
    plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$plist"
    plutil -insert CFBundleVersion -string 1 "$plist"
    plutil -insert CFBundleShortVersionString -string 1.0 "$plist"
done

python3 - "$bin/build-info.json" "$root" "$("$swiftly_bin/swift" --version 2>&1 | head -n 1)" <<'PY'
import json
import subprocess
import sys
from datetime import datetime, timezone

output, root, toolchain = sys.argv[1:]


def git(*arguments):
    return subprocess.run(["git", "-C", root, *arguments], capture_output=True, text=True, check=True).stdout.strip()


with open(output, "w", encoding="utf-8") as target:
    json.dump({
        "revision": git("rev-parse", "HEAD"),
        "product_sources_modified": git(
            "status", "--porcelain", "--", "Sources", "Package.swift", "Package.resolved", "Frameworks").splitlines(),
        "toolchain": toolchain,
        "built_at": datetime.now(timezone.utc).isoformat(),
    }, target, indent=2, sort_keys=True)
PY

"$bin/interaction-baseline" check-encoding --ctl "$products/omniwmctl"
echo "built $bin/interaction-baseline and the fixture bundles BaselineFixtureA.app and BaselineFixtureB.app"
