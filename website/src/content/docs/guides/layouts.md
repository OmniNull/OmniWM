---
title: Layout Modes
description: OmniWM's Niri scrolling and Dwindle BSP layout engines, floating windows, and the two fullscreen modes.
sidebar:
  order: 3
---

## Two engines, chosen per workspace

Each workspace can use either layout. Press `Control + Option + Shift + W` (**Toggle Workspace Layout**) to switch. OmniWM saves the choice for that workspace.

These examples use [Control + Option](/guides/keyboard-shortcuts/). If you chose **Option** under **Hold**, leave out Control.

## Niri (orientation-aware scrolling containers)

In horizontal layouts, windows form columns that scroll left and right. In vertical layouts, they form rows that scroll up and down. A column or row can hold several windows. **Switch Between Stack and Tabs** (`Control + Option + W`) shows them together or one at a time.

**Make Window Larger** (`Control + Option + Equal`) and **Make Window Smaller** (`Control + Option + Minus`) resize the entire column or row. **Toggle Full Width or Height** (`Control + Option + Shift + Return`) gives it all the room and back. To resize a window within its stack, assign keys to **More Room in Stack** and **Less Room in Stack**.

**Visible columns** starts at **Off**, so columns and rows keep their own widths or heights. Set it to a number to expand a strip with fewer containers proportionally into the unused space. Their chosen spans return when the configured count is reached. A lone window follows [**When one window is left**](#a-window-on-its-own).

Mouse and command resizing use the usual Niri behavior and keep your chosen size, even if that leaves empty space. Automatic filling resumes when the number of containers changes.

Move, stack and resize Niri windows with the mouse in either orientation. Windows make room live as you drag. See [macOS Fusion](/features/macos-fusion/).

Niri columns can extend into outer gaps. The gaps define the layout area; they do not crop windows.

## Hyprland Dwindle (BSP)

Each new window divides a tile in two. To pick the side once, use **Open Next Window on the Left**, **Open Next Window on the Right**, **Open Next Window Above** or **Open Next Window Below**. **Cancel Next Window Placement** lets Dwindle choose again.

**Make Window Larger** (`Control + Option + Equal`) and **Make Window Smaller** (`Control + Option + Minus`) move the focused tile’s nearest divider. All its tabs resize together. See [Keyboard Shortcuts](/guides/keyboard-shortcuts/#layout) to change the step for each layout.

## A window on its own

**When one window is left** in **Settings > Windows** decides how big a window is while it has the workspace to itself. Niri and Dwindle each have this setting, and any display can have its own.

- **Fills the screen**, the default, fills the work area.
- **Takes a part** is a share of the width, 75% to start with. The window sits in the middle, at full height.
- **Keeps a size** is a fixed size in points, never larger than the work area.
- **Stays a column**, only in Niri, keeps the size of a normal column or row.

Open a second window and both take their normal sizes. An app's minimum size can make the window larger than you set. In Niri you can also resize the lone window by hand, and it keeps that size for as long as it stays alone.

## Tabbed windows

Both layouts show a tab rail at the leading edge of grouped windows. Click a tab to reveal and focus that window without changing the group order. Hovering a tab also shows its window title, app, and position in the group.

Enable **Settings → Movement → App icons in the tabs** to replace compact markers with icons; crowded icon rails scroll vertically. The rail sits beside the windows by default. Set **Tabs of stacked windows** to **Over them** to draw it over their leading edge, or to **Hidden** to draw no rail; both give the rail's width to the windows. See the [appearance reference](/config/settings-reference/#appearance).

Set **Place of the tabs** to **On top** to show grouped windows as tabs across the top of the group instead, each with its app icon and window title. Click a tab to switch to it. The tabs share the bar's width; when they get too narrow for titles, they show only app icons. Titles need the optional Screen Recording permission; without it, a tab shows the app name unless OmniWM already read the title for an app rule. The bar takes 32 points above the windows, including a small gap. It never covers them, so **Over them** looks the same as **Beside** here. The bar hides while the active tab is fullscreen, or maximized in Niri. The hover card appears only for a tab whose title doesn't fit or is cut off at the screen edge. App icons in tab rails apply only to the left rail.

## Floating windows

Windows can also float above the tiled layout in either engine:

- `Toggle Focused Window Floating` (`Control + Option + F`) floats or re-tiles the focused window.
- [App Rules](/features/app-rules/) can force matching windows to float — or to tile — instead of the automatic classification.
- `Raise All Floating Windows` (unassigned) brings every floating window to the front, and `Rescue Off-Screen Floating Windows` (unassigned) recovers strays.
- `Toggle Floating/Tiled Focus` (`Control + Option + Shift + F`) jumps focus between the floating and tiled windows of the active workspace, raising the floating windows when moving to them.
- [Scratchpads](/features/scratchpads/) hold floating windows in ten toggleable slots.

A floating window stays above a Niri tile when keyboard focus scrolls the tile underneath it. The tiled window can still receive keyboard input.

## Fullscreen: OmniWM vs native

- **`Toggle OmniWM Fullscreen`** (`Control + Option + Return`) is OmniWM's own fullscreen: the focused window fills the monitor while staying on its workspace, under OmniWM's management. Press it again to drop back into the layout. In Dwindle, a tiled window that opens on or moves to that workspace ends fullscreen first, so it splits the normal tile instead of covering the fullscreen window.
- **`Toggle Native Fullscreen`** (unassigned by default) uses macOS's built-in fullscreen, which moves the window into its own native fullscreen Space outside the tiled layout.

:::tip
The [Workspace Bar](/features/workspace-bar/) can optionally hide itself on a monitor while that monitor shows a macOS native fullscreen window (**Hide it in full screen**), and comes back on exit.
:::

The full list of layout-related shortcuts — sizing, balancing, Dwindle splits and preselection, Niri spans and columns — lives in [Keyboard Shortcuts](/guides/keyboard-shortcuts/).
