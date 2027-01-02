---
title: Keyboard Shortcuts
description: Choose Arrow keys or Vim keys, learn the shortcuts, and change them in Settings.
sidebar:
  order: 5
---

## Choose your keys

Starting in 0.9.8, choose **Arrow keys** or **Vim keys** on the **OmniWM is ready** page. They differ only in the keys for the four directions. Click **See all shortcuts…** to preview yours.

Hold **Control + Option** and press a key from the table. Many keys do something related when you add **Shift**.

| Press | On its own | With Shift |
| --- | --- | --- |
| An arrow, or H, J, K, L with Vim keys | Focus the window in that direction | Move the window there, or join the two |
| 1–9 | Go to workspace 1–9 | Send the window there |
| Tab | Go back to the last workspace | |
| Return | Fill the screen or return to the layout | Full width of a column or height of a row (Columns) |
| W | Switch between stack and tabs (Columns) | Switch the workspace between Columns and Splits |
| S | Next size | Previous size |
| Minus or Equal | Make the window smaller or larger | |
| B | Balance the sizes | |
| F | Float or tile the window | Go to the floating windows and back |
| P | Open the Command Palette | |
| T | Show or hide the Quake Terminal | |
| O | Show or hide Overview | |
| M | Open the app’s menu at the pointer | |
| Z | Undo a window change | Redo it |

To **swap places** with the window beside you, hold **Control + Option + Command** and press a direction. It’s the same if you hold **Option** alone, because browsers use Option + Command + an arrow to switch tabs.

For example, **Control + Option + Shift + 2** sends the window to workspace 2. [Practice focusing and moving windows in your browser](/playground/).

**Hold** can also be **Option** alone. This can take over characters you type, such as @ or brackets. With Arrow keys, it also takes over Option + Left Arrow and Option + Right Arrow, which normally move by a word in text.

With **Option** alone, **Option + Tab** returns to the last workspace. If you use the [Window Switcher](/features/window-switcher/), set its Option + Tab shortcut to **Off** to keep this key for workspaces.

OmniWM picks the letter keys when you apply a set. If all 26 letters are available outside the number row, it uses those letters. Otherwise it uses US positions. Numbers, Minus and Equal keep their positions. **Settings → Shortcuts** shows your keys.

## Change your shortcuts

In **Settings → Shortcuts → Keyboard → Shortcut set**, choose a set and what to hold. Review what changes, which commands lose a shortcut and which of your own keys stay. Click **Use This Set**. You can undo the change. Turn off **Keyboard shortcuts** here to use the mouse alone.

**Updating from before 0.9.8?** Your keys stay as they were until you choose a set. See the [earlier shortcuts](#earlier-shortcuts) below. If you’re switching apps, see [Coming from Another App](/guides/coming-from-another-app/).

## Customization and the Hyper modifier

To use one key for **Control + Option**, keep **Hold** on **Control + Option**. In **Settings → Shortcuts → Keyboard → Hyper key**, choose **Caps Lock**. Under **Hyper modifiers**, turn off **Shift** and **Command**. Leave **Control** and **Option** on.

Now hold Caps Lock and press Right Arrow or, with Vim keys, L. Add Shift to move the window, or Command to swap places. A quick tap on Caps Lock alone still switches capitals. To stop that, turn off **Switch capitals with a tap** on the same page (**Unreleased**, available when building from `main`). Hyper can pause during [Secure Input](#secure-input).

Hyper starts as Control + Option + Shift + Command. Changing **Hyper modifiers** also changes your own Hyper shortcuts. Check the list after changing them. You can use F13–F20, a left or right modifier, or an extra mouse button for Hyper. Choose **None** if another app already handles it.

To assign an extra mouse button to a command, click the shortcut and press the button over it. You can hold modifiers too. A button used by Hyper or Overview must be freed there first. The app under the pointer won’t receive a bound press.

**Settings → Shortcuts** lists the actions you can bind. Open a shortcut to see how it works. If you remember an action by an older name, search for that name here or in the Command Palette.

An overlapping [`init.luau` shortcut](/config/init-luau/#rules-and-shortcuts-two-homes) takes precedence over a saved global shortcut or mode key. The saved chord or mode key stays visible with a note that `init.luau` overrides it. Assignments without an overlap, including mouse buttons, keep working.

macOS starts a diagnostic capture on Control + Option + Shift + Command + Comma (**Hyper + Comma** with the default Hyper). Clear or reassign **Open Settings** if it uses that chord.

## Keyboard modes

Keyboard modes help when OmniWM shortcuts clash with app shortcuts. Their actions — **Pause or Resume Shortcuts**, **Begin Prefix**, **Enter or Leave Window Mode**, and **Leave Keyboard Mode** — are unassigned by default; assign them in Settings > Shortcuts.

- **Pause** hands every OmniWM shortcut except Pause and Leave Keyboard Mode, when assigned, to the focused app, so you can type characters such as # with Option + 3 on a British keyboard. Press it again to resume, or set [`pauseTimeoutSeconds`](/config/settings-reference/#keyboardmodes) to resume automatically. Use it for Screen Sharing, remote desktops, and virtual machines.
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

The tables below list commands, including ones you can assign yourself. For names to use in `settings.luau`, see [action IDs and key names](/guides/coming-from-another-app/#action-ids-and-key-names).

- `Shared` works in any active layout.
- `Niri` works only when the active workspace uses Columns (Niri).
- `Dwindle` works only when the active workspace uses Splits (Dwindle).

## Workspace

| Action | Layout |
| --- | --- |
| Switch to Workspace 1-9 | `Shared` |
| Move Focused Window to Workspace 1-9 | `Shared` |
| Switch to Workspace Slot 1-9 (position on the current monitor) | `Shared` |
| Move Focused Window to Workspace Slot 1-9 (position on the current monitor) | `Shared` |
| Switch to Last Active Workspace | `Shared` |
| Switch to Next Workspace | `Shared` |
| Switch to Previous Workspace (Sequential) | `Shared` |
| Move Focused Window to Workspace Up | `Shared` |
| Move Focused Window to Workspace Down | `Shared` |
| Move Column or Row to Workspace 1-9 | `Niri` |
| Move Column or Row to Workspace Up | `Niri` |
| Move Column or Row to Workspace Down | `Niri` |

Creating workspace 10 or higher adds its Switch, Move, and Move Column or Row actions to **Settings > Shortcuts** as `Unassigned`. The rows disappear when the workspace is removed.

Turn on **Settings → Workspaces and Displays → The same shortcut again goes back** to return to your previous workspace when you press the current workspace’s shortcut again. In the file, set [`workspaceAutoBackAndForth`](/config/settings-reference/#general) to `true`.

Turn off **Settings → Workspaces and Displays → After the last one comes the first** ([`workspaceSwitchWrapAround`](/config/settings-reference/#general)) to stop the sequential shortcuts at the first and last workspace on the current monitor.

## Focus

| Action | Layout |
| --- | --- |
| Focus Left / Right / Up / Down | `Shared` |
| Focus Next / Previous Window (Wrap) | `Shared` |
| Focus First / Last Window in Stack | `Niri` |
| Focus Window or Workspace Down / Up | `Niri` |
| Focus Previously Focused Window | `Shared` |
| Focus Down or Left | `Niri` |
| Focus Up or Right | `Niri` |
| Focus First Column or Row | `Niri` |
| Focus Last Column or Row | `Niri` |
| Focus Column or Row 1-9 | `Niri` |
| Focus Window 1-9 in Stack | `Niri` |
| Toggle Command Palette | `Shared` |
| Open Menu Anywhere | `Shared` |
| Open Settings | `Shared` |
| Set Mark on Focused Window | `Shared` |
| Remove Mark from Focused Window | `Shared` |
| Close Focused Window | `Shared` |
| Toggle Dim Inactive Windows | `Shared` |
| Toggle Workspace Bar | `Shared` |
| Toggle Hidden Icons Panel | `Shared` |
| Toggle Quake Terminal | `Shared` |
| Toggle Overview | `Shared` |
| Toggle System Stats | `Shared` |
| Volume Up | `Shared` |
| Volume Down | `Shared` |
| Mute or Unmute Volume | `Shared` |
| Play or Pause Media | `Shared` |
| Next Track | `Shared` |
| Previous Track | `Shared` |
| Toggle `<drawer or widget>` | `Shared` |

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

| Action | Layout |
| --- | --- |
| Move Left / Right / Up / Down | `Shared` |
| Move Window to Previous / Next Position | `Shared` |
| Move Window Down or to Workspace Down / Up or to Workspace Up | `Niri` |
| Pull a Window from the Next Stack | `Niri` |
| Move a Window to a New Stack | `Niri` |

For two side-by-side windows, try moving the left window to the right with **Control + Option + Shift + Right Arrow**. With Vim keys, use **Control + Option + Shift + L**.

- **Niri** normally stacks the windows so you can see both. Moving one out gives it a column of its own. If stacking is off or the windows cannot fit, the columns can swap instead. Up and Down reorder windows in a column. With rows, Up and Down move between rows and Left and Right reorder windows within a row.
- **Dwindle** puts the windows in one tile as tabs. Only the active tab is visible. Repeat the move to give that tab a tile of its own.
- To exchange whole columns or tiles, press **Control + Option + Command + Right Arrow**, or L with Vim keys. Groups stay together.

**Pull a Window from the Next Stack** takes the top window of the next column or the rightmost window of the next row. **Move a Window to a New Stack** moves the bottom window of this column or the leftmost window of this row into a new one. Neither wraps.

## Monitor

| Action | Layout |
| --- | --- |
| Focus Next Monitor in Order | `Shared` |
| Focus Previous Monitor in Order | `Shared` |
| Focus Last Active Monitor | `Shared` |
| Move Workspace to Monitor on Left / Right / Above / Below | `Shared` |
| Move Focused Window to Monitor on Left / Right / Above / Below | `Shared` |

The workspace-to-monitor actions target the active workspace and intentionally use the same temporary runtime override as `omniwmctl workspace move-to-monitor --force`. They do not rewrite the workspace's Home Monitor or swap workspaces, and unsafe fullscreen, hidden-app, scratchpad, or focus states still block the move.

The window-to-monitor actions send the focused window directly to the current workspace on the adjacent routed display, independently of **At the edge, windows move to the next display**. They do not wrap when no monitor exists in that direction. **Follow a window you send to another workspace** controls whether focus follows the window; when it is off, you remain in the source workspace.

## Layout

**Make Window Larger** and **Make Window Smaller** use the step you set for each layout under **Settings > Windows > One key press resizes by**. Both start at 5 percentage points. You can also set `niri.resizeStepPercent` and `dwindle.resizeStepPercent` from 1 to 100 in `settings.luau`. Explicit `omniwmctl` size arguments keep their own amounts.

- In **Niri**, resize the whole column or row. To resize one window within a stack, assign keys to **More Room in Stack** and **Less Room in Stack**.
- In **Dwindle**, move the tile’s nearest divider. All tabs resize together. **Make Tile Larger** and **Make Tile Smaller** do the same in Dwindle only. **Settings > Shortcuts** lists them separately once they have a key. Searching by an older name also finds the shared command.

| Action | Layout |
| --- | --- |
| Toggle OmniWM Fullscreen | `Shared` |
| Toggle Native Fullscreen | `Shared` |
| Balance Sizes | `Shared` |
| Undo / Redo | `Shared` |
| Make Window Larger | `Shared` |
| Make Window Smaller | `Shared` |
| Turn Off Automatic Fit / Fit 1 Column or Row / Fit 2–5 Columns or Rows | `Shared` |
| Next Size | `Shared` |
| Previous Size | `Shared` |
| Give Tile Its Own Side | `Dwindle` |
| Rotate Divider | `Dwindle` |
| Swap Sides of Divider | `Dwindle` |
| Grow Horizontally / Vertically | `Dwindle` |
| Shrink Horizontally / Vertically | `Dwindle` |
| Make Tile Larger / Make Tile Smaller | `Dwindle` |
| Open Next Window on the Left / on the Right / Above / Below | `Dwindle` |
| Cancel Next Window Placement | `Dwindle` |
| Raise All Floating Windows | `Shared` |
| Toggle Floating/Tiled Focus | `Shared` |
| Rescue Off-Screen Floating Windows | `Shared` |
| Toggle Focused Window Floating | `Shared` |
| Toggle Scratchpad 1-10 Assignment for Focused Window | `Shared` |
| Toggle Scratchpad 1-10 | `Shared` |
| Toggle Workspace Layout | `Shared` |

**Fit 2 Columns or Rows**, for example, tells Niri how many columns or rows to fit on screen. It changes the saved **Visible columns** setting even if you run it from Dwindle.

**Give Tile Its Own Side** puts one tile on one side of the workspace and all the other tiles on the other. **Rotate Divider** turns the nearest divider. **Swap Sides of Divider** exchanges everything on its two sides.

## Columns and Stacks

| Action | Layout |
| --- | --- |
| Swap Places Left / Right | `Shared` |
| Swap Places Up / Down | `Shared` |
| Switch Between Stack and Tabs | `Niri` |
| Toggle Full Width or Height | `Niri` |
| Fill Free Space | `Niri` |
| Move Column or Row to First / Last Position | `Niri` |
| Move Column or Row to Position 1-9 | `Niri` |
| Less Room in Stack / More Room in Stack | `Niri` |
| Shrink Column or Row / Grow Column or Row | `Niri` |
| Reset Size in Stack | `Niri` |
| Next / Previous Column or Row Size | `Niri` |
| Next / Previous Size in Stack | `Niri` |
| Center Column or Row | `Niri` |
| Align Left or Bottom / Align Right or Top | `Niri` |
| Center Visible Columns or Rows | `Niri` |
| Turn Off Automatic Centering / Always Center Column or Row / Center Column or Row When Needed | `Shared` |

**Align Left or Bottom** and **Align Right or Top** line up a column with the left or right edge, or a row with the bottom or top edge. You can use either command once even with **The window you’re in** set to **Always**.

The three automatic centering shortcuts change the saved global Niri setting. See the [Luau recipe for keeping two columns side by side](/config/init-luau/#recipes).

**Toggle Floating/Tiled Focus** goes to the floating windows of the workspace you’re in, brings all of them to the front, and takes you back the next time. **Raise All Floating Windows** covers every workspace you can see.

**Toggle Workspace Layout** switches the workspace between Columns and Splits and saves the choice.

In Niri, **Swap Places** exchanges whole columns to the left and right, or whole rows up and down when the display shows rows. In Dwindle, all four directions exchange tiles, including their tabs. These commands stay on the current display.

**Toggle Full Width or Height** gives a Niri column the full width or a row the full height. Press again to restore its previous size. **Fill Free Space** expands a column into the available space. It uses the full height for a row and the full width for an always-centered column.

The Command Palette also offers **Stack or Unstack Left (Down in Rows)** and **Stack or Unstack Right (Up in Rows)**. These always request a stack move, even when stacking is off. They have no shortcut rows. Their `omniwmctl` names are unchanged.

## Dwindle Groups

Dwindle groups use the existing Focus and Move bindings, so there are no separate group shortcuts to memorize. Only the active member occupies the tile; the other members stay hidden and the clickable tab rail shows their order.

| Goal | Command | Behavior |
|------|------------------|----------|
| Focus another tile | Focus in a direction | Left / Right are always spatial. Up / Down are spatial for a singleton tile. |
| Select the next / previous tab | Focus Down / Up | Within a group, Down advances and Up goes back. At the group edge OmniWM tries a spatial tile, then the configured monitor transition, and wraps locally only when neither exit succeeds. |
| Join a singleton into a tile or group | Move in a direction | Joins the focused singleton with the touching tile in that direction. With no tile on that side, moves the singleton to that edge of the workspace, where it takes half the space. |
| Extract the active tab | Move in a direction | When the focused tile is grouped, extracts only its active tab onto the requested side. |
| Move the complete tile or group | Swap Places | Hold Control + Option + Command and press a direction. The tabs move together. |
| Select an exact tab | Click its tab rail item | Reveals and focuses that member without changing the group order. |

Moving a tab directly from one existing group into another is intentionally a two-step operation: extract it first, then move the resulting singleton toward the destination group. A singleton uses the normal cross-monitor Move behavior only when its tile already covers that whole workspace edge; otherwise the first press moves it to that edge within the workspace and a second press crosses. A rejected group mutation does not fall through to tile swapping or monitor movement.

The unassigned advanced actions are available in Settings > Shortcuts. `Focus Next / Previous Window (Wrap)` always wraps within the active Niri column or Dwindle group. `Move Window to Previous / Next Position` changes the active member's position by one without wrapping. In Overview, **Move** and **Swap Places** act on the chosen window. Use **Move…** to pick an exact destination.

## Quake Terminal (Inside Terminal)

These are the default shortcuts inside the [Quake Terminal](/features/quake-terminal/). Customize tab and pane shortcuts in your [Ghostty configuration](/features/quake-terminal/#inside-terminal-shortcuts).

| Action | Default Shortcut |
|--------|----------|
| New Tab | `Command + T` |
| Close Tab | `Command + W` |
| Next Tab | `Command + Shift + ]` |
| Previous Tab | `Command + Shift + [` |
| Next Tab (Alt) | `Control + Tab` |
| Previous Tab (Alt) | `Control + Shift + Tab` |
| Select Tab 1-9 | `Command + 1-9` |
| Split Pane (Horizontal) | `Command + D` |
| Split Pane (Vertical) | `Command + Shift + D` |
| Close Pane | `Command + Shift + W` |
| Equalize Splits | `Command + Shift + =` |
| Navigate Pane | `Command + Option + Arrow Keys` |

## System

**Unreleased** (available when building from `main`).

| Action | Layout |
| --- | --- |
| Empty Trash… | `Shared` |
| Lock Screen | `Shared` |
| Sleep | `Shared` |
| Log Out… | `Shared` |
| Restart Mac… | `Shared` |
| Shut Down Mac… | `Shared` |

These start without a key. macOS’s own keys still work, such as `Control + Command + Q` for Lock Screen.

## Earlier shortcuts

<details>
<summary>Default global shortcuts before 0.9.8</summary>

Updating keeps your shortcuts. These were the standard keys. Quick Setup and your own changes may have given you different ones. Check **Settings → Shortcuts** to see what’s active.

| Action | Earlier shortcut |
| --- | --- |
| Focus a window | Option + an arrow |
| Move a window | Option + Shift + an arrow |
| Focus Previously Focused Window | Option + Tab |
| Switch to Workspace 1–9 | Option + 1–9 |
| Move Focused Window to Workspace 1–9 | Option + Shift + 1–9 |
| Switch to Last Active Workspace | Control + Option + Tab |
| Move Focused Window to Workspace Up or Down | Control + Option + Shift + Up or Down Arrow |
| Move Column or Row to Workspace Up or Down | Control + Option + Shift + Page Up or Page Down |
| Focus Next Monitor in Order | Control + Command + Tab |
| Focus Last Active Monitor | Control + Command + Grave |
| Focus First or Last Column or Row | Option + Home or End |
| Focus Column or Row 1–9 | Control + Option + 1–9 |
| Move Column or Row to First or Last Position | Control + Option + Home or End |
| Swap Places Left or Right | Control + Option + Shift + Left or Right Arrow |
| Switch Between Stack and Tabs | Option + T |
| Toggle OmniWM Fullscreen | Option + Return |
| Toggle Full Width or Height | Option + Shift + F |
| Fill Free Space | Control + Option + F |
| Make Window Smaller or Larger | Option + Minus or Equal |
| Less Room or More Room in Stack | Option + Shift + Minus or Equal |
| Reset Size in Stack | Control + Option + R |
| Next or Previous Size | Option + Period or Comma |
| Balance Sizes | Option + Shift + B |
| Raise All Floating Windows | Option + Shift + R |
| Toggle Workspace Layout | Option + Shift + L |
| Toggle Command Palette | Control + Option + Space |
| Toggle Quake Terminal | Option + Grave |
| Toggle Overview | Option + Shift + O |
| Open Menu Anywhere | Control + Option + M |
| Undo | Option + Command + Z |
| Redo | Option + Shift + Command + Z |

</details>
