---
title: Hidden Bar & Status Menu
description: Hide menu bar icons, choose which tiles appear in OmniWM’s menu and use the switches for focus, the workspace bar and more.
sidebar:
  order: 5
---

## Hidden Bar

Hidden Bar conceals selected menu-bar icons and lets you reach them from a panel:

- Pick the apps to hide in **Settings → Menu Bar**, under **Icons of other apps**.
- Hidden Bar runs while the workspace bar is on; turning the bar off shows the hidden icons again.
- Right-click or Option-click the OmniWM menu bar icon to open the Hidden Icons Bar.
- **OmniWM Menu** is the default for left clicks. The menu opens below the app’s icon and the strip stays open. If the app doesn’t expose its menu, you’ll see **Unavailable**.
- To open an app’s own menu or popover every time, choose **Its own menu** for that app in **Settings → Menu Bar**, under **Icons of other apps**. This choice is independent of [the same app’s workspace bar item](/omnishell/configuration/bars-drawers/#menu-bar-apps).
- Menu checkmarks, shortcuts, disabled commands and submenus are preserved. Click a submenu to enter it and **Back** to return. Click outside or press Escape to dismiss the strip and menu.
- Revealed icons re-hide automatically after a configurable interval — 5 seconds by default.
- An optional global hotkey is available and starts unassigned.
- The panel is drawn by the `hidden-bar` [OmniShell](/omnishell/configuration/bars-drawers/#hidden-bar-menus) widget and can be navigated with Tab and the arrow keys.
- Secondary-click a revealed icon to forward a right-click to the native status item. The app determines what opens.

:::caution
Concealment requires Full Disk Access. Turn on OmniWM in System Settings → Privacy & Security → Full Disk Access, then quit and reopen OmniWM. If OmniWM isn’t in the list, click the plus sign and choose it.
:::

If you need more features for hiding status bar icons, we recommend [Thaw](https://github.com/thaw-app/Thaw).

## The status-bar menu

Click OmniWM’s icon in the macOS menu bar or the **OmniWM** button on the workspace bar. Each switch shows **On** or **Off**. Click its tile to change it. Point at a tile for half a second to see an explanation beside the menu.

### Choose your tiles

**Unreleased**. The menu starts with every tile. Remove the ones you don’t need and arrange the rest.

1. Click **Edit Tiles**.
2. Click **−** on a tile to remove it. Its setting stays as it is. Click its name below, marked **+**, to bring it back.
3. Drag the tiles into the order you want and click **Done**.

Once you remove a switch, **All Switches** appears below the tiles. Click it to reach the removed ones, then **Fewer Switches** to fold them away.

On the **Window Width** tile, use **−** for **Narrower** or **+** for **Wider**. Each click adjusts width by one step, even when **Make Window Larger** or **Make Window Smaller** would change height. For window size settings, choose **More > Window Sizes**.

To hide a switch from the menu altogether or turn off the explanations, open **Settings → Menu Bar → What’s in the menu**. See the [status menu settings](/config/settings-reference/#statusmenu).

### What the tiles do

| Tile | What it does |
|------|--------------|
| **Bar** | Shows or hides the [workspace bar](/features/workspace-bar/). Turning it back on restores the choices for each display. |
| **Borders** | Outlines the focused managed window. On by default, with optional [gradient and glow effects](/config/settings-reference/#borders). |
| **Dim Others** | [Dims the other managed windows](/features/dim-inactive-windows/) so the focused one stands out. |
| **Keep Awake** | Prevents idle display sleep during your session. You can still put the Mac to sleep or close the lid. |
| **Focus Follows Mouse** | Moving the pointer into a managed window gives it focus without a click. Hold the Focus Lock modifier to cross windows without changing focus. |
| **Mouse Follows Focus** | When you change focus with OmniWM, the pointer moves into the new window. It stays put if it’s already inside or if the pointer caused the focus change. |
| **Mouse Crosses Displays** | Moves the pointer between displays according to your desk or Custom Map. On by default. It stays on while OmniWM [arranges your displays](/guides/multi-monitor/#automatic-arranging). |
| **Focus Crosses Displays** | At the last window in a direction, the next focus command takes you to the display on that side. |
| **Windows Cross Displays** | At a workspace edge, **Move Window** sends the focused window to the next display and follows it. |
| **Follow Sent Windows** | Switches to the destination workspace when you send a window or column there. Turn it off to stay on the original workspace. |
| **Hide Menu Icons** | Hides the icons you selected in [Hidden Bar](#hidden-bar). Appears when OmniWM can hide icons. |
| **Window Width** | Makes the window you’re in narrower or wider. |

If the pointer jumps after you use a shortcut, turn off **Mouse Follows Focus**. If moving the pointer interrupts your typing in another window, turn off **Focus Follows Mouse**.

### Commands and notices

Click **Settings** below the tiles to open the Settings window. To change widgets on a visible bar, choose [**Edit Bar**](/features/workspace-bar/#settings).

The number on [**Community**](/help/community/#styles-widgets-and-recipes) counts updates to things you’ve added. When there are updates, clicking it opens **Installed** with just those items. To check for a new version of OmniWM itself, choose **More > Check for Updates**. Under **More** you’ll also find **App Rules**, **Open Shell Folder**, troubleshooting and help.

To see the icons you hid, choose **More > Show Hidden Icons**. You can also right-click or Option-click OmniWM’s menu bar icon.

If your shortcuts stop working, check the colored strip at the top of the menu. Choose **Resume** for paused shortcuts, **Cancel** for a prefix or **Leave** for a [keyboard mode](/guides/keyboard-shortcuts/#keyboard-modes). If Secure Input is on, click **Why?** for an explanation.

When OmniWM reports an issue, click **Show** to open **Troubleshooting**. You can also choose **More > Troubleshooting** at any time. To capture a problem, choose **More > Record a Problem**, reproduce it, then click **Stop & Save** at the top of the menu.

### Using the keyboard

The menu opens with nothing selected.

- Press Down or Tab to start at the first item, or Up or Shift + Tab to start at the last. Tab and Shift + Tab move between items. Use the arrow keys to move between tiles.
- Return or Space activates the selected item. Pointing at an item selects it. Moving the pointer away clears the selection. With nothing selected, Return or Space closes the menu.
- With **More** selected, press Right to enter the submenu or Left from inside it to return. Escape closes **More** first, then the menu. If a tile explanation is open, Escape closes the whole menu.

### The menu bar icon

To hide the icon, turn off **OmniWM in the menu bar** in **Settings → Menu Bar**. The OmniWM button on the workspace bar still opens the menu. Opening OmniWM again brings up Settings.

With the menu closed, roll the mouse wheel over the icon to switch workspaces on that display. Scroll up for the previous workspace or down for the next. This follows the same wraparound and empty-workspace settings as keyboard navigation.

To see the active workspace beside the icon, set **Shows** to **Workspace** in **Settings → Menu Bar**. Turn on **Numbers instead of names** to display its number in place of its name.

Setting **Shows** to **All workspaces** displays workspaces as colored pills. With pills on, you can turn on **Of all displays** or turn off **Mark the ones that want something**. See the [status bar settings](/config/settings-reference/#statusbar).
