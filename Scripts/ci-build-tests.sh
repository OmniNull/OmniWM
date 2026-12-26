#!/bin/bash

set -euo pipefail
cd "$(dirname "$0")/.."

scratch=.build/ci
library_dir="$(./Scripts/ghostty-preflight.sh print-library-dir)"
export LIBRARY_PATH="$library_dir${LIBRARY_PATH:+:$LIBRARY_PATH}"
if [[ $# -eq 0 ]]; then
    set -- --arch arm64
fi
build=(swift build --build-tests --build-system swiftbuild "$@" --scratch-path "$scratch"
    -Xswiftc -Xcc -Xswiftc "-fmodule-map-file=$library_dir/Headers/module.modulemap")

if [[ -z "${CACHED_BUILD_KEY:-}" ]]; then
    exec "${build[@]}"
fi

log="$(mktemp)"
trap 'rm -f "$log"' EXIT
if "${build[@]}" 2>&1 | tee "$log"; then
    exit 0
else
    status=$?
fi

if ! grep -Eq 'Assertion failed: .*Wrote the same PCM with different contents.*InProcessModuleCache\.cpp' "$log"; then
    exit "$status"
fi

echo "::warning::Clang aborted while scanning modules with a restored cache. Rebuilding from an empty Swift Build scratch directory."
rm -rf -- "$scratch"
"${build[@]}"
