---
title: Hidden Bar & Status Menu
description: Conceal menu-bar icons behind a panel, and flip OmniWM's key behaviors from the status-menu toggle tiles.
sidebar:
  order: 5
---

## Hidden Bar

Hidden Bar conceals selected menu-bar icons and lets you reach them from a panel:

- Pick the apps to hide in **Settings → Menu Bar → Hidden Bar**.
- Hidden Bar runs while the workspace bar is on; turning the bar off shows the hidden icons again.
- Right-click or Option-click the OmniWM menu bar icon to open the Hidden Icons Bar.
- **OmniWM Menu** is the default for left clicks. The menu opens below the app’s icon and the strip stays open. If the app doesn’t expose its menu, you’ll see **Unavailable**.
- To open an app’s own menu or popover every time, choose **Native Menu** under **Left Click** for that app in **Settings → Menu Bar → Hidden Bar**. This choice is independent of [the same app’s workspace bar item](/omnishell/configuration/bars-drawers/#menu-bar-apps).
- Menu checkmarks, shortcuts, disabled commands and submenus are preserved. Click a submenu to enter it and **Back** to return. Click outside or press Escape to dismiss the strip and menu.
- Revealed icons re-hide automatically after a configurable interval — 5 seconds by default.
- An optional global hotkey is available and starts unassigned.
- The panel is drawn by the `hidden-bar` [OmniShell](/omnishell/configuration/bars-drawers/#hidden-bar-menus) widget and can be navigated with Tab and the arrow keys.
- Secondary-click a revealed icon to forward a right-click to the native status item. The app determines what opens.

:::caution
Concealment requires macOS 27 or later and Full Disk Access; core window management supports macOS 26. Turn on OmniWM in System Settings → Privacy & Security → Full Disk Access, then quit and reopen OmniWM.
:::

If you need more features for hiding status bar icons, we recommend [Thaw](https://github.com/thaw-app/Thaw). It also supports macOS 26, where OmniWM's built-in Hidden Bar is unavailable.

## The status-bar menu

Clicking OmniWM's status bar icon opens a menu of toggle tiles for the behaviors you flip most often. To hide the icon, turn off **Show OmniWM in Menu Bar** in **Settings → Menu Bar**; the OmniWM button on OmniShell bars opens the same menu, and opening OmniWM again brings up Settings.

To see the active workspace beside the icon, turn on **Show Workspace** in **Settings → Menu Bar → macOS Status Item**. Choose **Use Workspace Number** to display its number in place of its name.

**Unreleased** (available when building from `main`). **Workspace Pills** displays the active workspace in a colored pill and disables the separate **Show Workspace** switch. With pills on, you can turn on **Show All Displays** or turn off **Show Workspace State Badges**. See the [status bar settings](/config/settings-reference/#statusbar).

Choose **Relaunch OmniWM** to quit and reopen the app, for example after granting Full Disk Access. You can hide this action in **Settings → Menu Bar → Status Menu**. **Quit OmniWM** always stays available.

Hover over a submenu row to open it. Use Tab or Shift + Tab to move focus and Return or Space to activate the focused item. Escape closes the submenu first, then the menu.

The menu opens with nothing selected. Down or Tab selects the first item, Up or Shift + Tab the last, and Return or Space closes the menu while nothing is selected. Hovering over an item selects it and moving the pointer off clears that selection, so Return or Space acts on the item under the pointer. Keyboard focus uses the hover highlight on rows and draws a ring on toggle tiles. Right enters a selected submenu at its first item, and Left returns to the main menu.

| Tile | What it does |
|------|--------------|
| **Borders** | Shows an outline around the focused managed window. On by default, with optional [gradient and glow effects](/config/settings-reference/#borders). |
| **Workspace Bar** | Shows the clickable [workspace bar](/features/workspace-bar/) on each display. |
| **Keep Awake** | Prevents idle display sleep while your user session is active; manual sleep and closing the laptop lid still work. |
| **Focus Mouse** | Focus follows mouse — a managed window gains focus when the pointer enters it, no click needed. |
| **Focus Edge** | At the last window in any direction, focus continues onto the adjacent display in OmniWM's Routing Arrangement. |
| **Mouse to Focused** | Moves the pointer into a window after OmniWM navigation changes focus; it stays put if already inside or if the pointer caused the focus. |
| **Follow Monitor** | After moving a window or column to another workspace, switches there and keeps it focused. |
| **Move Edge** | At a workspace edge, Move Window sends the focused window to the adjacent routed display and follows it. |
| **Mouse Warp** | Moves the pointer across matching display edges using OmniWM's Routing Arrangement. On by default; available only with multiple displays. |
| **Hide Menu Icons** | Hides the menu-bar items selected in Settings (shown only where Hidden Bar concealment is available). |
| **Dim Inactive** | Turns [Dim Inactive Windows](/features/dim-inactive-windows/) on or off. |

Hovering a tile shows a help card explaining the toggle, with a live preview of the behavior.

:::tip
When Focus Mouse is on, hold the Focus Lock modifier to move the pointer across windows without changing focus.
:::
