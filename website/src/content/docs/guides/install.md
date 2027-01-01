---
title: Installation
description: Install OmniWM with Homebrew, Nix, or a GitHub release, set up window control, and keep it updated.
sidebar:
  order: 2
---

## Requirements

- macOS 27 or later on Apple Silicon. [v0.9.7](https://github.com/OmniNull/OmniWM/releases/tag/v0.9.7) is the last release for macOS 26.
- [Permission to control all apps](#first-launch-setup) so OmniWM can arrange windows and hear shortcuts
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

1. Download the OmniWM app ZIP from the [latest release](https://github.com/OmniNull/OmniWM/releases/latest).
2. Extract and move `OmniWM.app` to `/Applications`.
3. Continue with the first-launch setup.

## First-launch setup

1. In **System Settings > Desktop & Dock > Mission Control**, turn **ON** `Displays have separate Spaces`.
2. Log out of macOS and log back in for that change to take effect, unless you had it on already.
3. Open OmniWM, pick a layout and click **Continue…**. macOS warns you because this gives OmniWM control of your Mac.
4. In **System Settings > Privacy & Security**, turn on **OmniWM**. Look under **System & App Protection Override** on macOS 27.3 and later, or **Device Control and Data Access** on 27.0 to 27.2.
5. If asked, choose **Override System Protections** and review the warning. **Choose Apps** limits control to the apps you select. OmniWM needs all apps to start. If you already chose a few, click **ⓘ** beside OmniWM and turn on **Control Your Entire Mac and All Apps**.
6. Back in OmniWM, pick any [optional features](#optional-features) or click **Next**. On **OmniWM is ready**, [choose your shortcuts](/guides/keyboard-shortcuts/) or turn them off. Click **Arrange My Windows** when you’re ready for your windows to move.

Window control normally covers shortcuts too. If OmniWM says **Shortcuts are still blocked**, turn on **OmniWM** under **System Settings > Privacy & Security > Input Monitoring**.

### Optional features

Pick the extras you want or click **Next** to skip them. OmniWM moves your windows only after that. **Set Up Everything…** takes you through them one by one. You can skip any of them. If macOS asks to quit and reopen OmniWM, it remembers your place.

macOS doesn’t let apps open **Full Disk Access** for you. Click it in the list, then click the plus sign and choose OmniWM.

If you turned off the bar, setup offers only window pictures. You can find all six options later in **OmniWM Settings > Permissions**.

| To do this | Permission in System Settings |
| --- | --- |
| See pictures in Overview, the window switcher and workspace slides | Screen & System Audio Recording |
| Adjust volume per app or show a sound visualizer | System Audio Recording Only |
| See your Wi-Fi network’s name | Location Services |
| See events in the clock | Calendars |
| See paired devices and their battery levels | Bluetooth |
| Read notifications in the bar or hide menu bar icons | Full Disk Access |

If you skip everything, Overview shows app icons and the bell can open the macOS notification list.

A widget with tasks may ask for **Reminders**. macOS may also ask for **Automation** when you run a terminal command or log out from the bar, and **Microphone** if a program in OmniWM’s terminal records sound.

## Canary builds

Stable releases are recommended for everyday use. Canary builds let you try recent changes and help test fixes before the next release. Daily scheduled runs publish a build only when the checked-out `main` commit, or the app commit beneath any documentation-only commits on top, passes CI and includes app changes since the newest stable or canary tag in its history; documentation-only changes do not trigger a new build. Builds are signed and notarized, but may contain regressions.

To try one with a Homebrew or GitHub Releases install:

1. Back up your OmniWM config folder, normally `~/.config/omniwm/`.
2. Quit OmniWM, then download the newest [canary build](https://github.com/OmniNull/OmniWM/releases?q=canary) and replace `OmniWM.app` in `/Applications` with the app from its ZIP.
3. Relaunch OmniWM. For a build using Luau settings, follow the [upgrade note](#upgrading) above.

Canary builds check only for newer published Canary releases. Stable builds continue to check only stable releases. Use `Install and Relaunch` in the update popup, download from the release page, or use `brew upgrade --cask omniwm@canary` if you installed that Homebrew cask and its new version is available. Older Canary builds need one manual update to gain Canary update checks.

To return to stable, quit OmniWM. If you installed `omniwm@canary`, run `brew uninstall --cask omniwm@canary` followed by `brew install --cask omniwm`. For an existing `omniwm` Homebrew install, run `brew reinstall --cask omniwm`; for a direct download, replace the app with the [latest release](https://github.com/OmniNull/OmniWM/releases/latest). If stable cannot read settings saved by a canary, quit OmniWM and restore your copy. When reporting a canary bug, include its release link.

## Updates

OmniWM checks for updates by default:

- On launch, OmniWM polls the latest GitHub release at most once per day. If GitHub is limiting requests from your network, OmniWM checks again on the next launch. A manual check shows when the limit resets.
- OmniWM never installs anything on its own. `Install and Relaunch` downloads the release's app zip from GitHub, checks it against the SHA-256 digest GitHub publishes for it, checks that the new app carries the release's version, is signed and notarized by the same Developer ID as the running copy and supports your macOS version, swaps the bundle in place and relaunches. If you cancel the quit, the new version starts on the next launch. The button only appears when the release has an app zip and OmniWM can write to its own bundle, so Nix store and other read-only installs keep the manual actions.
- v0.9.7 and earlier, and Canary builds from before macOS 27 became the minimum, can't install newer releases themselves. Update those once with Homebrew, or choose `Open Release Page`, download the app ZIP, quit OmniWM and replace `OmniWM.app`.
- The update popup shows release notes and lets you install the update (when available), open the release page, or copy the Homebrew command for your channel.
- `Skip This Version` stops automatic reminders for that release. You can still check for it manually.
- Change automatic checks in **Settings > General**. To check now, click OmniWM’s menu bar icon and choose **More > Check for Updates**.

Choose `Not Now`, press Escape, or close the popup to dismiss it until the next check. The `Copy Command` button now sits beside the Homebrew command.
