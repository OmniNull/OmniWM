.PHONY: setup setup-tools doctor format format-check lint lint-fix build run dev-install use-dev use-release test-dev-tools test-shards energy-profile arc-audit script-arc-audit test-skylight-live release-check verify check check-tool-versions check-swiftformat-version check-swiftlint-version check-pins luau-check hooks

include Scripts/dev-tools.env

.PHONY: test-safe test-desktop require-isolated-desktop

NIX_BUILD := nix --extra-experimental-features "nix-command flakes" build
GHOSTTYKIT := Frameworks/GhosttyKit.xcframework
DEV_TOOLS := $(if $(OMNIWM_DEV_TOOLS),$(OMNIWM_DEV_TOOLS),$(CURDIR)/.cache/flake-tools)
SWIFTFORMAT := $(DEV_TOOLS)/bin/swiftformat
SWIFTLINT := $(DEV_TOOLS)/bin/swiftlint
LUAU_CHECK := $(DEV_TOOLS)/bin/luau-check
SWIFT_WITH_GHOSTTY = LIBRARY_PATH="$$(./Scripts/ghostty-preflight.sh print-library-dir)$${LIBRARY_PATH:+:$$LIBRARY_PATH}"
SWIFT := $(or $(SWIFTLY_HOME_DIR),$(HOME)/.swiftly)/bin/swift

setup: setup-tools
	@if [ -e "$(GHOSTTYKIT)" ] && ! readlink "$(GHOSTTYKIT)" | grep -q '^/nix/store/'; then \
		./Scripts/ghostty-preflight.sh verify || { echo "error: $(GHOSTTYKIT) does not match this checkout. It was preserved; move it aside before make setup." >&2; exit 1; }; \
	else \
		mkdir -p Frameworks && $(NIX_BUILD) .#ghosttykit -o "$(GHOSTTYKIT)"; \
	fi
	./Scripts/ghostty-preflight.sh verify

setup-tools:
	$(NIX_BUILD) .#default -o .cache/flake-tools

doctor:
	./Scripts/doctor.sh

check-pins:
	python3 Scripts/check-pinned-downloads.py

luau-check:
	python3 Scripts/luau_check.py "$(LUAU_CHECK)"

hooks:
	git config core.hooksPath .githooks

check-swiftformat-version:
	@actual="$$("$(SWIFTFORMAT)" --version 2>/dev/null || true)"; if [ "$$actual" != "$(SWIFTFORMAT_VERSION)" ]; then echo "error: SwiftFormat $(SWIFTFORMAT_VERSION) required; found $${actual:-missing}" >&2; exit 1; fi

check-swiftlint-version:
	@actual="$$("$(SWIFTLINT)" version 2>/dev/null || true)"; if [ "$$actual" != "$(SWIFTLINT_VERSION)" ]; then echo "error: SwiftLint $(SWIFTLINT_VERSION) required; found $${actual:-missing}" >&2; exit 1; fi

check-tool-versions: check-swiftformat-version check-swiftlint-version

format: check-swiftformat-version
	"$(SWIFTFORMAT)" .

format-check: check-swiftformat-version
	"$(SWIFTFORMAT)" --lint .

lint: check-swiftlint-version
	"$(SWIFTLINT)" lint

lint-fix: check-tool-versions
	"$(SWIFTFORMAT)" .
	"$(SWIFTLINT)" lint --fix || true
	"$(SWIFTFORMAT)" .
	"$(SWIFTLINT)" lint

build:
	./Scripts/ghostty-preflight.sh verify
	$(SWIFT_WITH_GHOSTTY) "$(SWIFT)" build --arch arm64

run: dev-install

dev-install:
	./Scripts/omniwm-dev.sh install

use-dev:
	./Scripts/omniwm-dev.sh use dev

use-release:
	./Scripts/omniwm-dev.sh use release

test-dev-tools:
	python3 -m unittest discover -s Tests/DevToolingTests
	python3 -m unittest discover -s Tests/KittyControlTests

test-safe:
	$(SWIFT_WITH_GHOSTTY) env -u OMNIWM_ISOLATED_DESKTOP -u OMNIWM_LIVE_CHECKS \
		"$(SWIFT)" test --arch arm64 --scratch-path .build/headless --filter '^OmniWMHeadlessTests\.'

require-isolated-desktop:
	@test "$$OMNIWM_ISOLATED_DESKTOP" = 1 || { echo "Use a disposable macOS VM or CI runner with OMNIWM_ISOLATED_DESKTOP=1." >&2; exit 1; }

test-desktop: require-isolated-desktop
	PATH="$(DEV_TOOLS)/bin:$$PATH" $(SWIFT_WITH_GHOSTTY) env -u OMNIWM_LIVE_CHECKS \
		"$(SWIFT)" test --arch arm64 --scratch-path .build/desktop

test-shards: require-isolated-desktop
	PATH="$(DEV_TOOLS)/bin:$$PATH" $(SWIFT_WITH_GHOSTTY) env -u OMNIWM_LIVE_CHECKS \
		python3 Scripts/test_shards.py --swift "$(SWIFT)"$(if $(SHARDS), --shards $(SHARDS))

energy-profile:
	./Scripts/energy-profile.sh

arc-audit:
	./Scripts/arc-audit.sh

script-arc-audit:
	./Scripts/script-arc-audit.sh

test-skylight-live: require-isolated-desktop
	$(SWIFT_WITH_GHOSTTY) OMNIWM_LIVE_CHECKS=1 "$(SWIFT)" test --arch arm64 --scratch-path .build/live \
		--filter SkyLightNativeSpaceInventoryLiveTests/testLiveTransactionMoveIsObservedThroughWindowServerBounds

release-check: luau-check

verify: format-check lint build

check: verify
