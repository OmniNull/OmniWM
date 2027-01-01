---
title: Keyboard Shortcuts
description: Every default OmniWM hotkey, the layout legend, Hyper setup, and shortcut conflict troubleshooting.
sidebar:
  order: 5
---

## Customization and the Hyper modifier

All global shortcuts are customizable in **Settings > Shortcuts**. A shortcut can also be an extra mouse button, alone or with modifiers: click the shortcut, then press the button over it. OmniWM consumes a bound press, so the app under the pointer does not also receive it, and a button used by the Hyper key or Overview must be unassigned there first. `Hyper` is the literal `Control + Option + Shift + Command` chord by default; which modifiers make up `Hyper` is configurable in Settings > Shortcuts (for example, exclude `Shift` to keep `Hyper + Shift + …` free for extra bindings). Changing the combination retargets every shortcut that currently resolves to `Hyper` onto the new one, so the shortcut list updates in place as you toggle the modifiers.

Optionally pick a **Hyper key** — a single key (Caps Lock, F13–F20, or a left- or right-side modifier) or an extra mouse button that acts as `Hyper` while held. Leave the trigger as `None` if you already produce `Hyper` another way, such as a Karabiner Elements remap.

Settings > Shortcuts lists every action you can bind. Open a shortcut to see how it works. If you remember an action by an older name, search for that name here or in the Command Palette.

An overlapping [`init.luau` shortcut](/config/init-luau/#rules-and-shortcuts-two-homes) takes precedence over a saved global shortcut or mode key. The saved chord or mode key stays visible with a note that `init.luau` overrides it. Assignments without an overlap, including mouse buttons, keep working.

Saved shortcuts keep their keys when OmniWM updates. macOS starts a diagnostic capture on Control + Option + Shift + Command + Comma (**Hyper + Comma** with the default Hyper). Clear or reassign **Open Settings** if it uses that chord.

## Keyboard modes

Keyboard modes help when OmniWM shortcuts clash with app shortcuts. Their actions — **Pause or Resume Shortcuts**, **Begin Prefix**, **Enter or Leave Window Mode**, and **Leave Keyboard Mode** — are unassigned by default; assign them in Settings > Shortcuts.

- **Pause** hands every OmniWM shortcut except Pause and Leave Keyboard Mode, when assigned, to the focused app, so `Option + 3` types `#` again. Press it again to resume, or set [`pauseTimeoutSeconds`](/config/settings-reference/#keyboardmodes) to resume automatically. Use it for Screen Sharing, remote desktops, and virtual machines.
- **Prefix** works like tmux: press the prefix shortcut, then a *mode key*. The mode key runs its action and OmniWM returns to normal. Move and resize actions can be repeated by pressing their mode key again within half a second. Escape, or a key without an action, cancels the prefix; an OmniWM shortcut or a key with Command, Control, or Option ends it and follows normal shortcut routing.
- **Window mode** keeps mode keys active until you press Escape. Keys without an action are ignored while it is on; OmniWM shortcuts and keys with Command, Control, or Option keep working.

Mode keys are a single key, optionally with `Shift`, set per action with [`modeKey`](/config/settings-reference/#hotkeys). They act only after the prefix or inside Window mode, so a plain `H` still reaches your editor at all other times. To reach an action only through the prefix, clear its direct shortcut and keep its mode key. Prefix and Window mode stay off while Secure Input is on or the screen is locked.

While a mode is on, a pill at the bottom of every display names it. In Prefix and Window mode, the display you were working on also lists the mode keys above the pill. The focused window's border turns amber for Pause and green for Prefix and Window mode, and the menu bar shows the mode's name. On the workspace bar, the OmniWM button gains a matching chip; custom Luau widgets can read `ctx.data.bar.style.keyboardMode`. To resume shortcuts, cancel a prefix or leave the current mode, click the button in the colored strip at the top of the OmniWM menu. **Resume shortcuts** in Settings > Shortcuts sets the Pause timeout. Once Begin Prefix or Enter or Leave Window Mode has a shortcut, assignable global commands there get a **Mode Key** button, except for the keyboard-mode actions.

To show a notice when the mode changes, add this to `init.luau`. OmniWM uses Hyprland’s event name, `keybinds.submap`, for its keyboard modes. The event’s `name` is `normal`, `paused`, `prefix` or `window`.

```lua
local wm = omniwm
wm.on("keybinds.submap", function(e: ConfigSubmapEvent)
    wm.notify("Keyboard mode: " .. e.name)
end)
```

## When a shortcut does not fire

If OmniWM says shortcuts are still blocked, [check Input Monitoring](/guides/install/#first-launch-setup). Window control normally covers shortcuts, including Hyper.

Confirm the binding and any registration warning in **Settings > Shortcuts**, then check **Settings > Troubleshooting** for related diagnostics. If skhd, Raycast, or another shortcut utility is still running with the same binding, stop it or reassign the conflicting shortcut before editing `settings.luau`.

[HotkeyClash](https://github.com/Wunderlandmedia/HotkeyClash) can inspect shortcuts across supported apps, config files, and macOS. It does not parse Raycast settings.

### Secure Input

When macOS Secure Input is active, some shortcuts and keyboard modes are paused. Click **Why?** in the Secure Input notice at the top of the OmniWM menu for an explanation. See the [Secure Input settings](/config/settings-reference/#general) for the automatic explanation and clipboard paste controls.

The explanation shows **App reported by macOS** or **unknown** when OmniWM cannot resolve a name. macOS may name the app that was in front when Secure Input started.

## Layout legend

- `Shared` works in any active layout.
- `Niri` works only when the active workspace uses the Niri layout.
- `Dwindle` works only when the active workspace uses the Dwindle layout.

## Workspace

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Switch to Workspace 1-9 | `Option + 1-9` | `Shared` |
| Move Focused Window to Workspace 1-9 | `Option + Shift + 1-9` | `Shared` |
| Switch to Workspace Slot 1-9 (position on the current monitor) | `Unassigned` | `Shared` |
| Move Focused Window to Workspace Slot 1-9 (position on the current monitor) | `Unassigned` | `Shared` |
| Switch to Last Active Workspace (Back and Forth) | `Control + Option + Tab` | `Shared` |
| Switch to Next Workspace | `Unassigned` | `Shared` |
| Switch to Previous Workspace (Sequential) | `Unassigned` | `Shared` |
| Move Focused Window to Workspace Up | `Control + Option + Shift + Up Arrow` | `Shared` |
| Move Focused Window to Workspace Down | `Control + Option + Shift + Down Arrow` | `Shared` |
| Move Column or Row to Workspace 1-9 | `Unassigned` | `Niri` |
| Move Column or Row to Workspace Up | `Control + Option + Shift + Page Up` | `Niri` |
| Move Column or Row to Workspace Down | `Control + Option + Shift + Page Down` | `Niri` |

Creating workspace 10 or higher adds its Switch, Move, and Move Column or Row actions to **Settings > Shortcuts** as `Unassigned`. The rows disappear when the workspace is removed.

Turn on **Settings > Workspaces > The same shortcut again goes back** ([`workspaceAutoBackAndForth`](/config/settings-reference/#general)) to make pressing the shortcut of the workspace you are on return to the previous one, as i3 and AeroSpace do.

Turn off **Settings > Workspaces > After the last one comes the first** ([`workspaceSwitchWrapAround`](/config/settings-reference/#general)) to stop the sequential shortcuts at the first and last workspace on the current monitor.

## Focus

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Focus Left / Right / Up / Down | `Option + Arrow Keys` | `Shared` |
| Focus Next / Previous Window (Wrap) | `Unassigned` | `Shared` |
| Focus First / Last Window in Stack | `Unassigned` | `Niri` |
| Focus Window or Workspace Down / Up | `Unassigned` | `Niri` |
| Focus Previously Focused Window | `Option + Tab` | `Shared` |
| Focus Down or Left | `Unassigned` | `Niri` |
| Focus Up or Right | `Unassigned` | `Niri` |
| Focus First Column or Row | `Option + Home` | `Niri` |
| Focus Last Column or Row | `Option + End` | `Niri` |
| Focus Column or Row 1-9 | `Control + Option + 1-9` | `Niri` |
| Focus Window 1-9 in Stack | `Unassigned` | `Niri` |
| Toggle Command Palette | `Control + Option + Space` | `Shared` |
| Open Menu Anywhere | `Control + Option + M` | `Shared` |
| Open Settings | `Unassigned` | `Shared` |
| Set Mark on Focused Window | `Unassigned` | `Shared` |
| Remove Mark from Focused Window | `Unassigned` | `Shared` |
| Close Focused Window | `Unassigned` | `Shared` |
| Toggle Dim Inactive Windows | `Unassigned` | `Shared` |
| Toggle Workspace Bar | `Unassigned` | `Shared` |
| Toggle Hidden Icons Panel | `Unassigned` | `Shared` |
| Toggle Quake Terminal | `` Option + ` `` | `Shared` |
| Toggle Overview | `Option + Shift + O` | `Shared` |
| Toggle System Stats | `Unassigned` | `Shared` |
| Volume Up | `Unassigned` | `Shared` |
| Volume Down | `Unassigned` | `Shared` |
| Mute or Unmute Volume | `Unassigned` | `Shared` |
| Play or Pause Media | `Unassigned` | `Shared` |
| Next Track | `Unassigned` | `Shared` |
| Previous Track | `Unassigned` | `Shared` |
| Toggle `<drawer or widget>` | `Unassigned` | `Shared` |

Settings > Shortcuts lists a Toggle action for every shell drawer and every shell widget with a popout. A bound Toggle stays in the list even while its drawer or widget is missing.

### Window marks in the Command Palette

These are the defaults for marking a selected window in the Command Palette. They appear beside the matching Palette actions.

| Action | Shortcut |
|--------|----------|
| Mark selected window | `Control + Option + Shift + M` |
| Remove a mark from the selected window | `Control + Option + Shift + R` |

**Set Mark on Focused Window** and **Remove Mark from Focused Window** are also available as separate global actions, both unassigned by default.

### Command Palette

The **Command Palette** section in **Settings > Shortcuts** edits the keys used inside the palette. Its configured chords take precedence over global shortcuts while the palette is open. See the [palette defaults](/features/command-palette/#palette-shortcuts) for mode selection, Unified Search top hits, navigation, previews, revealing in Finder and window marks.

### Overview shortcuts

The **Overview** section edits the keys used inside Overview. The defaults are `Control + Tab` and `Control + Shift + Tab` to switch displays, `Tab` and `Shift + Tab` to cycle selections, and `Command + W` to close the selected window. The Overview toggle takes precedence if its global chord is also assigned to one of these actions. See [Overview](/features/overview/#finding-and-focusing-windows).

A few keys inside Overview are fixed: `Command + Return` moves the chosen window, `Command + Z` and `Shift + Command + Z` undo and redo, and `Command + Plus`, `Command + Minus` and `Command + 0` zoom.

## Move Window

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Move Left / Right / Up / Down | `Option + Shift + Arrow Keys` | `Shared` |
| Move Window to Previous / Next Position | `Unassigned` | `Shared` |
| Move Window Down or to Workspace Down / Up or to Workspace Up | `Unassigned` | `Niri` |
| Pull a Window from the Next Stack | `Unassigned` | `Niri` |
| Move a Window to a New Stack | `Unassigned` | `Niri` |

For two side-by-side windows, try moving the left window to the right with `Option + Shift + Right Arrow`.

- **Niri** normally stacks the windows so you can see both. Moving one out gives it a column of its own. If stacking is off or the windows cannot fit, the columns can swap instead. Up and Down reorder windows in a column. With rows, Up and Down move between rows and Left and Right reorder windows within a row.
- **Dwindle** puts the windows in one tile as tabs. Only the active tab is visible. Repeat the move to give that tab a tile of its own.
- To exchange whole columns or tiles, use **Swap Places Right** (`Control + Option + Shift + Right Arrow`). Groups stay together.

**Pull a Window from the Next Stack** takes the top window of the next column or the rightmost window of the next row. **Move a Window to a New Stack** moves the bottom window of this column or the leftmost window of this row into a new one. Neither wraps.

## Monitor

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Focus Next Monitor in Order | `Control + Command + Tab` | `Shared` |
| Focus Previous Monitor in Order | `Unassigned` | `Shared` |
| Focus Last Active Monitor | `` Control + Command + ` `` | `Shared` |
| Move Workspace to Monitor on Left / Right / Above / Below | `Unassigned` | `Shared` |
| Move Focused Window to Monitor on Left / Right / Above / Below | `Unassigned` | `Shared` |

The workspace-to-monitor actions target the active workspace and intentionally use the same temporary runtime override as `omniwmctl workspace move-to-monitor --force`. They do not rewrite the workspace's Home Monitor or swap workspaces, and unsafe fullscreen, hidden-app, scratchpad, or focus states still block the move.

The window-to-monitor actions send the focused window directly to the current workspace on the adjacent routed display, independently of **At the edge, windows move to the next display**. They do not wrap when no monitor exists in that direction. **Follow a window you send to another workspace** controls whether focus follows the window; when it is off, you remain in the source workspace.

## Layout

**Make Window Larger** and **Make Window Smaller** use the step you set for each layout under **Settings > Windows > One key press resizes by**. Both start at 5 percentage points. You can also set `niri.resizeStepPercent` and `dwindle.resizeStepPercent` from 1 to 100 in `settings.luau`. Explicit `omniwmctl` size arguments keep their own amounts.

- In **Niri**, resize the whole column or row. Add `Shift` to give one window more or less room in its stack.
- In **Dwindle**, move the tile’s nearest divider. All tabs resize together. **Make Tile Larger** and **Make Tile Smaller** do the same in Dwindle only. **Settings > Shortcuts** lists them once they have a key, or when you search for their names.

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Toggle OmniWM Fullscreen | `Option + Return` | `Shared` |
| Toggle Native Fullscreen | `Unassigned` | `Shared` |
| Balance Sizes | `Option + Shift + B` | `Shared` |
| Make Window Larger | `Option + =` | `Shared` |
| Make Window Smaller | `Option + -` | `Shared` |
| Turn Off Automatic Fit / Fit 1 Column or Row / Fit 2–5 Columns or Rows | `Unassigned` | `Shared` |
| Next Size | `Option + .` | `Shared` |
| Previous Size | `Option + ,` | `Shared` |
| Give Tile Its Own Side | `Unassigned` | `Dwindle` |
| Rotate Divider | `Unassigned` | `Dwindle` |
| Swap Sides of Divider | `Unassigned` | `Dwindle` |
| Grow Horizontally / Vertically | `Unassigned` | `Dwindle` |
| Shrink Horizontally / Vertically | `Unassigned` | `Dwindle` |
| Make Tile Larger / Make Tile Smaller | `Unassigned` | `Dwindle` |
| Open Next Window on the Left / on the Right / Above / Below | `Unassigned` | `Dwindle` |
| Cancel Next Window Placement | `Unassigned` | `Dwindle` |
| Raise All Floating Windows | `Option + Shift + R` | `Shared` |
| Toggle Floating/Tiled Focus | `Unassigned` | `Shared` |
| Rescue Off-Screen Floating Windows | `Unassigned` | `Shared` |
| Toggle Focused Window Floating | `Unassigned` | `Shared` |
| Toggle Scratchpad 1-10 Assignment for Focused Window | `Unassigned` | `Shared` |
| Toggle Scratchpad 1-10 | `Unassigned` | `Shared` |
| Toggle Workspace Layout | `Option + Shift + L` | `Shared` |

**Fit 2 Columns or Rows**, for example, tells Niri how many columns or rows to fit on screen. It changes the saved **Visible columns** setting even if you run it from Dwindle.

**Give Tile Its Own Side** puts one tile on one side of the workspace and all the other tiles on the other. **Rotate Divider** turns the nearest divider. **Swap Sides of Divider** exchanges everything on its two sides.

## Columns and Stacks

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Swap Places Left / Right | `Control + Option + Shift + Left / Right Arrow` | `Shared` |
| Swap Places Up / Down | `Unassigned` | `Shared` |
| Switch Between Stack and Tabs | `Option + T` | `Niri` |
| Toggle Full Width or Height | `Option + Shift + F` | `Niri` |
| Fill Free Space | `Control + Option + F` | `Niri` |
| Move Column or Row to First / Last Position | `Control + Option + Home / End` | `Niri` |
| Move Column or Row to Position 1-9 | `Unassigned` | `Niri` |
| Less Room in Stack / More Room in Stack | `Option + Shift + -` / `Option + Shift + =` | `Niri` |
| Shrink Column or Row / Grow Column or Row | `Unassigned` | `Niri` |
| Reset Size in Stack | `Control + Option + R` | `Niri` |
| Next / Previous Column or Row Size | `Unassigned` | `Niri` |
| Next / Previous Size in Stack | `Unassigned` | `Niri` |
| Center Column or Row | `Unassigned` | `Niri` |
| Align Left or Bottom / Align Right or Top | `Unassigned` | `Niri` |
| Center Visible Columns or Rows | `Unassigned` | `Niri` |
| Turn Off Automatic Centering / Always Center Column or Row / Center Column or Row When Needed | `Unassigned` | `Shared` |

**Align Left or Bottom** and **Align Right or Top** line up a column with the left or right edge, or a row with the bottom or top edge. You can use either command once even with **The window you’re in** set to **Always**.

The three automatic centering shortcuts change the saved global Niri setting. See the [Luau recipe for keeping two columns side by side](/config/init-luau/#recipes).

In Niri, **Swap Places** exchanges whole columns to the left and right, or whole rows up and down when the display shows rows. In Dwindle, all four directions exchange tiles, including their tabs. These commands stay on the current display.

**Toggle Full Width or Height** gives a Niri column the full width or a row the full height. Press again to restore its previous size. **Fill Free Space** expands a column into the available space. It uses the full height for a row and the full width for an always-centered column.

The Command Palette also offers **Stack or Unstack Left (Down in Rows)** and **Stack or Unstack Right (Up in Rows)**. These always request a stack move, even when stacking is off. They have no shortcut rows. Their `omniwmctl` names are unchanged.

## Dwindle Groups

Dwindle groups use the existing Focus and Move bindings, so there are no separate group shortcuts to memorize. Only the active member occupies the tile; the other members stay hidden and the clickable tab rail shows their order.

| Goal | Default Shortcut | Behavior |
|------|------------------|----------|
| Focus another tile | `Option + Arrow Keys` | Left / Right are always spatial. Up / Down are spatial for a singleton tile. |
| Select the next / previous tab | `Option + Down / Up Arrow` | Within a group, Down advances and Up goes back. At the group edge OmniWM tries a spatial tile, then the configured monitor transition, and wraps locally only when neither exit succeeds. |
| Join a singleton into a tile or group | `Option + Shift + Arrow Keys` | Joins the focused singleton with the touching tile in that direction. With no tile on that side, moves the singleton to that edge of the workspace, where it takes half the space. |
| Extract the active tab | `Option + Shift + Arrow Keys` | When the focused tile is grouped, extracts only its active tab onto the requested side. |
| Move the complete tile or group | `Control + Option + Shift + Left / Right Arrow` | `Swap Places Left` and `Swap Places Right` exchange whole tiles. Up and Down start unassigned. |
| Select an exact tab | Click its tab rail item | Reveals and focuses that member without changing the group order. |

Moving a tab directly from one existing group into another is intentionally a two-step operation: extract it first, then move the resulting singleton toward the destination group. A singleton uses the normal cross-monitor Move behavior only when its tile already covers that whole workspace edge; otherwise the first press moves it to that edge within the workspace and a second press crosses. A rejected group mutation does not fall through to tile swapping or monitor movement.

The unassigned advanced actions are available in Settings > Shortcuts. `Focus Next / Previous Window (Wrap)` always wraps within the active Niri column or Dwindle group. `Move Window to Previous / Next Position` changes the active member's position by one without wrapping. In Overview, **Move** and **Swap Places** act on the chosen window. Use **Move…** to pick an exact destination.

## Quake Terminal (Inside Terminal)

These are the default shortcuts inside the [Quake Terminal](/features/quake-terminal/). Customize tab and pane shortcuts in your [Ghostty configuration](/features/quake-terminal/#inside-terminal-shortcuts).

| Action | Default Shortcut |
|--------|----------|
| New Tab | `Cmd + T` |
| Close Tab | `Cmd + W` |
| Next Tab | `Cmd + Shift + ]` |
| Previous Tab | `Cmd + Shift + [` |
| Next Tab (Alt) | `Ctrl + Tab` |
| Previous Tab (Alt) | `Ctrl + Shift + Tab` |
| Select Tab 1-9 | `Cmd + 1-9` |
| Split Pane (Horizontal) | `Cmd + D` |
| Split Pane (Vertical) | `Cmd + Shift + D` |
| Close Pane | `Cmd + Shift + W` |
| Equalize Splits | `Cmd + Shift + =` |
| Navigate Pane | `Cmd + Option + Arrow Keys` |
