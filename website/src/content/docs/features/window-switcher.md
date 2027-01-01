---
title: Window Switcher
description: Switch back to the window you just used or find a window by picture, name or place.
sidebar:
  order: 8
---

Turn on **Window Switcher** in **Settings → Window Switcher**. It’s off by default. If you use AltTab, turn off any matching shortcuts there first.

Tap **Command-Tab** to return to the last window you used on this workspace. Tap it again to switch back. **Option-Tab** does the same across all workspaces. Both shortcuts let you switch between two windows of the same app.

To see the choices, hold **Command** or **Option** and press **Tab**. Keep pressing **Tab** until you find the window you want, then let go.

## How do you find a window?

In **Settings → Window Switcher → Look**, click a picture under **How do you find a window?** Your choice takes effect the next time you open the switcher.

- **By picture** (the default) shows a grid of cards with colored workspace badges. The selected window’s title, app and workspace appear at the top. A ring marks the window if it’s on screen.
- **By name** lists titles in one column, each with its workspace and a small picture. Scroll to see more windows.
- **By place** lights up the selected window where it is, even on another display. The strip below shows app icons and titles. If you can’t see at least half of the window, it appears in the middle instead. That’s the case when it’s on another workspace, scrolled out of view, behind another window or minimized. Click the big picture to choose it or click beside it to leave the switcher.

In the grid and list, **You’re here** marks the window you started from. When two titles look alike, the part that differs stands out, as in Invoice **March**.pdf and Invoice **April**.pdf. For a file path, you’ll see just the filename. Hold the pointer over an entry to see its full title.

You can choose a window as soon as its name and icon appear. Pictures arrive as they’re ready. Without **Screen Recording** permission, all three looks still show names and icons. A minimized window shows its app icon. Choose it to restore it.

## Shortcuts and workspace scope

| What you want to do | While the switcher is open |
| --- | --- |
| Move forward or back | Press **Tab** or **Shift-Tab**, or use the left and right arrows. |
| Change rows | Use the up and down arrows in **By picture** or **By name**. |
| Go to a window | Release **Command** or **Option**, press **Return**, or click a window’s entry. |
| Stay where you are | Press **Escape** or click outside the switcher. |
| Change which workspaces you see | Press **S** or click the workspace button if it’s visible. |
| Close a window | Press **W** for the selected window, or hover over an entry and click its close button. |

**S** and **W** work in all three looks. The window stays in the switcher until the app closes it, even if it asks you to save changes first.

In **Settings → Tools → Window Switcher**, choose which workspaces to show for **Command-Tab** and **Option-Tab** separately.

- **This workspace** shows windows on the active workspace of the display where the switcher opens.
- **What’s on screen** includes the workspace showing on each display when you open the switcher.
- **All workspaces** shows windows across all displays and workspaces, even if you’ve hidden the app.
- **What you chose last** uses the choice you made with **S** or the button. You can also set **Last chosen** in Settings.
- **Off** leaves the shortcut free. Choose this for **Command-Tab** to keep the macOS app switcher.

If you chose **Option** alone under **Hold** in [Shortcuts](/guides/keyboard-shortcuts/), the switcher and **Switch to Last Active Workspace** both use Option + Tab. Set Option + Tab to **Off** here to go back to the last workspace, or give that action another shortcut.

**S** cycles through the first three choices. It skips **What’s on Screen** when that would show the same workspaces as **This Workspace**.

## Window order and hints

The first **Tab** selects the last window you used in the chosen workspaces. Focus stays where you started until you confirm your choice. **In the order** in Settings controls where the next **Tab** takes you.

- **On screen** (the default) follows the workspace bar. Within each workspace, windows follow Niri columns and tiles or the Dwindle layout, with floating windows last.
- **Last used** puts the most recent windows first across all included workspaces. Windows you haven’t visited yet follow in layout order.

**Shift-Tab** starts in reverse order. If you’ve assigned **Command-Shift-Tab** or **Option-Shift-Tab** to another action, that action takes priority until the switcher is open.

**Show the bar below** adds key hints and a window count in **By picture** and **By name**. The workspace button sits at the top right in **By picture** and in the bar at the bottom left in **By name**.

## From the command line

`omniwmctl command window-switcher next` and `omniwmctl command window-switcher previous` let an external hotkey manager, such as skhd, Hammerspoon or Karabiner-Elements, drive the switcher. Only **Window Switcher** has to be on. Command-Tab and Option-Tab can both be set to **Off**, and `hotkeysEnabled` can be `false`.

```sh
# ~/.skhdrc
alt - tab         : omniwmctl command window-switcher next
alt + shift - tab : omniwmctl command window-switcher previous
```

- When the command runs, OmniWM checks which of Command, Option and Control are held. It keeps the switcher open until one of them is released, then focuses the selected window. This also works with Control and Hyper chords.
- While it is open, more `next` or `previous` calls move the selection in the same session. Hotkey managers such as skhd get the first chance to handle their bindings. The switcher handles `Tab`, the arrow keys, `Return`, `Escape`, `S` and `W` when those keys reach it.
- If no modifier is held, as in a script, or the key is released before the command arrives, the command switches once and leaves no panel open.
- To set the scope for one opening, add `active-workspace`, `visible-workspaces` or `all-workspaces`. Without it, the switcher uses the remembered scope. While it is open, the scope word is ignored.
- A one-shot call with no target returns `not_found`. An unchanged selection, an already focused target with no pending focus change, or an open Command Palette returns `no_change`.
- For a one-shot switch, `executed` means OmniWM accepted the request. When restoring a minimized window or unhiding an app, OmniWM can return before macOS gives the window focus. If the window does not reappear in time or you move focus elsewhere, the request can expire or be superseded. Scripts that depend on focus can check `omniwmctl query windows --fields id,is-focused` before continuing.

If OmniWM can’t tell when you release the modifier key, the command switches once.

## Configuration

```lua
return {
    windowSwitcher = {
        enabled = true,
        commandTab = "activeWorkspace",
        optionTab = "allWorkspaces",
        look = "picture",
        showFooter = true,
        order = "omniLayout",
        scope = "allWorkspaces",
    },
}
```

`commandTab` and `optionTab` accept `"activeWorkspace"`, `"visibleWorkspaces"`, `"allWorkspaces"`, `"remembered"`, or `"disabled"`. `scope` stores the last choice of `"activeWorkspace"`, `"visibleWorkspaces"` or `"allWorkspaces"`. Changing shortcut assignments cancels an open switcher.

`windowSwitcher.look` accepts `"picture"` (the default), `"name"` or `"place"`. `showFooter` applies to `"picture"` and `"name"`.

`order` accepts `"omniLayout"` or `"lastUsed"`. The default is `"omniLayout"`.

## If the switcher doesn’t open

Close Overview or the Command Palette first. If OmniWM says shortcuts are still blocked, [check Input Monitoring](/guides/install/#first-launch-setup).

If Command-Tab opens the macOS app switcher, OmniWM may have been unable to capture keyboard input at login. OmniWM retries automatically. If the warning persists, open **Settings → Troubleshooting** and choose **Try Again**. Check any permission named there. If permissions are enabled and shortcuts still fail, restart OmniWM.
