---
title: Layout Modes
description: OmniWM's Niri scrolling and Dwindle BSP layout engines, floating windows, and the two fullscreen modes.
sidebar:
  order: 3
---

## Two engines, chosen per workspace

OmniWM offers two layout engines, and each workspace picks its own. Switch the active workspace's layout with `Toggle Workspace Layout` (`Option + Shift + L` by default) or configure layouts per workspace in the GUI settings.

## Niri (orientation-aware scrolling containers)

On monitors using horizontal orientation, windows form vertical columns that scroll left and right; in vertical orientation, they form horizontal rows that scroll up and down. Each container can hold multiple windows or be "tabbed" — multiple windows with one visible at a time.

**Visible Containers** starts at **Off**, so columns and rows keep their own widths or heights. Set it to a number to expand a strip with fewer containers proportionally into the unused space. Their chosen spans return when the configured count is reached. A lone window follows **Single Window Fit**.

**Percentage** (**Unreleased**) gives a lone tiled window its own size. In **Settings > Layouts > Niri**, choose **All Displays** or one display under **Configure**. Set **Single Window** to **Percentage**. The default percentage is 75%. Each display inherits the global fit until you override it. **Full Screen** remains the default mode.

On a horizontal strip, 75% centers the window at three quarters of the available width and the full available height. On a vertical strip, it uses three quarters of the height and the full width. OmniWM respects the app’s minimum size. A manual resize takes priority while the window stays alone.

Open a second tiled window to use normal container sizes. Close it to restore the percentage if the remaining window is in a regular container. Tabbed containers keep their normal size even with one tab. See the [configuration example](/config/settings-reference/#niri).

Mouse and command resizing use the usual Niri behavior and keep your chosen size, even if that leaves empty space. Automatic filling resumes when the number of containers changes.

Move, stack and resize Niri windows with the mouse in either orientation. Windows make room live as you drag. See [macOS Fusion](/features/macos-fusion/).

Niri columns can extend into outer gaps. The gaps define the layout area; they do not crop windows.

## Hyprland Dwindle (BSP)

A binary space partition layout that recursively divides screen space. New windows split existing tiles, with adjustable ratios and preselection for the next split. A tile can group multiple windows as tabs.

## Tabbed windows

Both layouts show a tab rail at the leading edge of grouped windows. Click a tab to reveal and focus that window without changing the group order. Hovering a tab also shows its window title, app, and position in the group.

Enable **Settings → Appearance → App & Motion → Show app icons in tab rails** to replace compact markers with icons; crowded icon rails scroll vertically. The rail sits beside the windows by default. Set **Tab Rails** to **Over Windows** to draw it over their leading edge, or to **Hidden** to draw no rail; both give the rail's width to the windows. See the [appearance reference](/config/settings-reference/#appearance).

Set **Tab Rail Position** to **Top** to show grouped windows as tabs across the top of the group instead, each with its app icon and window title. Click a tab to switch to it. The tabs share the bar's width; when they get too narrow for titles, they show only app icons. Titles need the optional Screen Recording permission; without it, a tab shows the app name unless OmniWM already read the title for an app rule. The bar takes 32 points above the windows, including a small gap. It never covers them, so **Over Windows** looks the same as **Beside Windows** here. The bar hides while the active tab is fullscreen, or maximized in Niri. The hover card appears only for a tab whose title doesn't fit or is cut off at the screen edge. App icons in tab rails apply only to the left rail.

## Floating windows

Windows can also float above the tiled layout in either engine:

- `Toggle Focused Window Floating` (unassigned by default) floats or re-tiles the focused window.
- [App Rules](/features/app-rules/) can force matching windows to float — or to tile — instead of the automatic classification.
- `Raise All Floating Windows` (`Option + Shift + R`) brings every floating window to the front, and `Rescue Off-Screen Floating Windows` (unassigned) recovers strays.
- `Toggle Floating/Tiled Focus` (unassigned) jumps focus between the floating and tiled windows of the active workspace, raising the floating windows when moving to them.
- [Scratchpads](/features/scratchpads/) hold floating windows in ten toggleable slots.

A floating window stays above a Niri tile when keyboard focus scrolls the tile underneath it. The tiled window can still receive keyboard input.

## Fullscreen: OmniWM vs native

- **`Toggle OmniWM Fullscreen`** (`Option + Return`) is OmniWM's own fullscreen: the focused window fills the monitor while staying on its workspace, under OmniWM's management. Press it again to drop back into the layout. In Dwindle, a tiled window that opens on or moves to that workspace ends fullscreen first, so it splits the normal tile instead of covering the fullscreen window.
- **`Toggle Native Fullscreen`** (unassigned by default) uses macOS's built-in fullscreen, which moves the window into its own native fullscreen Space outside the tiled layout.

:::tip
The [Workspace Bar](/features/workspace-bar/) can optionally hide itself on a monitor while that monitor shows a macOS native fullscreen window (`Hide in Native Fullscreen`), and comes back on exit.
:::

The full list of layout-related shortcuts — sizing, balancing, Dwindle splits and preselection, Niri spans and columns — lives in [Keyboard Shortcuts](/guides/keyboard-shortcuts/).
