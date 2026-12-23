---
title: Installation
description: Install OmniWM with Homebrew, Nix, or a GitHub release, grant the required permissions, and keep it updated.
sidebar:
  order: 2
---

## Requirements

- Builds from `main`, including new Canary builds, require macOS 27.0 or later on Apple Silicon.
- The published [v0.9.6 release](https://github.com/OmniNull/OmniWM/releases/tag/v0.9.6) requires macOS 26.0 or later on Apple Silicon.
- Accessibility and Input Monitoring permissions (required at launch)
- Screen Recording permission for Overview thumbnails, rendered wallpaper previews, drag previews, and captured Hidden Bar glyphs (optional)
- Full Disk Access permission for Hidden Bar concealment and the OmniShell Notifications widget (optional); notification replies and dismissal also use Accessibility
- `Displays have separate Spaces` **ON** (the macOS default; OmniWM pauses window management until it is enabled)

## Homebrew

OmniWM is in the official Homebrew cask repository:

```bash
brew install --cask omniwm
```

This installs `OmniWM.app` and puts `omniwmctl` on your `PATH`. Then finish with the [first-launch setup](#first-launch-setup) below.

### Upgrading

Quit OmniWM first, then run `brew upgrade omniwm` and relaunch it. Homebrew replaces the app bundle underneath a running OmniWM.

**Moving to Luau settings.** Starting with v0.9.0, OmniWM converts `~/.config/omniwm/settings.toml` to `settings.luau` and the OmniShell file `shell/shell.toml` to `shell/shell.luau` on first launch, unless the corresponding Luau file already exists. Your TOML files stay on disk. A notice lists anything that didn't carry over, such as retired settings. If a file can't be converted, OmniWM uses defaults for that launch without saving them and tries again at the next launch. Update earlier installed styles in **Community** to get their Luau version. The notice names custom styles, themes and widgets that need manual conversion.

### Migrating from the project tap

The project's Homebrew tap ended with v0.6.7. To migrate a tap installation to the official cask, quit OmniWM and run these commands in order.

```bash
brew update
brew upgrade omniwm
brew untap BarutSRB/tap
```

`brew update` has to come first: it fetches the retired tap's redirect to the official cask and moves your install over. Untapping before that would offer to uninstall OmniWM. `brew reinstall --cask homebrew/cask/omniwm` is optional and only switches the install record to the official cask right away.

## Nix

OmniWM is packaged in [nixpkgs](https://github.com/NixOS/nixpkgs/blob/master/pkgs/by-name/om/omniwm/package.nix), maintained by iamppborah, mmfallacy and samiser, and Home Manager ships an official [`programs.omniwm` module](https://github.com/nix-community/home-manager/blob/master/modules/programs/omniwm.nix), maintained by DavSanchez. The package installs the signed release artifact with `bsdtar`, so the Developer ID signature stays valid, and exposes `OmniWM` and `omniwmctl` on `PATH`.

The [nixpkgs package](https://github.com/NixOS/nixpkgs/blob/release-26.11/pkgs/by-name/om/omniwm/package.nix) and [Home Manager module](https://github.com/nix-community/home-manager/blob/release-26.11/modules/programs/omniwm.nix) are both available on the stable 26.11 branches. The OmniWM version follows your nixpkgs channel or flake input and may trail the GitHub release.

Install the package directly:

```bash
nix profile install nixpkgs#omniwm
```

With nix-darwin or Home Manager, add `pkgs.omniwm` to `environment.systemPackages` or `home.packages`.

With Home Manager, enable the package and agent using `programs.omniwm.enable`. The package in nixpkgs 26.11 is OmniWM v0.8.0, which reads `omniwm/settings.toml` under `$XDG_CONFIG_HOME`. Set `programs.omniwm.settings` to a TOML file or a Nix attribute set to generate that file.

For OmniWM v0.9.0 or later, use a nixpkgs input that packages that version. Leave `programs.omniwm.settings` unset and supply the Luau file directly.

```nix
programs.omniwm.enable = true;
xdg.configFile."omniwm/settings.luau".source = ./omniwm-settings.luau;
```

Edit the tracked file and run `home-manager switch` to apply changes. A file linked to the read-only Nix store can be read by OmniWM, but the Settings window cannot save edits there. Keep a writable config file if you want to use the window for editing.

Home Manager enables a launchd agent with KeepAlive by default. To launch and quit OmniWM manually instead, set `programs.omniwm.launchd.enable = false`.

After either installation, finish with the [first-launch setup](#first-launch-setup) below.

## GitHub Releases

1. On macOS 26, download `OmniWM-v0.9.6.zip` from the [v0.9.6 release](https://github.com/OmniNull/OmniWM/releases/tag/v0.9.6). On macOS 27 or later, download the OmniWM app ZIP from the [latest release](https://github.com/OmniNull/OmniWM/releases/latest). New archives end in `-macos.zip`.
2. Extract the ZIP. For a new installation, move `OmniWM.app` to `/Applications`. For an update, [verify the download](#verify-a-manual-update) and replace the existing copy in its current location.
3. Continue with the first-launch setup.

### Verify a manual update

Keep your installed copy in place. Open the folder containing the newly extracted `OmniWM.app` in Terminal. Set `installed` below to the full path of the copy you want to update. For a per-user installation, use `installed="$HOME/Applications/OmniWM.app"`.

Run these commands in zsh to check the download against that copy's signing requirement and verify notarization. The check prints the signed release version or Canary tag only if your Mac meets the download's minimum macOS version.

```zsh
installed=/Applications/OmniWM.app
requirement=$(codesign -d -r- "$installed" | sed -n 's/^designated => //p')
plist=./OmniWM.app/Contents/Info.plist
test -n "$requirement" &&
  codesign --verify --deep --strict -R="($requirement) and notarized" ./OmniWM.app &&
  minimum=$(plutil -extract LSMinimumSystemVersion raw -expect string -o - "$plist") &&
  current=$(sw_vers -productVersion) &&
  printf 'Minimum macOS: %s; installed: %s\n' "$minimum" "$current" &&
  autoload -Uz is-at-least &&
  is-at-least "$minimum" "$current" &&
  (plutil -extract OMNIWMCanaryTag raw -o - "$plist" 2>/dev/null ||
   plutil -extract CFBundleShortVersionString raw -o - "$plist")
```

If the check fails or the version differs from the release you chose, keep your installed copy. Ignore the leading `v` on stable release tags. For Canary, match the entire `canary-…` tag. Once the checks pass and the version matches, quit OmniWM and replace only the copy at `$installed` with the verified `OmniWM.app`.

## First-launch setup

1. In **System Settings > Desktop & Dock > Mission Control**, turn **ON** `Displays have separate Spaces`.
2. Log out of macOS and log back in for that change to take effect, unless you had it on already.
3. Launch OmniWM and grant **Accessibility** and **Input Monitoring** when prompted. Both are required at launch.
4. Optionally grant **Screen Recording** for capture-derived visuals: Overview thumbnails, rendered wallpaper previews, drag previews, and captured Hidden Bar glyphs.
5. Return to OmniWM’s permissions window and click **Start OmniWM** or **Continue Without Screen Recording**. If a required permission still appears missing, click **Check Again**.

:::note
An optional **System Hyper Trigger** (acting as the `Hyper` chord while a key or mouse button is held) also needs the Input Monitoring permission. See [Keyboard Shortcuts](/guides/keyboard-shortcuts/).
:::

## Canary builds

New Canary builds require **macOS 27 or later**. On macOS 26, use [v0.9.6](https://github.com/OmniNull/OmniWM/releases/tag/v0.9.6) and follow the [GitHub Releases instructions](#github-releases).

Stable releases are recommended for everyday use. Canary builds let you try recent changes and help test fixes before the next release. Daily scheduled runs publish a build only when the checked-out `main` commit, or the app commit beneath any documentation-only commits on top, passes CI and includes app changes since the newest stable or canary tag in its history; documentation-only changes do not trigger a new build. Builds are signed and notarized, but may contain regressions.

To try one with a Homebrew or GitHub Releases install:

1. Back up your OmniWM config folder, normally `~/.config/omniwm/`.
2. Quit OmniWM, then download the newest [canary build](https://github.com/OmniNull/OmniWM/releases?q=canary). Extract the ZIP and [verify the update](#verify-a-manual-update). If the checks pass and the Canary tag matches, replace only the copy at the `installed` path you used for verification.
3. Relaunch OmniWM. For a build using Luau settings, follow the [upgrade note](#upgrading) above.

Canary builds check only for newer published Canary releases. Stable builds continue to check only stable releases. Use `Install and Relaunch` in the update popup, download from the release page, or use `brew upgrade --cask omniwm@canary` if you installed that Homebrew cask and its new version is available. Older Canary builds need one manual update to gain Canary update checks.

To return to stable, quit OmniWM. If you installed `omniwm@canary`, run `brew uninstall --cask omniwm@canary` followed by `brew install --cask omniwm`. For an existing `omniwm` Homebrew install, run `brew reinstall --cask omniwm`. For a direct download, follow the [GitHub Releases instructions](#github-releases) for your macOS version. If stable cannot read settings saved by a canary, quit OmniWM and restore your copy. When reporting a canary bug, include its release link.

## Updates

OmniWM checks for updates by default:

- On launch, OmniWM polls the latest GitHub release at most once per day. If GitHub is limiting requests from your network, OmniWM checks again on the next launch. A manual check shows when the limit resets.
- OmniWM never installs anything on its own. `Install and Relaunch` downloads the release's app ZIP from GitHub and verifies its SHA-256 digest, OmniWM version, Developer ID signature and notarization. In builds that require macOS 27, the updater also checks the new app's minimum macOS version before replacing the installed copy. If you cancel the quit, the new version starts on the next launch. The button is available only when the updater recognizes the app ZIP and can write to the installed bundle.
- To move from an older build to a build that requires macOS 27, use **Open Release Page** to download the first update and [verify it](#verify-a-manual-update) before replacing the installed copy. On macOS 26, use the published v0.9.6 release.
- The update popup shows release notes and lets you install the update (when available), open the release page, or copy the Homebrew command for your channel.
- `Skip This Version` stops automatic reminders for that release. You can still check for it manually.
- You can control this from **Settings > General > Updates** or trigger a manual check from the status bar menu with `Check for Updates...`.

Choose `Not Now`, press Escape, or close the popup to dismiss it until the next check. The `Copy Command` button now sits beside the Homebrew command.
