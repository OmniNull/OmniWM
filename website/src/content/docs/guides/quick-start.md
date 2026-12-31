---
title: Quick Start
description: Get OmniWM tiling your windows in five minutes.
sidebar:
  order: 1
---

## Install

The fastest path is Homebrew:

```bash
brew install --cask omniwm
```

Prefer Nix or a plain zip? The [installation guide](/guides/install/) covers every method plus the full requirements (macOS 27 or later on Apple Silicon).

:::note[Documentation version]
These guides follow current `main`. Features newer than the latest [GitHub release](https://github.com/OmniNull/OmniWM/releases/latest) are marked **Unreleased**.
:::

## First launch

1. Launch OmniWM from your Applications folder.
2. In **System Settings > Desktop & Dock > Mission Control**, turn **ON** `Displays have separate Spaces`, then log out of macOS and back in for the change to take effect (skip the logout if it was already on). OmniWM pauses window management until this setting is enabled.
3. Grant **Accessibility** and **Input Monitoring** in the launch permissions window.
4. Optionally grant **Screen Recording** for capture-derived visuals such as Overview thumbnails.
5. Return to OmniWM’s permissions window and click **Start OmniWM** or **Continue Without Screen Recording**. If a required permission still appears missing, click **Check Again**.

On first launch, Welcome checks your Mac and offers mouse-first tiling, keyboard-first tiling or scrolling. Choose **Apply Setup** to try the preset live. **Undo Setup** restores your previous choices for the settings Welcome changed. **Skip Setup** keeps your current settings. On a fresh install, that means Niri and the standard keyboard shortcuts.

If you are coming from Rectangle or Magnet, start with mouse-first tiling. Dwindle tiles windows automatically and uses click-to-focus and the macOS menu bar.

The tour shows your shortcuts and links to feature guides. With multiple displays, choose **Set Up Multiple Displays…** to open Monitor Setup. To reopen the tour, look under **More** in the OmniWM menu for **Welcome to OmniWM** or search for **Welcome** in the Command Palette.

:::note[One Space per display]
Keep one macOS Space per display and navigate with OmniWM workspaces instead. Extra native Spaces are tolerated — their windows are left to macOS, not tiled.
:::

## First hotkeys to try

| Shortcut | What it does |
|----------|--------------|
| `Option + 1-9` | Switch to workspace 1-9 |
| `Option + Arrow Keys` | Focus the window to the left / right / up / down |
| `Option + Shift + Arrow Keys` | Move a window in Niri or join or leave a tab group in Dwindle |
| `Option + =` / `Option + -` | Make Window Larger / Make Window Smaller in either layout |
| `` Option + ` `` | Toggle the [Quake Terminal](/features/quake-terminal/) |
| `Control + Option + Space` | Toggle the [Command Palette](/features/command-palette/) |
| `Option + Shift + O` | Toggle [Overview](/features/overview/) |

Every shortcut is customizable in **Settings > Shortcuts**; the complete list lives in [Keyboard Shortcuts](/guides/keyboard-shortcuts/).

## Where Settings lives

Click OmniWM’s icon in the menu bar, then choose **Settings** or **More > App Rules**. To keep your favorite switches at the top of the menu, click [**Edit Tiles**](/features/hidden-bar/#choose-your-tiles).

- Enable `Start OmniWM at login` under **Settings > General** to launch OmniWM automatically when you log in.
- Set up automatic updates in **Settings > General**. To check now, choose **More > Check for Updates** in the OmniWM menu.

## The config file

OmniWM configuration is stored at `${XDG_CONFIG_HOME:-$HOME/.config}/omniwm/settings.luau` (`~/.config/omniwm/settings.luau` by default). `XDG_CONFIG_HOME` is honored only when it is an absolute path beginning with `/`; otherwise the default applies. The file is live-reloaded when saved from an editor, so you can manage OmniWM from your dotfiles too. Start at Login and System-wide Window Corners are managed separately by macOS. See [Configuration](/config/configuration/).

## Next steps

- Pick a layout engine per workspace: [Layout Modes](/guides/layouts/)
- Using more than one display? [Multi-Monitor Setup](/guides/multi-monitor/)
- Mouse, trackpad, and workspace tricks: [Tips](/guides/tips/)
