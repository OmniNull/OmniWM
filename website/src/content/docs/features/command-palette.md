---
title: Command Palette
description: Search windows, app menus, clipboard history, OmniWM commands, applications, and files from one keyboard-driven palette.
sidebar:
  order: 2
---

Open the palette with `Control + Option + P` (configurable with the other [keyboard shortcuts](/guides/keyboard-shortcuts/)) and search windows, app menus, clipboard history, OmniWM commands, applications, or files from one shared surface.

## One search for everything

Type a few letters and the palette looks through your windows, apps, OmniWM’s commands and files together. The best three matches come first as **Top Hits**, then one group per category.

The six round buttons beside the field narrow the search to one category, and so does the **…** menu after you started typing. Each category has a key too, as long as the field is empty:

- **Windows** — `Cmd + 1`
- **Menu** — `Cmd + 2`
- **Clipboard** — `Cmd + 3`
- **Commands** — `Cmd + 4`
- **Launcher** — `Cmd + 5`
- **Files** — `Cmd + 6`

While you type, `Cmd + 1` to `Cmd + 3` open the top hits instead. Inside a category these keys always switch, and `Tab` and `Shift + Tab` go through the categories. The digits on the keypad work as well. To search everything again, press `Backspace` in the empty field or choose **Everything** in the **…** menu.

Starting in 0.9.8, new setups search everything at once. If you updated and your palette still opens in the category you used last, turn on **Search everything at once** in **Settings > Palette**, or set `commandPalette.unifiedSearch = true` in `settings.luau`. Turn it off to go back. The commands **Command Palette: Windows** through **Command Palette: Files** always open one category, whether you give them a key or run them from IPC, an OmniShell launcher widget or Commands.

- **Searched modes** decide which modes unified search covers and the order of their groups. The defaults are Windows, Launcher, Commands, and Files. Menu reads the frontmost app's menus each time the palette opens. Clipboard needs clipboard history turned on.
- Before you type, unified search lists windows in focus-history order, as Windows mode does. When Windows is not a searched mode, the palette stays collapsed until you type, even with **Show results right away** on.
- Results appear as up to three **Top Hits**, followed by one group per searched mode. Each group shows at most five rows. A **Show all in …** row opens that mode with the same query when it has more results. A top hit does not appear again in its group.
- Top hits learn from what you pick. Picking a result after typing a query remembers it for that query, and it then ranks first whenever you type the start of that query again. Results you picked more often come first, then the most recent pick. A learned result only appears while its mode still returns it. Any remaining slots go to the closest title matches, with ties broken by your mode order. A remembered window stands for its app and brings back that app's most recently focused window. Apps and files learn from the Launcher's launch history, so a launch from Launcher or Files mode counts too. Clipboard picks are never remembered. **Clear Pick History** in Settings forgets the windows, commands, and menu items unified search learned; Launcher keeps its launch history.
- `Enter`, `Shift + Enter`, and `Cmd + Enter` do what they do in the selected row's own mode. `Cmd + 1`, `Cmd + 2`, and `Cmd + 3` open the first, second, and third top hit. The window mark chords work only while a window row is selected. `Up` / `Down` move through every row and wrap around, and `Tab` / `Shift + Tab` jump to the next or previous group.
- Apps and files answer a little later than the rest, files last. Until you move the selection it stays on the first row, and `Enter` or `Cmd + 1` to `Cmd + 3` wait only while a better match could still come there. Files come after windows, apps and commands with a matching title, so they rarely make you wait. Drag Files to the top in **Settings > Palette** if you want them first. After you move the selection, late results leave it where it is, and `Enter` acts right away. If new results drop the row you moved to, the selection goes back to following the first row. While you keep typing, the previous apps and files stay until the new ones replace them.

## Palette shortcuts

Edit or clear these shortcuts in **Settings > Shortcuts > Command Palette**. The keys shown here are the defaults. These rows control the open palette. Its global opening shortcuts have separate rows.

The palette reserves its configured chords while open. If a global shortcut shares a chord, Settings shows a note and the global shortcut resumes when the palette closes. Mode selection and Unified Search top hits can share chords because they apply in different views. Recording a new chord replaces the action’s default and its aliases. Reset restores both.

## Navigating results

The palette opens with only its search field, except in Launcher and Files. Typing shows the results. To see them as soon as the palette opens in every mode, turn on **Show results right away** in **Settings > Palette**, or set `commandPalette.openExpanded = true` in `settings.luau`.

- `Up` / `Down` move the selection. `Control + P` / `Control + N` do the same in every mode, including unified search. In Launcher and Files grids they move between rows, and `Left` / `Right` move within a row once results are focused.
- `Enter` activates the selected result.
- In Windows mode, `Shift + Enter` summons the selected window to the right of the focused one when available, or moves it into an empty current workspace, including floating windows. Floating windows cannot be summoned right.
- In Launcher and Files, `Cmd + R`, `Cmd + Return` or `Cmd + Keypad Enter` reveals an app or file target in Finder.
- In Launcher and Files, type `/` to choose a filter with `Left` / `Right`, then press `Tab` or `Enter`. In an empty field, `Backspace` clears the filter first, then goes back to searching everything.
- In Files, `Cmd + Y` toggles the selected file's preview. `Space` opens or closes Quick Look once results are focused, for example after pressing `Down`.
- `Escape` closes an open file preview first, or dismisses the palette when no preview is open.

When the palette opens or expands under the pointer, the cursor and hover highlight stay hidden until you move the pointer. Return activates the keyboard selection. You can still click a row without moving first.

Windows from macOS-hidden apps remain searchable and carry a **Hidden** badge; selecting one unhides its app and focuses that exact window. In Menu mode, results always show keyboard shortcuts when available.

## Window marks

In Windows mode, **Mark selected window** (`Control + Option + Shift + M`) names the selected result, and **Remove mark** (`Control + Option + Shift + R`) removes one of its marks. Marks appear beside windows and match searches by name. Names are unique across windows and last until the window closes or OmniWM quits. Separate global set/remove actions default to **Unassigned** in [Settings > Shortcuts](/guides/keyboard-shortcuts/#focus).

## OmniWM commands

Commands mode lists OmniWM actions by category, including actions without a shortcut. Each row shows the layout it supports and its current shortcut, or **Unassigned** / **No shortcut** when none is available. Type to search across command names, related terms, and shortcuts; results then appear in relevance order without category headings.

You can skip letters or words in a command name. For example, `center row` finds **Center Column or Row**. These matches appear after direct matches for the text you typed. When you search everything, you can skip words but not letters, so unrelated commands stay out of the way.

**Rename Workspace** renames the active workspace when it's one of your configured workspaces: it opens the workspace bar's rename field, or a small dialog when no bar is shown. Workspaces Overview creates on the fly can't be renamed.

Select a compatible command and press `Enter` to run it. Commands that require a different layout remain visible with a dimmed row and cannot be run until that layout is active.

**Unreleased** (available when building from `main`): the **System** commands are **Lock Screen**, **Sleep**, **Log Out…**, **Restart Mac…**, **Shut Down Mac…** and **Empty Trash…**. They have no shortcut until you give them one. macOS asks before it logs out, restarts or shuts down. OmniWM asks before it empties your Trash, which deletes everything in it for good. The Trash of other drives stays as it is.

## Launcher

Launcher combines applications and saved commands or scripts. Its filters are **All**, **Apps**, **Saved**, and **CLI Tools**. All searches apps and saved entries together; automatically discovered CLI tools appear only in CLI Tools. Apps has the existing grid/list view and category filters. A small dot below an app’s icon means the app is running, here and when you search everything (**Unreleased**, available when building from `main`).

Use the **Add** menu to add an Application, Command, or Script, or open **Settings > Launcher** to manage entries. Give an entry a name, then choose its working folder, terminal, and shell. **Advanced Options** contains search keywords, entry type, and a custom shell executable. Commands support Nushell, fish, zsh, and Bash; command text uses the selected shell's syntax. Scripts can use their shebang or an explicit interpreter. Add arguments individually to preserve spaces and quotation marks, and choose a working directory when needed.

**Run Now** runs the current saved-entry draft while keeping the editor open; **Save** persists your edits. The one-off CLI flow keeps **Run** and **Save Entry** separate. Removing a saved entry asks for confirmation and leaves app and script files on disk.

Each entry can use the default terminal, the built-in Ghostty Quake Terminal, Terminal, Ghostty, iTerm2, kitty, or Background execution. Terminal commands open fresh sessions with output retained after completion. The built-in choice requires the Ghostty Quake provider to be enabled. Terminal and iTerm2 may request macOS Automation access. Background runs show their completion, exit status, and bounded output in Launcher settings.

CLI discovers executable files from the selected shell's PATH, with standard Homebrew/Nix locations and configured extra folders included. Select a result to set arguments, directory, and terminal, then Run or Save Entry. Shell aliases and functions are not listed as CLI executables. Refresh Launcher after changing shell startup configuration or installing tools.

App discovery combines macOS's registered app catalog with standard app folders, active Nix profile application directories, and folders added in Launcher settings. Default Homebrew cask, nix-darwin, and Home Manager app folders are covered, including symlinks and Finder aliases. Homebrew formula apps kept only inside a keg need an added app folder or saved app entry. OmniWM scans these selected locations rather than traversing the Nix store or Homebrew Cellar.

`Enter` opens an app or runs a saved entry. A running app focuses its recent managed window. Saved entries offer Edit and Remove in their context menu. The existing `applications` IPC mode name still opens Launcher.

For declarative entries and execution defaults, see the [Launcher settings reference](/config/settings-reference/#launcher).

### Application actions

Select an app in Launcher or unified search and press `Cmd + K`. In unified search, you can also select an open window and press `Cmd + K` for its app's actions. `Return` on the window itself still focuses that window.

Type to filter actions, move with the result keys, then press `Return` or click an action. `Escape` or `Cmd + K` takes you back to the same search and selection.

You can open the app, show it in Finder, copy the app itself, or copy its path, name or bundle identifier when available. Running apps also offer **Hide**, **Quit**, **Restart** and **Force Quit**. An app without a Dock icon, such as a menu bar app, offers all of them except **Hide**. OmniWM excludes itself and protected system apps from these controls. Restart asks the app to quit normally. OmniWM reopens it when macOS reports that the selected app has exited. If it stays open for 30 seconds, the restart request expires.

**Force Quit** (**Unreleased**, available when building from `main`) stops an app that no longer responds. It asks you to confirm first, because the app loses unsaved changes.

To change the shortcut, edit **Application Actions** in **Settings > Shortcuts > Command Palette**.

## Files

Files opens as a browse grid, with a remembered grid/list choice. Type to search the macOS metadata index, use type chips to narrow results, and press `Enter` to open or `Cmd + Enter` to reveal the selection. Before typing, Files shows recent documents and, when the local prediction cache is readable, suggested documents.

Typed app/file searches use the available macOS Spotlight ranking integration. Without a query, app browsing lists suggestions and apps alphabetically.

## How search ranks results

Window search uses substring matching with tiered ranking. Mark-name matches rank first, followed by window title, app name, and workspace name. Typing part of the literal word "hidden" surfaces windows of hidden apps. Title, app, and workspace matches closer to the start rank higher; ties and mark matches retain the window list's order.

With no search, windows use focus history, then app name and title, with hidden apps last.

## Clipboard history

Clipboard history is off by default. Open Clipboard mode (`Cmd + 3`) and click **Enable**, or set `clipboard.historyEnabled = true` in `settings.luau`.

History retains text, rich text, HTML, images, file references, and safe native formats within the [configured limits](/config/settings-reference/#clipboard). Items marked concealed, transient, or autogenerated, including recognized password-manager markers, are skipped. You can add exact pasteboard type identifiers to `clipboard.ignoredTypes` to exclude more content.

In Clipboard mode, `Enter` or a row click copies the selected entry. `Shift + Enter` and the row's **Paste** button paste into the previous app when that target is still available. **Unreleased** (available when building from `main`): to paste with `Enter` and copy with `Shift + Enter` instead, turn on **Paste with Enter** in **Settings > Palette**. That also applies to clipboard results when you search everything. Clicks stay the same. The row menu offers **Paste Without Formatting** for text, Pin/Unpin, and Delete. The selected entry has a scrollable preview. Clear removes unpinned history; pinned entries remain until deleted.

History is deduplicated — copying identical content again updates the existing entry and moves it to the top instead of creating a duplicate. Entries are written with owner-only file permissions to OmniWM's state directory (`${XDG_STATE_HOME:-$HOME/.local/state}/omniwm`), outside dotfile-oriented config storage.

## Menu Anywhere

`Control + Option + M` opens the frontmost app's menus at your cursor. Available items depend on what the app exposes through macOS Accessibility. Use `Up` and `Down` to move through the items. Menu Anywhere also uses your [palette shortcuts](#palette-shortcuts) for **Next result** and **Previous result**. Changing either shortcut affects both menus and the palette. The native arrow keys still work if you clear these shortcuts.
