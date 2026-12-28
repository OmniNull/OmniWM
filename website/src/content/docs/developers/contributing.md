---
title: Contributing
description: Set up OmniWM Dev, build and verify changes, troubleshoot, and submit a pull request.
sidebar:
  order: 3
---

Bug fixes, documentation improvements, performance work, focused features, and thoughtful ideas are welcome. This guide covers building OmniWM and submitting a change. For larger changes, open an issue or discussion first so we can agree on direction.

Documentation-only contributions do not require building the app. For website changes, follow the [website development guide](/developers/website/).

## Quick Start

### 1. Install Xcode

Building OmniWM requires an **Apple Silicon Mac running macOS 27 or later**, **Xcode 27 or later** for the macOS SDK and signing tools, and the **Swift toolchain pinned in `.swift-version`**.

Install Xcode from [Apple Developer Downloads](https://developer.apple.com/download/all/), open it, and finish its first-launch setup. In **Xcode → Settings → Locations → Command Line Tools**, select Xcode 27 or later. The standalone Command Line Tools package is not a substitute for this Xcode installation.

Install [swiftly](https://www.swift.org/install/macos/) to manage the pinned Swift toolchain.

### 2. Fork, Clone, and Create a Branch

Click **Fork** on [the OmniWM repository](https://github.com/OmniNull/OmniWM), then clone your fork. Replace `YOUR-USERNAME` with your GitHub username:

```bash
git clone https://github.com/YOUR-USERNAME/OmniWM.git
cd OmniWM
git remote add upstream https://github.com/OmniNull/OmniWM.git
git fetch upstream
git switch -c my-change upstream/main
```

Use a descriptive branch name in place of `my-change`. Each contribution should start from `main` and focus on one problem.

From the repository directory, install and confirm the pinned toolchain:

```bash
swiftly install
swift --version
```

The result must report the Swift 6.6 development snapshot named in `.swift-version`.

### 3. Set Up Dependencies

```bash
make setup
```

Setup needs [Lix](https://lix.systems/install/) (or another Nix with flakes). It builds the repository's `flake.nix`: the pinned, prebuilt GhosttyKit is linked at `Frameworks/GhosttyKit.xcframework` and checked against its checksum, and the pinned SwiftFormat, SwiftLint, Python, Fish and Nushell are linked at `.cache/flake-tools`. **You do not need to compile GhosttyKit**, and no Homebrew installation is required.

`nix develop` opens a shell with the pinned tools on `PATH`. With [direnv](https://direnv.net) configured for your shell, run `direnv allow` to load the same environment whenever you enter the checkout. The shell also supplies the pinned tools to `make format-check`, `make lint` and the Git hook. Put checkout-specific environment variables such as `OMNIWM_RELEASE_APP` in an optional `.env.local` file using `NAME=value` syntax. Git ignores this file.

Run `make hooks` once to enable the pre-commit hook. If you work outside the Nix shell, `make setup-tools` installs the tools for the hook and the formatting and lint commands.

Tool versions and download checksums are recorded in [Scripts/dev-tools.env](https://github.com/OmniNull/OmniWM/blob/main/Scripts/dev-tools.env), which the flake reads; other packages are pinned by `flake.lock`. Ghostty's internal archive pin remains in [Scripts/build-metadata.env](https://github.com/OmniNull/OmniWM/blob/main/Scripts/build-metadata.env). Setup preserves an existing framework that does not match the pin and explains the mismatch instead of overwriting it. Setup does not launch OmniWM or change privacy permissions, login items, or CLI links.

### 4. Optionally Create a Signing Certificate

For repeated development, [create the local signing certificate below](#optional-signing-certificate). A stable signing identity helps macOS retain the Dev app's permissions across rebuilds. It needs no paid Apple Developer membership.

You can skip this and run Dev immediately. Without the certificate, the build uses ad-hoc signing and warns that you may need to grant permissions again after rebuilding.

### 5. Build and Run Dev

**To test without switching window managers, skip this step and go to [verification](#6-verify-and-open-a-pull-request).**

```bash
make run
```

This builds your checked-out code, packages and signs **OmniWM Dev.app**, installs it at `~/Applications/OmniWM Dev.app`, and opens it. It builds before quitting the running OmniWM copy; if that copy cannot quit, installation stops with an error. Your normal OmniWM app remains installed. Only one copy runs at a time.

On first launch, grant **Accessibility** and **Input Monitoring** to **OmniWM Dev** in the permissions window. **Screen Recording** is optional for capture-derived visuals such as Overview thumbnails. Dev has its own permissions, separate from your normal app. Follow any restart prompt after granting permissions, then return to the permissions window and click **Start OmniWM** or **Continue Without Screen Recording**.

Edit code in your preferred editor, then run `make run` again to rebuild. You can also launch the installed Dev app from Finder.

### 6. Verify and Open a Pull Request

After `make setup`, run these checks from the repository root on your everyday Mac.

```bash
make verify
make test-safe
```

`make verify` checks formatting, lint and the build. `make test-safe` runs the headless Swift tests for IPC and shell layout. It clears both desktop flags and uses its own build directory. SwiftPM can build the app during this step. It does not launch it.

With no opt-in, `swift test` includes only `OmniWMHeadlessTests`. Put new headless tests there. Use only Foundation, XCTest, OmniWMAutomation, OmniWMIPC and OmniWMShellCore. Keep tests that start processes, connect to a running app or use desktop services in the desktop suite.

**Run the full serial suite inside a disposable macOS VM with a logged-in desktop or on an isolated CI runner.** The desktop tests can show windows, take focus and register global shortcuts. Set up the checkout inside that environment first. Run this command there for runtime changes.

```bash
OMNIWM_ISOLATED_DESKTOP=1 make test-desktop
```

The flag confirms that you chose an isolated session. It does not create a VM or check where you run the command. Never save it in your shell profile or `.env.local`. Without an isolated session, use the PR checks and report that you did not run the serial suite. See [Verification](#verification) for additional checks.

Commit your change, push your branch to your fork, and open a draft pull request targeting **`OmniNull/OmniWM:main`**. Explain the problem, the resulting behavior, and what you verified. Say what you could not check and why.

If you open a PR as ready, GitHub Actions converts it to a draft shortly after you open it. When your changes are complete, click **Ready for review**.

Please pause pushes during review. Add requested fixes as new commits so reviewers can see what changed. Avoid force-pushing or rebasing while a review is in progress. If you need to keep working, convert the PR back to a draft and mark it ready again when you finish.

## Everyday Commands

| Command | Result |
| --- | --- |
| `make setup` | Check prerequisites and obtain the pinned dependencies. |
| `make doctor` | Diagnose tools, dependencies, signing, and app paths without changing them. |
| `make hooks` | Enable staged checks for whitespace errors, conflict markers, Swift formatting and lint, and stale IPC encoders. Unpublished pinned downloads produce a warning. |
| `make build` | Build the app without installing or launching it. |
| `make test-safe` | Run only the headless Swift tests. |
| `make run` | Build, sign, install, and switch to Dev; alias for `make dev-install`. |
| `make use-dev` | Switch to the installed Dev app without rebuilding. |
| `make use-release` | Switch back to the normal app at `/Applications/OmniWM.app`. |

If your normal app is elsewhere, set its path when switching:

```bash
OMNIWM_RELEASE_APP="$HOME/Applications/OmniWM.app" make use-release
```

The development commands do not install the normal release. If you need it, follow the [installation guide](/guides/install/).

## Separate Settings and State

The installed Dev app has the fixed identity `com.barut.OmniWM.dev`, which selects its own storage directories even when launched from Finder:

| Data | Normal app | Dev app |
| --- | --- | --- |
| Settings | `~/.config/omniwm/settings.luau` | `~/.config/omniwm-dev/settings.luau` |
| Saved state | `~/.local/state/omniwm/` | `~/.local/state/omniwm-dev/` |
| OmniWM diagnostics | `~/.local/state/omniwm/diagnostics/` | `~/.local/state/omniwm-dev/diagnostics/` |

On first installation, the helper copies your normal `settings.luau` into an independent Dev file. If it uses local helpers, copy those files into the matching locations in the Dev config yourself. Existing Dev settings are preserved, and later edits are never synchronized. If no normal settings file exists, Dev uses its defaults. Saved state and clipboard history start fresh; they are not copied.

Absolute `XDG_CONFIG_HOME` and `XDG_STATE_HOME` values replace the corresponding base directories, with `omniwm` or `omniwm-dev` appended. Relative values are ignored. These variables must be available to the app process: a variable set only in a Terminal session is not automatically available to a Finder launch.

Keep **Start at Login** disabled in Dev. The helper does not change login registration. Dev can still display normal release-update notifications; installing a stable update does not rebuild your development code. Use `make run` to rebuild Dev.

### Testing the CLI

Both copies use the same IPC socket, so an existing `omniwmctl` command talks to whichever copy is running. Enable IPC in that copy's settings when testing CLI commands.

To test the CLI built from your changes, invoke it directly:

```bash
"$HOME/Applications/OmniWM Dev.app/Contents/MacOS/omniwmctl" --help
```

Setup and switching do not change CLI links. Dev's **Install CLI** setting can create a link to its bundled CLI when no conflicting link exists; use the embedded path above to leave your normal CLI setup alone.

## Optional Signing Certificate

Create one certificate and reuse it for future builds:

1. Open **Keychain Access** using Spotlight and select the **login** keychain.
2. Choose **Keychain Access → Certificate Assistant → Create a Certificate**.
3. Set **Name** to `OmniWM Dev`, **Identity Type** to **Self Signed Root**, and **Certificate Type** to **Code Signing**.
4. Click **Create**, accept the self-signed certificate prompt, and click **Done**. Keep the certificate and its private key in your login keychain.
5. Double-click the certificate, expand **Trust**, and set **Code Signing** to **Always Trust**. Close the window and confirm the change if prompted.
6. Run `make doctor`, then rebuild with `make run`.

See Apple's [certificate creation guide](https://support.apple.com/guide/keychain-access/create-self-signed-certificates-kyca8916/mac) and [code-signing instructions](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html) for background. If macOS asks whether `codesign` may access this certificate's private key while building, allow that access.

To use an existing local code-signing identity with another name:

```bash
OMNIWM_SIGNING_IDENTITY="Your Certificate Name" make run
```

## Verification

Run `make format` to apply formatting and the required license headers. Run `make verify` afterward to check formatting, lint, and an arm64 debug build. The commands use the versions installed by `make setup`.

Every Swift source and test file starts with the two-line GPL-2.0 header enforced by SwiftFormat. Preserve that header. `Package.swift` keeps its `swift-tools-version` directive on line one. Keep contributions in Swift, and avoid additional source comments; use clear names and structure.

Use a focused regression test for changed behavior. Wait for the event or state transition the test needs. Avoid sleeps and fixed delays. For visible changes, describe what you tried by hand in the running app and what you observed.

Runtime changes require the [full serial suite](#6-verify-and-open-a-pull-request). For concurrency changes, also run `OMNIWM_ISOLATED_DESKTOP=1 make test-shards` in the isolated session. This runs several serial XCTest processes concurrently. Avoid `swift test --parallel` on your everyday Mac. It starts a process for each test and can leave behind CursorUIViewService windows that slow down window switching.

Use `make arc-audit` for `OmniWMShellCore` changes and `OMNIWM_ISOLATED_DESKTOP=1 make script-arc-audit` in the isolated session for script callback changes. The shell core audit fails on any retain, release or allocation in the workload it exercises.

Live tests need both `OMNIWM_ISOLATED_DESKTOP=1` and `OMNIWM_LIVE_CHECKS=1`. Run only the cases you need inside the isolated session.

Shell render speed benchmarks are opt-in because their production CPU-budget verdict depends on the machine and its load. Run them with the pinned toolchain:

```sh
ghostty_library_dir="$(./Scripts/ghostty-preflight.sh print-library-dir)" &&
  LIBRARY_PATH="$ghostty_library_dir${LIBRARY_PATH:+:$LIBRARY_PATH}" \
  OMNIWM_ISOLATED_DESKTOP=1 OMNIWM_LIVE_CHECKS=1 "${SWIFTLY_HOME_DIR:-$HOME/.swiftly}/bin/swift" test --arch arm64 --scratch-path .build/live --filter testRenderSpeed
```

The desktop suite keeps the corresponding functional assertions without a render CPU limit and still checks runaway-script containment. The app's production CPU budget is unchanged.

For changes to setup, packaging, development installation, or related tooling, also run `make test-dev-tools`. This runs the Python development-tooling tests and is included in CI's **Tooling** job.

For changes to `init.luau` commands, Luau definitions, guide recipes or OmniShell examples, run `make luau-check`. It checks the `init.luau` guide recipes in strict mode, verifies expected errors in `Tests/DevToolingTests/Fixtures/luau-check/rejected` and checks the packages in `website/public/examples/omnishell/` against the OmniShell definitions. `make setup-tools` builds the checker from the vendored Luau revision. CI's **Tooling** job and `make release-check` run it too.

CI also checks that the generated IPC wire encoders match their models. After changing IPC models, shared wire values in `OmniWMAutomation`, or the generator, run `python3 Scripts/generate_ipc_wire.py --check`. If it reports stale files, run `python3 Scripts/generate_ipc_wire.py`, review the generated diff, and rerun the check.

For website changes, follow the [website development guide](/developers/website/). From `website/`, run `npm ci`, `npm run reference:check`, `npm run check`, `npm test` and `npm run build`. Documentation-only changes need no app build or Swift tests.

### What runs on GitHub

**OmniWM CI** runs on pull requests and pushes to `main` or a branch ending in `-release`. Changes confined to `docs/`, `website/` and root Markdown files skip this workflow. On a first contribution from a fork, a maintainer may need to [approve the workflow run](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/approve-runs-from-forks). This is separate from reviewing the change.

**Website** runs on pull requests and pushes to `main` that touch `website/`, `Sources/OmniWM/Resources/omniwm.d.luau`, `.do/app.yaml` or `.github/workflows/website.yml`. It installs dependencies, checks the generated reference, type-checks the site and builds it. Run `npm test` locally for the demo and documentation tests.

In **OmniWM CI**, **Changes** selects the Swift test groups. **Tooling** checks pinned downloads, the flake, formatting, lint, generated IPC files, Luau examples and development tooling. **Verify** runs `make arc-audit` and builds the app. **Script ARC audit** checks script callbacks separately.

| Change | Swift test coverage |
| --- | --- |
| PR limited to Python files directly under `Scripts/`, files under `Tests/DevToolingTests/` and optional documentation | The Swift groups are skipped. The aggregate **Tests** check still runs and verifies the skip. |
| PR whose remaining changes after those exclusions are Swift files directly in `Tests/OmniWMHeadlessTests/`, `Tests/OmniWMTests/` or `Tests/OmniWMCatalogTests/` | **Tests (selected N)** runs the affected suites. The planner falls back to the full suite if it cannot safely determine coverage or selects more than half the suites. |
| Other PRs, pushes that trigger CI and manual runs | Four shards run the full suite on macOS 27. |

CI sets `OMNIWM_ISOLATED_DESKTOP=1`. When Swift tests are selected, **Verify** builds and uploads all three test bundles and separately compiles the opt-in live checks. The shards check that all three targets have tests before filtering. If the plan includes `CommandPaletteKeyboardLossTests`, `StatusMenuPanelTests` or `ShellSurfaceDesktopTests`, **Tests (unlocked desktop)** repeats eight focus-sensitive cases on a GitHub-hosted macOS 27 runner. A locked desktop or a missing pass fails that job. The aggregate **Tests** check requires **Changes**, **Verify**, **Script ARC audit** and all selected groups to pass.

#### Maintaining the test plan

- `Scripts/ci_test_plan.py` uses timings in `Scripts/ci-suite-seconds.json`. When shard times drift, run `gh run view <run-id> --log | python3 Scripts/ci_test_plan.py seconds`. This updates measured suites and preserves timings for suites the run did not reach.
- In the full plan, the last shard runs every suite the other shards did not select. Add suites that require Fish or Nushell to `SHELL_SUITES` so their shard installs both shells. See the [architecture notes](/developers/architecture/) for the reduced glass-rendering grid.
- **Cache dependencies** saves `.build/ci` on `main`. PRs only read that cache. `Scripts/restore-mtimes.py` restores source timestamps from Git and marks files changed since the cached commit for rebuilding. If Clang hits the precompiled-module write assertion after a restore, CI discards the restored Swift Build scratch directory and retries once.

### Trying a Style

A binary launched from the checkout’s `.build/` directory reads the local `styles/` folders. `make run` installs OmniWM Dev in `~/Applications/`, so it uses the regular catalog. In **Community**, install, update or replace the style, then choose **Use Style**. To publish your own style, follow the [style folder guide](https://github.com/OmniNull/OmniWM/tree/main/styles).

## Troubleshooting

Start with `make doctor` and the first error reported by the failing command.

- **Wrong Swift version:** from the repository directory, run `swiftly install` and check `swift --version` against `.swift-version`. Ensure swiftly's `bin` directory is on `PATH`. Use `make doctor` to check the Swift toolchain and selected Xcode installation separately.
- **Missing dependencies:** run `make setup`. If an existing GhosttyKit fails its checksum, move your custom framework aside before running setup again; the helper will not replace it for you.
- **Permissions requested again:** check the signing identity with `make doctor`, rebuild with the same valid certificate, and grant Dev's permissions again when prompted. Stable and Dev permissions are separate.
- **Switching stops because OmniWM is still running:** quit that copy from its menu, then retry. The helper does not force-kill it or install over a running copy.
- **Normal app not found:** install the release or supply `OMNIWM_RELEASE_APP` as shown above.

## Pull Request Expectations

- Start with a draft. Click **Ready for review** after your last planned push. During review, push only requested fixes or return the PR to draft first.
- Keep changes focused. Explain the current problem and why your approach solves it; refactors need a concrete reason.
- Separate manual observations from automated results. List any checks you could not run and why. Add screenshots, recordings, or CLI examples when useful.
- Update documentation when behavior, configuration, workflows, or interfaces change.
- Create your change branch from `main` and target `main`. There is no permanent `develop` branch.
- Contributor PRs are normally integrated with merge commits so their commit history and authorship remain intact. You do not need to squash or perfect your history before asking for review.

Reviewed development lands on `main`; published releases come from version tags. Merging a PR does not itself update users' installed apps. Work that merges to `main` outside a PR, such as a release branch, needs a name ending in `-release` so the same CI runs on every push to it.

### Releases

Releases use the **OmniWM release** workflow, dispatched from `main` in two runs: `prepare` with the version number, then `publish` with the prepare run ID and final release notes. Preparation requires BarutSRB's approval of the `release-signing` environment. Publication requires a separate BarutSRB approval of `release-publish`, after reviewing the exact artifact ID, release commit, asset checksums, and final notes in the validation job summary. The publish job downloads that same artifact by ID.

Each prepare run first resolves the newest commit on Ghostty's upstream `main` and builds that exact revision in a separate job with no Apple credentials and a read-only repository token. It uses the released Zig version declared by that Ghostty revision, verifies the official compiler download, and runs `zig build -Doptimize=ReleaseFast -Demit-macos-app=false -Dxcframework-target=native` on Apple Silicon. There is no scheduled update. The source revision, compiler, build arguments, and framework checksums are saved as provenance.

Preparation installs that framework on its disposable runner, runs `make verify` and both serial and parallel Swift tests against it, and includes its new source and binary pins in the release commit. An upstream build or compatibility failure stops preparation. Publication reuses the tested framework without checking upstream again. It restores the prepared ZIP before dependency setup, then verifies the public download before pushing the new pins to `main`. Ordinary `make setup` continues downloading the prebuilt framework for its checkout; contributors do not need Zig.

Both environments must allow only the `main` branch, list **BarutSRB** as their sole required reviewer, and disable administrator bypass. Leave **Prevent self-review** off so BarutSRB can also approve a personally dispatched run. The workflow checks this configuration before preparation and again before publication; missing or weakened protection stops the run. Repository administrators remain able to change environment settings, so administrator access must remain trusted.

Store these secrets in **Settings → Environments → release-signing** for stable releases and **canary-signing** for canary builds, with no repository-level duplicates:

- `APPLE_DEVELOPER_ID_CERT_P12_BASE64` and `APPLE_DEVELOPER_ID_CERT_PASSWORD`: the Developer ID certificate and its export password, produced with `base64 -i cert.p12 | pbcopy`.
- `APPLE_NOTARY_KEY_ID`, `APPLE_NOTARY_ISSUER_ID`, and `APPLE_NOTARY_KEY_P8`: the App Store Connect API key ID, issuer ID, and raw `.p8` contents (`pbcopy < AuthKey_XXXX.p8`). A normal trailing newline is accepted.

The `release-publish` environment contains no Apple secrets. Two optional repository variables override defaults: `OMNIWM_RELEASE_SIGNING_IDENTITY` (default `Developer ID Application: Oliver Nikolic (VF8LDJRGFM)`) and `OMNIWM_RELEASE_NOTARIZE_PROFILE` (default `OmniWM-Notarize`).

The prepare summary prints the `gh workflow run` command for publication because the web form cannot take multi-line notes. Download and launch the prepared app on a desktop before approving publication. Pass `skip_app_launch` only when the runner cannot launch the GUI; signature, notarization, and quarantine checks still run. Prepared artifacts expire after 30 days. If `main` moves before publication, prepare again. Retry an interrupted publish with the same prepare run and identical notes. Publication creates the tag and release before pushing `main`; a competing push or remote failure can still require manual recovery.

Local releases via `Scripts/omniwm_release.py` use your own keychain and notarization profile.

For canaries, configure **canary-signing** with no required reviewers and a selected-branches deployment policy allowing only `main`.

The daily **OmniWM canary** workflow skips a build when the checked-out commit is already contained in a stable or canary tag, or when only documentation changed since the newest ancestor tag. For this check, documentation means root-level `.md` files and everything under `docs/` or `website/`; Markdown elsewhere still counts as an app change. Documentation-only commits are also omitted from canary release notes. The manual `force` option bypasses both skip checks.

When a build is needed, the workflow checks the latest **OmniWM CI** push run for the commit it checked out from `main`. Documentation-only pushes don't start CI, so the search continues through documentation-only commits to the first app commit and stops at the first commit with a run. The workflow waits up to 120 minutes for an unfinished run. A missing, failed, cancelled or timed-out run blocks the build.

The macOS job checks out the same commit and verifies CI again before setting up dependencies or importing Apple credentials. Both **Verify** and **Tests** must pass. The manual `force` option cannot bypass CI.

### Maintainer CI Rollout

The **Main branch protection** ruleset blocks branch deletion and force-pushes. Keep those protections and do not grant GitHub Actions an **Always** bypass. The release workflow uses a normal fast-forward push and rejects additional blocking rules before publication, even when its token could bypass them. Required checks or pull-request-only updates need a release flow that publishes an already-reviewed version commit; do not bypass those rules to keep the current flow working.

See [What runs on GitHub](#what-runs-on-github) for the paths and events that trigger **OmniWM CI** and **Website**.

GitHub Actions schedules both workflows on Blacksmith. Mac jobs use 12-vCPU macOS 27 runners. The unlocked desktop check runs on GitHub's `xcode-27` runner instead, because Blacksmith's macOS 27 desktop stays locked. Linux jobs use 4-vCPU Ubuntu 26.04 runners. To run these workflows in your own fork, configure Blacksmith there or change the runner labels in your fork.

The **Main approval with BarutSRB-only bypass** and **Owner or three maintainers on other branches** rulesets require pull request approval. The **CI approval** status check has been removed from both rulesets.

For an open, mergeable PR, use **Actions → OmniWM CI → Run workflow** and enter its PR number. All test groups run against the same resolved merge commit. Updating the PR branch triggers its normal PR checks.

## Trace Files

Include a trace file when useful, especially for bug reports. Open **Settings → Troubleshooting**, click **Start Recording**, reproduce the bug, then click **Stop & Save Recording** and attach the saved `.log` file.

Before attaching a diagnostic, review it: the file can contain OmniWM settings, application and window titles, and title-based App Rule matchers.

With IPC enabled, captures can also be scripted using the CLI: `capture start trace`, `capture stop`, and `capture status`.

If you are unsure about something, open an issue or ask in your pull request. Questions and early feedback are welcome.
