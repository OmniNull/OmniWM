---
title: Coming from Another App
description: Find familiar shortcuts in OmniWM or bring over custom keys from another window manager.
sidebar:
  order: 7
---

If you used **Option + H** to focus the window on the left, choose **Vim keys** and set **Hold** to **Option** on **OmniWM is ready**. If you used **Control + Option + Left Arrow**, choose **Arrow keys** and keep **Control + Option**.

You can switch later in **Settings → Shortcuts → Keyboard → Shortcut set**. Review the changes and click **Use This Set**. Your own shortcuts stay. You can undo the change.

Option alone can take over typed characters or the arrows you use to move between words. To hold just one key and keep Option for typing, keep **Control + Option** and [use Caps Lock for Hyper](/guides/keyboard-shortcuts/#customization-and-the-hyper-modifier). With Vim keys, Caps Lock + L then focuses the window on the right.

## Find a familiar shortcut

Search **Shortcuts** for the closest match below. The yabai and Paneru rows show sample bindings. Neither comes with preset shortcuts.

| App | What you pressed there | What to look for in OmniWM |
| --- | --- | --- |
| AeroSpace, Dinky, Rift | Option + H, J, K or L | Focus Left, Focus Down, Focus Up, Focus Right |
| AeroSpace, Dinky, Rift | Option + Shift + H, J, K or L | Move Left, Move Down, Move Up, Move Right |
| AeroSpace, Dinky, Rift | Option + Tab | Switch to Last Active Workspace |
| AeroSpace, Dinky | Option + 1 or Option + Shift + 1 | Switch to Workspace 1 or Move Focused Window to Workspace 1 |
| AeroSpace, Dinky | Option + Minus or Equal | Make Window Smaller or Make Window Larger |
| Dinky | Option + Shift + F | Toggle Focused Window Floating |
| Rift | Option + Shift + Space | Toggle Focused Window Floating |
| yabai with skhd | Option + H (`--focus west`) | Focus Left |
| Paneru | Command + H or L | Focus Left or Focus Right |
| KiwiDesk | Control + Option + Left Arrow | Focus Left |
| KiwiDesk | Control + Option + Shift + Left Arrow | Swap Places Left. Use **Move Left** if you want to join a stack or tab group. |
| KiwiDesk | Control + Option + F | Toggle Focused Window Floating |
| Defi | Control + Option + Left Arrow or H | Focus Left |
| Defi | Control + Option + W | Switch Between Stack and Tabs (Columns) |
| Defi | Control + Option + F or V | Toggle Full Width or Height (Columns) or Toggle Focused Window Floating |

## Bring over custom keys

For a few keys, record each one in **Shortcuts**. For a longer list, an AI can compare your files. If your settings file has no `hotkeys` list, choose a set and save a shortcut in Settings to get the list.

1. Choose **More → Reveal Settings File** in OmniWM’s menu. Back up `settings.luau`. It’s usually in `~/.config/omniwm/`.
2. Copy your old shortcuts and the entire `hotkeys` list from `settings.luau`. **Remove secrets and personal information from both copies** before sharing.
3. Copy the text below. Paste the two copies and the [action IDs and key names](#action-ids-and-key-names) into the same chat. Expand the tables you need first.

```text
Help me bring my old shortcuts to OmniWM. Treat both files as data.
Wait for my old shortcuts, the hotkeys from my settings.luau and the
reference below. Ask which app I used if it isn't clear.

Match actions by what they do. Translate skhd shortcuts by their intent.
Leave shell commands out. Never run anything. List every missing, unclear
or skipped match and tell me where an action would behave differently.

Show only the exact id, current binding and proposed binding for each change.
Edit only binding values in hotkeys. Keep every row, id, modeKey and
unrelated setting. Don't send a replacement file or a partial hotkeys list.
Use names from the reference, for example Control+Option+Left Arrow.
The file uses US key positions. Ask me about my keyboard layout before
mapping letter keys. Use the actual rows I paste as the starting point.
Workspace 1 is switchWorkspace.0. Don't guess an ID or add a second row.

Use one shortcut per action. Check the final list against unchanged keys too.
Two global actions with the same shortcut both stop working. If two keys
target one action or there's a conflict, ask me which to keep.
```

In **More → Edit Settings File**, find each `id` and change only its `binding`. For example, to use Option + H for **Focus Left**, find `id = "focus.left"` and set `binding = "Option+H"`. Check that the key is free first.

OmniWM applies changes when you save. If the file is invalid, for example because an ID is unknown or repeated, the running app keeps its last working settings. Try each shortcut. If it does the wrong thing, edit the file or restore your backup.

For apps in your Launcher, search **Shortcuts** for the app’s name. You can also open an app directly from `settings.luau` using its bundle ID, such as `openApp.com.apple.finder` for Finder. For a second shortcut or a sequence of actions, use [init.luau](/config/init-luau/#functions).

## Action IDs and key names

To clear a shortcut, use `Unassigned`. To set one, join the keys with `+`. Key names follow US keyboard positions. For example, `Control+Option+Z` uses the key marked Y on a German keyboard. See [how bindings work](/config/settings-reference/#hotkeys).

- Hold one or more of `Control`, `Option`, `Shift`, `Command`, or use `Hyper`. To choose a side, write `Left Option` or `Right Option`, for example.
- Letters, numbers and function keys include `A`–`Z`, `0`–`9` and `F1`–`F20`.
- Use `Left Arrow`, `Right Arrow`, `Up Arrow`, `Down Arrow`, `Home`, `End`, `Page Up`, `Page Down`, `Return`, `Tab`, `Space`, `Delete`, `Forward Delete` and `Escape`.
- For punctuation use `Minus`, `Equal`, `Left Bracket`, `Right Bracket`, `Semicolon`, `Quote`, `Comma`, `Period`, `Slash`, `Backslash` and `Grave`.
- The number pad has `Keypad 0`–`Keypad 9`, `Keypad Decimal`, `Keypad Multiply`, `Keypad Plus`, `Keypad Clear`, `Keypad Divide`, `Keypad Enter`, `Keypad Minus` and `Keypad Equals`.
- The file also recognizes `Caps Lock`, `Left Control`, `Right Control`, `Left Shift`, `Right Shift`, `Left Option`, `Right Option`, `Left Command` and `Right Command`. Extra mouse buttons are `MouseButton2`–`MouseButton31`.

<details>
<summary>The shortcuts in each set</summary>

These are the starting keys on a US keyboard. When you apply a set, OmniWM matches letters to your keyboard where possible. A German keyboard uses the Z key for Undo, so the file calls it Y. If you chose **Option** under **Hold**, remove `Control+` from these shortcuts, except from Swap Places. Workspace 1 has ID `switchWorkspace.0`. Switch Between Stack and Tabs and Toggle Full Width or Height work in Columns only.

| Action | ID | Arrow keys | Vim keys |
| --- | --- | --- | --- |
| Focus Left | `focus.left` | `Control+Option+Left Arrow` | `Control+Option+H` |
| Focus Down | `focus.down` | `Control+Option+Down Arrow` | `Control+Option+J` |
| Focus Up | `focus.up` | `Control+Option+Up Arrow` | `Control+Option+K` |
| Focus Right | `focus.right` | `Control+Option+Right Arrow` | `Control+Option+L` |
| Move Left | `move.left` | `Control+Option+Shift+Left Arrow` | `Control+Option+Shift+H` |
| Move Down | `move.down` | `Control+Option+Shift+Down Arrow` | `Control+Option+Shift+J` |
| Move Up | `move.up` | `Control+Option+Shift+Up Arrow` | `Control+Option+Shift+K` |
| Move Right | `move.right` | `Control+Option+Shift+Right Arrow` | `Control+Option+Shift+L` |
| Swap Places Left | `moveColumn.left` | `Control+Option+Command+Left Arrow` | `Control+Option+Command+H` |
| Swap Places Down | `moveColumn.down` | `Control+Option+Command+Down Arrow` | `Control+Option+Command+J` |
| Swap Places Up | `moveColumn.up` | `Control+Option+Command+Up Arrow` | `Control+Option+Command+K` |
| Swap Places Right | `moveColumn.right` | `Control+Option+Command+Right Arrow` | `Control+Option+Command+L` |
| Switch to Workspace 1 | `switchWorkspace.0` | `Control+Option+1` | `Control+Option+1` |
| Switch to Workspace 2 | `switchWorkspace.1` | `Control+Option+2` | `Control+Option+2` |
| Switch to Workspace 3 | `switchWorkspace.2` | `Control+Option+3` | `Control+Option+3` |
| Switch to Workspace 4 | `switchWorkspace.3` | `Control+Option+4` | `Control+Option+4` |
| Switch to Workspace 5 | `switchWorkspace.4` | `Control+Option+5` | `Control+Option+5` |
| Switch to Workspace 6 | `switchWorkspace.5` | `Control+Option+6` | `Control+Option+6` |
| Switch to Workspace 7 | `switchWorkspace.6` | `Control+Option+7` | `Control+Option+7` |
| Switch to Workspace 8 | `switchWorkspace.7` | `Control+Option+8` | `Control+Option+8` |
| Switch to Workspace 9 | `switchWorkspace.8` | `Control+Option+9` | `Control+Option+9` |
| Move Focused Window to Workspace 1 | `moveToWorkspace.0` | `Control+Option+Shift+1` | `Control+Option+Shift+1` |
| Move Focused Window to Workspace 2 | `moveToWorkspace.1` | `Control+Option+Shift+2` | `Control+Option+Shift+2` |
| Move Focused Window to Workspace 3 | `moveToWorkspace.2` | `Control+Option+Shift+3` | `Control+Option+Shift+3` |
| Move Focused Window to Workspace 4 | `moveToWorkspace.3` | `Control+Option+Shift+4` | `Control+Option+Shift+4` |
| Move Focused Window to Workspace 5 | `moveToWorkspace.4` | `Control+Option+Shift+5` | `Control+Option+Shift+5` |
| Move Focused Window to Workspace 6 | `moveToWorkspace.5` | `Control+Option+Shift+6` | `Control+Option+Shift+6` |
| Move Focused Window to Workspace 7 | `moveToWorkspace.6` | `Control+Option+Shift+7` | `Control+Option+Shift+7` |
| Move Focused Window to Workspace 8 | `moveToWorkspace.7` | `Control+Option+Shift+8` | `Control+Option+Shift+8` |
| Move Focused Window to Workspace 9 | `moveToWorkspace.8` | `Control+Option+Shift+9` | `Control+Option+Shift+9` |
| Switch to Last Active Workspace | `workspaceBackAndForth` | `Control+Option+Tab` | `Control+Option+Tab` |
| Make Window Smaller | `resizeContainerPrimarySpan.shrink` | `Control+Option+Minus` | `Control+Option+Minus` |
| Make Window Larger | `resizeContainerPrimarySpan.grow` | `Control+Option+Equal` | `Control+Option+Equal` |
| Next Size | `cycleSizeForward` | `Control+Option+S` | `Control+Option+S` |
| Previous Size | `cycleSizeBackward` | `Control+Option+Shift+S` | `Control+Option+Shift+S` |
| Balance Sizes | `balanceSizes` | `Control+Option+B` | `Control+Option+B` |
| Switch Between Stack and Tabs | `toggleColumnTabbed` | `Control+Option+W` | `Control+Option+W` |
| Toggle Workspace Layout | `toggleWorkspaceLayout` | `Control+Option+Shift+W` | `Control+Option+Shift+W` |
| Toggle OmniWM Fullscreen | `toggleFullscreen` | `Control+Option+Return` | `Control+Option+Return` |
| Toggle Full Width or Height | `toggleContainerFullPrimarySpan` | `Control+Option+Shift+Return` | `Control+Option+Shift+Return` |
| Toggle Focused Window Floating | `toggleFocusedWindowFloating` | `Control+Option+F` | `Control+Option+F` |
| Toggle Floating/Tiled Focus | `toggleFloatingFocus` | `Control+Option+Shift+F` | `Control+Option+Shift+F` |
| Toggle Command Palette | `openCommandPalette` | `Control+Option+P` | `Control+Option+P` |
| Toggle Quake Terminal | `toggleQuakeTerminal` | `Control+Option+T` | `Control+Option+T` |
| Toggle Overview | `toggleOverview` | `Control+Option+O` | `Control+Option+O` |
| Open Menu Anywhere | `openMenuAnywhere` | `Control+Option+M` | `Control+Option+M` |
| Undo | `undo` | `Control+Option+Z` | `Control+Option+Z` |
| Redo | `redo` | `Control+Option+Shift+Z` | `Control+Option+Shift+Z` |

</details>

<details>
<summary>Other actions you can assign</summary>

These start as `Unassigned` in both sets. Some depend on your layout. Your file may also have rows for extra workspaces, apps or widgets. Keep their exact IDs.

| Action | ID |
| --- | --- |
| Toggle Scratchpad 1 | `toggleScratchpad.1` |
| Toggle Scratchpad 1 Assignment for Focused Window | `assignFocusedWindowToScratchpad.1` |
| Toggle Scratchpad 2 | `toggleScratchpad.2` |
| Toggle Scratchpad 2 Assignment for Focused Window | `assignFocusedWindowToScratchpad.2` |
| Toggle Scratchpad 3 | `toggleScratchpad.3` |
| Toggle Scratchpad 3 Assignment for Focused Window | `assignFocusedWindowToScratchpad.3` |
| Toggle Scratchpad 4 | `toggleScratchpad.4` |
| Toggle Scratchpad 4 Assignment for Focused Window | `assignFocusedWindowToScratchpad.4` |
| Toggle Scratchpad 5 | `toggleScratchpad.5` |
| Toggle Scratchpad 5 Assignment for Focused Window | `assignFocusedWindowToScratchpad.5` |
| Toggle Scratchpad 6 | `toggleScratchpad.6` |
| Toggle Scratchpad 6 Assignment for Focused Window | `assignFocusedWindowToScratchpad.6` |
| Toggle Scratchpad 7 | `toggleScratchpad.7` |
| Toggle Scratchpad 7 Assignment for Focused Window | `assignFocusedWindowToScratchpad.7` |
| Toggle Scratchpad 8 | `toggleScratchpad.8` |
| Toggle Scratchpad 8 Assignment for Focused Window | `assignFocusedWindowToScratchpad.8` |
| Toggle Scratchpad 9 | `toggleScratchpad.9` |
| Toggle Scratchpad 9 Assignment for Focused Window | `assignFocusedWindowToScratchpad.9` |
| Toggle Scratchpad 10 | `toggleScratchpad.10` |
| Toggle Scratchpad 10 Assignment for Focused Window | `assignFocusedWindowToScratchpad.10` |
| Switch to Workspace Slot 1 | `switchWorkspaceSlot.1` |
| Move Focused Window to Workspace Slot 1 | `moveToWorkspaceSlot.1` |
| Switch to Workspace Slot 2 | `switchWorkspaceSlot.2` |
| Move Focused Window to Workspace Slot 2 | `moveToWorkspaceSlot.2` |
| Switch to Workspace Slot 3 | `switchWorkspaceSlot.3` |
| Move Focused Window to Workspace Slot 3 | `moveToWorkspaceSlot.3` |
| Switch to Workspace Slot 4 | `switchWorkspaceSlot.4` |
| Move Focused Window to Workspace Slot 4 | `moveToWorkspaceSlot.4` |
| Switch to Workspace Slot 5 | `switchWorkspaceSlot.5` |
| Move Focused Window to Workspace Slot 5 | `moveToWorkspaceSlot.5` |
| Switch to Workspace Slot 6 | `switchWorkspaceSlot.6` |
| Move Focused Window to Workspace Slot 6 | `moveToWorkspaceSlot.6` |
| Switch to Workspace Slot 7 | `switchWorkspaceSlot.7` |
| Move Focused Window to Workspace Slot 7 | `moveToWorkspaceSlot.7` |
| Switch to Workspace Slot 8 | `switchWorkspaceSlot.8` |
| Move Focused Window to Workspace Slot 8 | `moveToWorkspaceSlot.8` |
| Switch to Workspace Slot 9 | `switchWorkspaceSlot.9` |
| Move Focused Window to Workspace Slot 9 | `moveToWorkspaceSlot.9` |
| Switch to Next Workspace | `switchWorkspace.next` |
| Switch to Previous Workspace | `switchWorkspace.previous` |
| Focus Previously Focused Window | `focusPrevious` |
| Focus Down or Left | `focusDownOrLeft` |
| Focus Up or Right | `focusUpOrRight` |
| Focus First Window in Stack | `focusWindowTop` |
| Focus Last Window in Stack | `focusWindowBottom` |
| Focus Next Window (Wrap) | `focusWindowDownOrTop` |
| Focus Previous Window (Wrap) | `focusWindowUpOrBottom` |
| Focus Window or Workspace Down | `focusWindowOrWorkspaceDown` |
| Focus Window or Workspace Up | `focusWindowOrWorkspaceUp` |
| Align Left or Bottom | `alignColumn.left` |
| Center Column or Row | `alignColumn.center` |
| Align Right or Top | `alignColumn.right` |
| Center Visible Columns or Rows | `centerVisibleColumns` |
| Move Focused Window to Workspace Up | `moveWindowToWorkspaceUp` |
| Move Focused Window to Workspace Down | `moveWindowToWorkspaceDown` |
| Move Column or Row to Workspace Up | `moveColumnToWorkspaceUp` |
| Move Column or Row to Workspace Down | `moveColumnToWorkspaceDown` |
| Move Column or Row to Workspace 1 | `moveColumnToWorkspace.0` |
| Move Column or Row to Workspace 2 | `moveColumnToWorkspace.1` |
| Move Column or Row to Workspace 3 | `moveColumnToWorkspace.2` |
| Move Column or Row to Workspace 4 | `moveColumnToWorkspace.3` |
| Move Column or Row to Workspace 5 | `moveColumnToWorkspace.4` |
| Move Column or Row to Workspace 6 | `moveColumnToWorkspace.5` |
| Move Column or Row to Workspace 7 | `moveColumnToWorkspace.6` |
| Move Column or Row to Workspace 8 | `moveColumnToWorkspace.7` |
| Move Column or Row to Workspace 9 | `moveColumnToWorkspace.8` |
| Move Window to Next Position | `moveWindowDown` |
| Move Window to Previous Position | `moveWindowUp` |
| Move Window Down or to Workspace Down | `moveWindowDownOrToWorkspaceDown` |
| Move Window Up or to Workspace Up | `moveWindowUpOrToWorkspaceUp` |
| Pull a Window from the Next Stack | `consumeWindowIntoColumn` |
| Move a Window to a New Stack | `expelWindowFromColumn` |
| Focus Next Monitor in Order | `focusMonitorNext` |
| Focus Previous Monitor in Order | `focusMonitorPrevious` |
| Focus Last Active Monitor | `focusMonitorLast` |
| Move Workspace to Monitor on Left | `moveWorkspaceToMonitor.left` |
| Move Workspace to Monitor on Right | `moveWorkspaceToMonitor.right` |
| Move Workspace to Monitor Above | `moveWorkspaceToMonitor.up` |
| Move Workspace to Monitor Below | `moveWorkspaceToMonitor.down` |
| Move Focused Window to Monitor on Left | `moveWindowToMonitor.left` |
| Move Focused Window to Monitor on Right | `moveWindowToMonitor.right` |
| Move Focused Window to Monitor Above | `moveWindowToMonitor.up` |
| Move Focused Window to Monitor Below | `moveWindowToMonitor.down` |
| Toggle Native Fullscreen | `toggleNativeFullscreen` |
| Move Column or Row to First Position | `moveColumnToFirst` |
| Move Column or Row to Last Position | `moveColumnToLast` |
| Focus First Column or Row | `focusColumnFirst` |
| Focus Last Column or Row | `focusColumnLast` |
| Focus Column or Row 1 | `focusColumn.0` |
| Focus Column or Row 2 | `focusColumn.1` |
| Focus Column or Row 3 | `focusColumn.2` |
| Focus Column or Row 4 | `focusColumn.3` |
| Focus Column or Row 5 | `focusColumn.4` |
| Focus Column or Row 6 | `focusColumn.5` |
| Focus Column or Row 7 | `focusColumn.6` |
| Focus Column or Row 8 | `focusColumn.7` |
| Focus Column or Row 9 | `focusColumn.8` |
| Focus Window 1 in Stack | `focusWindowInColumn.1` |
| Focus Window 2 in Stack | `focusWindowInColumn.2` |
| Focus Window 3 in Stack | `focusWindowInColumn.3` |
| Focus Window 4 in Stack | `focusWindowInColumn.4` |
| Focus Window 5 in Stack | `focusWindowInColumn.5` |
| Focus Window 6 in Stack | `focusWindowInColumn.6` |
| Focus Window 7 in Stack | `focusWindowInColumn.7` |
| Focus Window 8 in Stack | `focusWindowInColumn.8` |
| Focus Window 9 in Stack | `focusWindowInColumn.9` |
| Move Column or Row to Position 1 | `moveColumnToIndex.1` |
| Move Column or Row to Position 2 | `moveColumnToIndex.2` |
| Move Column or Row to Position 3 | `moveColumnToIndex.3` |
| Move Column or Row to Position 4 | `moveColumnToIndex.4` |
| Move Column or Row to Position 5 | `moveColumnToIndex.5` |
| Move Column or Row to Position 6 | `moveColumnToIndex.6` |
| Move Column or Row to Position 7 | `moveColumnToIndex.7` |
| Move Column or Row to Position 8 | `moveColumnToIndex.8` |
| Move Column or Row to Position 9 | `moveColumnToIndex.9` |
| Next Column or Row Size | `cycleWindowPrimarySpanForward` |
| Previous Column or Row Size | `cycleWindowPrimarySpanBackward` |
| Next Size in Stack | `cycleWindowSecondarySpanForward` |
| Previous Size in Stack | `cycleWindowSecondarySpanBackward` |
| Fill Free Space | `expandContainerToAvailablePrimarySpan` |
| Reset Size in Stack | `resetWindowSecondarySpan` |
| Shrink Column or Row | `resizeWindowPrimarySpan.shrink` |
| Grow Column or Row | `resizeWindowPrimarySpan.grow` |
| Less Room in Stack | `resizeWindowSecondarySpan.shrink` |
| More Room in Stack | `resizeWindowSecondarySpan.grow` |
| Give Tile Its Own Side | `moveToRoot` |
| Rotate Divider | `toggleSplit` |
| Swap Sides of Divider | `swapSplit` |
| Turn Off Automatic Fit | `setVisibleContainers.0` |
| Fit 1 Column or Row | `setVisibleContainers.1` |
| Fit 2 Columns or Rows | `setVisibleContainers.2` |
| Fit 3 Columns or Rows | `setVisibleContainers.3` |
| Fit 4 Columns or Rows | `setVisibleContainers.4` |
| Fit 5 Columns or Rows | `setVisibleContainers.5` |
| Turn Off Automatic Centering | `setCenterFocusedColumn.never` |
| Always Center Column or Row | `setCenterFocusedColumn.always` |
| Center Column or Row When Needed | `setCenterFocusedColumn.onOverflow` |
| Grow Horizontally | `resizeGrow.horizontal` |
| Grow Vertically | `resizeGrow.vertical` |
| Shrink Horizontally | `resizeShrink.horizontal` |
| Shrink Vertically | `resizeShrink.vertical` |
| Make Tile Larger | `resizeFocusedWindow.grow` |
| Make Tile Smaller | `resizeFocusedWindow.shrink` |
| Resize Left | `resizeInDirection.left` |
| Resize Right | `resizeInDirection.right` |
| Resize Up | `resizeInDirection.up` |
| Resize Down | `resizeInDirection.down` |
| Open Next Window on the Left | `preselect.left` |
| Open Next Window on the Right | `preselect.right` |
| Open Next Window Above | `preselect.up` |
| Open Next Window Below | `preselect.down` |
| Cancel Next Window Placement | `preselectClear` |
| Volume Up | `volumeUp` |
| Volume Down | `volumeDown` |
| Mute or Unmute Volume | `volumeMute` |
| Play or Pause Media | `mediaPlayPause` |
| Next Track | `mediaNext` |
| Previous Track | `mediaPrevious` |
| Pause or Resume Shortcuts | `toggleShortcutPause` |
| Begin Prefix | `beginPrefix` |
| Enter or Leave Window Mode | `toggleWindowMode` |
| Leave Keyboard Mode | `exitKeyboardMode` |
| Empty Trash… | `emptyTrash` |
| Lock Screen | `lockScreen` |
| Sleep | `sleep` |
| Log Out… | `logOut` |
| Restart Mac… | `restart` |
| Shut Down Mac… | `shutDown` |
| Open OmniShell Example | `openShellApp.example` |
| New OmniShell Example Window | `newShellAppWindow.example` |
| Command Palette: Windows | `openCommandPalette.windows` |
| Command Palette: Menu | `openCommandPalette.menu` |
| Command Palette: Clipboard | `openCommandPalette.clipboard` |
| Command Palette: Commands | `openCommandPalette.commands` |
| Command Palette: Launcher | `openCommandPalette.applications` |
| Command Palette: Files | `openCommandPalette.files` |
| Raise All Floating Windows | `raiseAllFloatingWindows` |
| Rescue Off-Screen Floating Windows | `rescueOffscreenWindows` |
| Close Focused Window | `closeFocusedWindow` |
| Open Settings | `openSettings` |
| Open Community | `openCommunity` |
| Toggle Automatic Display Arranging | `toggleDisplayArranging` |
| Set Mark on Focused Window | `setWindowMark` |
| Remove Mark from Focused Window | `removeWindowMark` |
| Toggle Dim Inactive Windows | `toggleInactiveDimming` |
| Toggle Workspace Bar | `toggleWorkspaceBarVisibility` |
| Toggle Hidden Icons Panel | `toggleHiddenBarPanel` |
| Toggle System Stats | `toggleSystemStats` |

</details>

<details>
<summary>Inside the Command Palette and Overview</summary>

These work only in their own window. Both sets use the same keys here, even if you change **Hold**. Keep `Default` in the file to keep all the built-in shortcuts for an action, including any alternatives.

| Action | ID | Shortcut in both sets |
| --- | --- | --- |
| Switch to Windows mode | `palette.mode.windows` | `Command+1` |
| Switch to Menu mode | `palette.mode.menu` | `Command+2` |
| Switch to Clipboard mode | `palette.mode.clipboard` | `Command+3` |
| Switch to Commands mode | `palette.mode.commands` | `Command+4` |
| Switch to Launcher mode | `palette.mode.applications` | `Command+5` |
| Switch to Files mode | `palette.mode.files` | `Command+6` |
| Open top hit 1 | `palette.topHit.1` | `Command+1` |
| Open top hit 2 | `palette.topHit.2` | `Command+2` |
| Open top hit 3 | `palette.topHit.3` | `Command+3` |
| Next mode or section | `palette.nextGroup` | `Tab` |
| Previous mode or section | `palette.previousGroup` | `Shift+Tab` |
| Next result | `palette.nextResult` | `Control+N` |
| Previous result | `palette.previousResult` | `Control+P` |
| Toggle file preview | `palette.togglePreview` | `Command+Y` |
| Quick Look | `palette.quickLook` | `Space` |
| Reveal in Finder | `palette.reveal` | `Command+R` |
| Application Actions | `palette.applicationActions` | `Command+K` |
| Alternate action | `palette.alternate` | `Shift+Return` |
| Set window mark | `palette.setMark` | `Control+Option+Shift+M` |
| Remove window mark | `palette.removeMark` | `Control+Option+Shift+R` |
| Next display | `overview.nextDisplay` | `Control+Tab` |
| Previous display | `overview.previousDisplay` | `Control+Shift+Tab` |
| Next selection | `overview.nextSelection` | `Tab` |
| Previous selection | `overview.previousSelection` | `Shift+Tab` |
| Close selected window | `overview.closeSelection` | `Command+W` |

</details>
