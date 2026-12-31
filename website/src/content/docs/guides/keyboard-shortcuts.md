---
title: Keyboard Shortcuts
description: Every default OmniWM hotkey, the layout legend, Hyper setup, and shortcut conflict troubleshooting.
sidebar:
  order: 5
---

## Customization and the Hyper modifier

All global shortcuts are customizable in **Settings > Shortcuts**. A shortcut can also be an extra mouse button, alone or with modifiers: click the shortcut, then press the button over it. OmniWM consumes a bound press, so the app under the pointer does not also receive it, and a button used by the Hyper key or Overview must be unassigned there first. `Hyper` is the literal `Control + Option + Shift + Command` chord by default; which modifiers make up `Hyper` is configurable in Settings > Shortcuts (for example, exclude `Shift` to keep `Hyper + Shift + …` free for extra bindings). Changing the combination retargets every shortcut that currently resolves to `Hyper` onto the new one, so the shortcut list updates in place as you toggle the modifiers.

Optionally pick a **Hyper key** — a single key (Caps Lock, F13–F20, or a left- or right-side modifier) or an extra mouse button that acts as `Hyper` while held (this needs the Input Monitoring permission). Leave the trigger as `None` if you already produce `Hyper` another way, such as a Karabiner Elements remap.

If you use Caps Lock for Hyper, turn off **Toggle Caps Lock on Tap** in **Settings > Shortcuts > Hyper key** to prevent accidental capitalization. You can also set [`general.capsLockTapEnabled`](/config/settings-reference/#general) to `false`.

With the setting on, releasing Caps Lock in under 300 ms toggles it even if you press Shift or click the left or right mouse button. Pressing a non-modifier key, the middle mouse button or an extra mouse button cancels the tap. Hyper shortcuts work with either setting.

Settings > Shortcuts lists all actions that can be assigned a shortcut, including advanced actions.

An overlapping [`init.luau` shortcut](/config/init-luau/#rules-and-shortcuts-two-homes) takes precedence over a saved global shortcut or mode key. The saved chord or mode key stays visible with a note that `init.luau` overrides it. Assignments without an overlap, including mouse buttons, keep working.

Saved shortcuts keep their keys when OmniWM updates. macOS starts a diagnostic capture on Control + Option + Shift + Command + Comma (**Hyper + Comma** with the default Hyper). Clear or reassign **Open Settings** if it uses that chord.

## Keyboard modes

Keyboard modes help when OmniWM shortcuts clash with app shortcuts. Their actions — **Pause or Resume Shortcuts**, **Begin Prefix**, **Enter or Leave Window Mode**, and **Leave Keyboard Mode** — are unassigned by default; assign them in Settings > Shortcuts.

- **Pause** hands every OmniWM shortcut except Pause and Leave Keyboard Mode, when assigned, to the focused app, so `Option + 3` types `#` again. Press it again to resume, or set [`pauseTimeoutSeconds`](/config/settings-reference/#keyboardmodes) to resume automatically. Use it for Screen Sharing, remote desktops, and virtual machines.
- **Prefix** works like tmux: press the prefix shortcut, then a *mode key*. The mode key runs its action and OmniWM returns to normal. Move and resize actions can be repeated by pressing their mode key again within half a second. Escape, or a key without an action, cancels the prefix; an OmniWM shortcut or a key with Command, Control, or Option ends it and follows normal shortcut routing.
- **Window mode** keeps mode keys active until you press Escape. Keys without an action are ignored while it is on; OmniWM shortcuts and keys with Command, Control, or Option keep working.

Mode keys are a single key, optionally with `Shift`, set per action with [`modeKey`](/config/settings-reference/#hotkeys). They act only after the prefix or inside Window mode, so a plain `H` still reaches your editor at all other times. To reach an action only through the prefix, clear its direct shortcut and keep its mode key. Prefix and Window mode need the Input Monitoring permission and stay off while Secure Input is on or the screen is locked.

While a mode is on, a pill at the bottom of every display names it. In Prefix and Window mode, the display you were working on also lists the mode keys above the pill. The focused window's border turns amber for Pause and green for Prefix and Window mode, and the menu bar shows the mode's name. On the workspace bar, the OmniWM button gains a matching chip; custom Luau widgets can read `ctx.data.bar.style.keyboardMode`. To resume shortcuts, cancel a prefix or leave the current mode, click the button in the colored strip at the top of the OmniWM menu. **Resume shortcuts** in Settings > Shortcuts sets the Pause timeout. Once Begin Prefix or Enter or Leave Window Mode has a shortcut, assignable global commands there get a **Mode Key** button, except for the keyboard-mode actions.

To show a notice when the mode changes, add this to `init.luau`. OmniWM uses Hyprland’s event name, `keybinds.submap`, for its keyboard modes. The event’s `name` is `normal`, `paused`, `prefix` or `window`.

```lua
local wm = omniwm
wm.on("keybinds.submap", function(e: ConfigSubmapEvent)
    wm.notify("Keyboard mode: " .. e.name)
end)
```

## When a shortcut does not fire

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
| Move Focused Column to Workspace 1-9 | `Unassigned` | `Niri` |
| Move Focused Column to Workspace Up | `Control + Option + Shift + Page Up` | `Niri` |
| Move Focused Column to Workspace Down | `Control + Option + Shift + Page Down` | `Niri` |

Creating workspace 10 or higher adds its Switch, Move, and Move Column actions to **Settings > Shortcuts** as `Unassigned`. The rows disappear when the workspace is removed.

Turn on **Settings > Workspaces > The same shortcut again goes back** ([`workspaceAutoBackAndForth`](/config/settings-reference/#general)) to make pressing the shortcut of the workspace you are on return to the previous one, as i3 and AeroSpace do.

Turn off **Settings > Workspaces > After the last one comes the first** ([`workspaceSwitchWrapAround`](/config/settings-reference/#general)) to stop the sequential shortcuts at the first and last workspace on the current monitor.

## Focus

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Focus Left / Right / Up / Down | `Option + Arrow Keys` | `Shared` |
| Focus Next / Previous Window (Wrap) | `Unassigned` | `Shared` |
| Focus First / Last Window in Column | `Unassigned` | `Niri` |
| Focus Window or Workspace Down / Up | `Unassigned` | `Niri` |
| Focus Previously Focused Window | `Option + Tab` | `Shared` |
| Traverse Backward | `Unassigned` | `Niri` |
| Traverse Forward | `Unassigned` | `Niri` |
| Focus First Column | `Option + Home` | `Niri` |
| Focus Last Column | `Option + End` | `Niri` |
| Focus Column 1-9 | `Control + Option + 1-9` | `Niri` |
| Focus Window 1-9 in Column | `Unassigned` | `Niri` |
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
| Pull Top Window from Next Column into Focused Column | `Unassigned` | `Niri` |
| Push Bottom Window from Focused Column into New Column | `Unassigned` | `Niri` |

The pull action treats the focused column as the destination and does nothing when there is no next column. The push action moves the bottom window from the focused column into a new following column. Neither action wraps, and there is no pull-from-previous action.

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

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Toggle OmniWM Fullscreen | `Option + Return` | `Shared` |
| Toggle Native Fullscreen | `Unassigned` | `Shared` |
| Balance Sizes | `Option + Shift + B` | `Shared` |
| Set Visible Containers to Off / 1-5 | `Unassigned` | `Shared` |
| Cycle Size Forward | `Option + .` | `Shared` |
| Cycle Size Backward | `Option + ,` | `Shared` |
| Move to Root | `Unassigned` | `Dwindle` |
| Toggle Split | `Unassigned` | `Dwindle` |
| Swap Split | `Unassigned` | `Dwindle` |
| Grow Horizontally / Vertically | `Unassigned` | `Dwindle` |
| Shrink Horizontally / Vertically | `Unassigned` | `Dwindle` |
| Grow / Shrink Focused Window | `Unassigned` | `Dwindle` |
| Preselect Left / Right / Up / Down | `Unassigned` | `Dwindle` |
| Clear Preselection | `Unassigned` | `Dwindle` |
| Raise All Floating Windows | `Option + Shift + R` | `Shared` |
| Toggle Floating/Tiled Focus | `Unassigned` | `Shared` |
| Rescue Off-Screen Floating Windows | `Unassigned` | `Shared` |
| Toggle Focused Window Floating | `Unassigned` | `Shared` |
| Toggle Scratchpad 1-10 Assignment for Focused Window | `Unassigned` | `Shared` |
| Toggle Scratchpad 1-10 | `Unassigned` | `Shared` |
| Toggle Workspace Layout | `Option + Shift + L` | `Shared` |

## Container and Column

| Action | Default Shortcut | Layout |
|--------|------------------|--------|
| Move Container Left / Right | `Control + Option + Shift + Left / Right Arrow` | `Shared` |
| Move Container Up / Down | `Unassigned` | `Dwindle` |
| Toggle Tabbed Mode for Focused Column | `Option + T` | `Niri` |
| Toggle Container Full Primary Span | `Option + Shift + F` | `Niri` |
| Expand Container to Available Primary Span | `Control + Option + F` | `Niri` |
| Move Focused Column to First / Last Position | `Control + Option + Home / End` | `Niri` |
| Move Focused Column to Position 1-9 | `Unassigned` | `Niri` |
| Shrink / Grow Container Primary Span | `Option + -` / `Option + =` | `Niri` |
| Shrink / Grow Window Secondary Span | `Option + Shift + -` / `Option + Shift + =` | `Niri` |
| Shrink / Grow Window Primary Span | `Unassigned` | `Niri` |
| Reset Window Secondary Span | `Control + Option + R` | `Niri` |
| Cycle Window Primary Span Forward / Backward | `Unassigned` | `Niri` |
| Cycle Window Secondary Span Forward / Backward | `Unassigned` | `Niri` |
| Center Focused Column | `Unassigned` | `Niri` |
| Align Focused Column Left / Right | `Unassigned` | `Niri` |
| Center Visible Columns | `Unassigned` | `Niri` |
| Center Focused Column: Never / Always / On Overflow | `Unassigned` | `Shared` |

The Align Focused Column shortcuts move the selected column once. They work with **The window you’re in** set to **Always**. In a vertical strip, left aligns to the bottom and right aligns to the top.

The three mode shortcuts change the saved global Niri setting. See the [Luau recipe for keeping two columns side by side](/config/init-luau/#recipes).

Niri and Dwindle grow/shrink actions default to 5% per step. Change **One key press resizes by** in Settings > Windows or set `niri.resizeStepPercent` or `dwindle.resizeStepPercent` in `settings.luau` (1–100). Explicit `omniwmctl` size arguments keep their specified amounts.

`Consume or Expel Window Left / Right` exist as automation-only actions. They are reachable from `omniwmctl` but never appear in Settings > Shortcuts, because they intentionally cannot be bound to a shortcut.

The daily `Focus` and `Move` shortcuts adapt to the active layout and Niri orientation. In horizontal Niri orientation, `Move Left / Right` consumes or expels across columns while `Move Up / Down` reorders within a column. Vertical orientation rotates those roles: `Move Up / Down` consumes or expels across rows while `Move Left / Right` reorders within a row.

## Dwindle Groups

Dwindle groups use the existing Focus and Move bindings, so there are no separate group shortcuts to memorize. Only the active member occupies the tile; the other members stay hidden and the clickable tab rail shows their order.

| Goal | Default Shortcut | Behavior |
|------|------------------|----------|
| Focus another tile | `Option + Arrow Keys` | Left / Right are always spatial. Up / Down are spatial for a singleton tile. |
| Select the next / previous tab | `Option + Down / Up Arrow` | Within a group, Down advances and Up goes back. At the group edge OmniWM tries a spatial tile, then the configured monitor transition, and wraps locally only when neither exit succeeds. |
| Join a singleton into a tile or group | `Option + Shift + Arrow Keys` | Joins the focused singleton with the touching tile in that direction. With no tile on that side, moves the singleton to that edge of the workspace, where it takes half the space. |
| Extract the active tab | `Option + Shift + Arrow Keys` | When the focused tile is grouped, extracts only its active tab onto the requested side. |
| Move the complete tile or group | `Control + Option + Shift + Left / Right Arrow` | `Move Container` swaps the whole structure. Up / Down are advanced, unassigned Dwindle actions. |
| Select an exact tab | Click its tab rail item | Reveals and focuses that member without changing the group order. |

Moving a tab directly from one existing group into another is intentionally a two-step operation: extract it first, then move the resulting singleton toward the destination group. A singleton uses the normal cross-monitor Move behavior only when its tile already covers that whole workspace edge; otherwise the first press moves it to that edge within the workspace and a second press crosses. A rejected group mutation does not fall through to tile swapping or monitor movement.

The unassigned advanced actions are available in Settings > Shortcuts. `Focus Next / Previous Window (Wrap)` always wraps within the active Niri column or Dwindle group. `Move Window to Previous / Next Position` changes the active member's position by one without wrapping. `Move Container` is the whole-structure escape hatch and never transfers to another monitor at a workspace edge. Dwindle join/extract and Move Container operations are intentionally unavailable while Overview is open; leave Overview before changing a Dwindle tree.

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
