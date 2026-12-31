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

1. Launch OmniWM from your Applications folder. The first page opens the same window on two small desktops. One fits all windows in, the other keeps their width and scrolls. Take the one you like.
2. macOS asks you two things: **Accessibility**, so OmniWM may move your windows, and **Input Monitoring**, so it hears your shortcuts. OmniWM goes on by itself once both are allowed. **Screen Recording** is optional and shows pictures of your windows in Overview.
3. Practice with your own windows. Go to another window, pull the gap between two of them, pick a look, and choose how wide a window is when it’s the only one. **End Practice** skips the rest.
4. The last page says in plain words how your desktop works now. Click a word to change it. An arrow shows where the OmniWM menu is.

If you know tiling already, take **Quick Setup…** on the first page. It starts with the layout and keys you’re used to, from AeroSpace, yabai, i3 and Amethyst to niri and PaperWM. If you come from Rectangle or Magnet, windows share the display, you click and drag, and the macOS menu bar stays.

**Undo Everything** brings back what your settings were before. **Skip Setup** changes nothing. On a fresh install that means Niri and the standard shortcuts. To go through it again, look under **More** in the OmniWM menu for **Welcome to OmniWM** or search for **Welcome** in the Command Palette.

:::note[Separate Spaces]
OmniWM needs **Displays have separate Spaces**, which is on unless you changed it. If it’s off, the second page says so. Turn it on in **System Settings > Desktop & Dock > Mission Control**, then log out of macOS and back in. OmniWM pauses window management until then. The same page tells you when Stage Manager is on.
:::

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
