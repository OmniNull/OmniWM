---
title: Configuration
description: Edit settings in the window or in Luau, use formulas and helper files, and recover from an invalid edit.
sidebar:
  order: 1
---

**OmniFlex** is how you configure OmniWM in Luau. Your files live in `~/.config/omniwm/`, or in `$XDG_CONFIG_HOME/omniwm/` when `XDG_CONFIG_HOME` is an absolute path. OmniWM reloads both files when you save.

| File or folder | What it's for | Start here |
| --- | --- | --- |
| `settings.luau` | Window-manager settings shared with the Settings window | [Settings Reference](/config/settings-reference/) |
| `init.luau` | Your own shortcuts, palette commands, event handlers, timers and window rules | [Your first shortcut](/config/init-luau/#your-first-shortcut) |
| `shell/widgets/<name>/` | An OmniShell widget for the bar or an island | [Build your first widget](/omnishell/guides/first-widget/) |
| `shell/<style>/` | An OmniShell style: its palette, bar look and widgets | [Build your first style](/omnishell/guides/first-style/) |
| `apps/<id>/` | An OmniShell app that opens in its own window | [Build an app](/omnishell/guides/apps/) |
| `flex/` | OmniFlex recipes installed from Community, and `recipes.json`, which says which are on | [Recipes from Community](/config/init-luau/#recipes-from-community) |

## settings.luau

The first launch creates `settings.luau` with the default values. The Settings window and your editor work on that same file.

The file returns one Luau table. This small example uses an eight-point inner gap and takes the default values for the other settings:

```lua
--!strict
local settings: OmniWMSettings = {
    gaps = { size = 4 * 2 },
}
return settings
```

You can use local variables, functions and `require("./sizes")` or `require("../shared/sizes")` to load nearby `.luau` files. Each path starts at the folder of the file that calls `require`. Changes to the main file or any loaded helper reload your settings. Shortcuts, events and timers belong in the separate, optional `init.luau`.

To enable editor completion and type checking, open the config folder in luau-lsp, select the standard platform, enable the new solver, and register `omniwm-config.d.luau` as a definitions file. It covers `settings.luau` and `init.luau`. OmniShell widgets and apps use [`omniwm.d.luau`](/omnishell/configuration/development/#modules-and-editor-types).

This VS Code example uses the copy in the app bundle for OmniWM installed in `/Applications`.

```json
{
  "luau-lsp.platform.type": "standard",
  "luau-lsp.fflags.enableNewSolver": true,
  "luau-lsp.types.definitionFiles": { "@omniwm": "/Applications/OmniWM.app/Contents/Resources/OmniWM_OmniWM.bundle/Contents/Resources/omniwm-config.d.luau" }
}
```

OmniWM also copies and updates `omniwm-config.d.luau` next to `settings.luau` at launch. In VS Code you can point `@omniwm` to that copy, normally `~/.config/omniwm/omniwm-config.d.luau`.

The version on `main` is [on GitHub](https://github.com/OmniNull/OmniWM/blob/main/Sources/OmniWM/Resources/omniwm-config.d.luau). Keep the `--!strict` and `OmniWMSettings` annotation shown above. See the [settings reference](/config/settings-reference/) for keys, defaults and examples.

## init.luau

Shortcuts, palette commands, events, timers and window rules go in the optional `init.luau` next to `settings.luau`. The [init.luau Reference](/config/init-luau/) covers its functions, limits and recipes.

### Rules and shortcuts: two homes

- **`settings.luau` and the Settings window** hold the window rules you edit by hand and one shortcut for each action.
- **`init.luau`** holds rules and shortcuts that code builds, such as a rule for each app in a list, and extra key chords for the same actions.
- **Order:** OmniWM applies the Settings rules first, then `init.luau`'s. An `init.luau` rule whose `id` repeats a Settings rule is skipped, and the Settings window marks it **Overridden by Settings**.
- **Script shortcuts take precedence.** An enabled `init.luau` binding takes over any overlapping Settings chord or mode key. The saved assignment stays in Settings and works again when you remove the winning binding. The notice shows the affected chord, the Settings action and the winning file and line, plus the total if several assignments are overridden. Load and callback errors appear first.

## Opening the file

Click OmniWM's status bar icon and use:

- **Reveal Settings File** — shows `settings.luau` in Finder.
- **Edit Settings File** — opens it in your editor.

If you delete the file while OmniWM is running, it keeps the working values and asks you to restore the file. To start over instead, these commands can create a new file with defaults.

## Settings window

The Settings sidebar stays visible during search. Press **Command-F** to focus **Search settings**, use the arrow keys to choose a result, and press Return to open it. **Search Results** in the toolbar restores the previous query and selection. Search accepts labels and, for some controls, aliases and Luau keys such as `gaps.size`.

**Appearance** groups **App & Motion**, **Window Borders**, and **App Theming**. **Overview & Switcher** groups the two window navigation views. **Tools** contains **Command Palette**, **Launcher**, and **Quake Terminal**. **Desktop** contains **Styles & Widgets** and **Menu Bar**. **Network & Permissions** is under **Utilities**.

**Layouts** has **Spacing**, **Niri**, and **Dwindle** tabs. In Spacing, choose **All Displays** for defaults or pick a display to edit its overrides. Values shown as **Inherited** follow the defaults. The preview shows how gaps and margins affect a tiled pair or an OmniWM full-screen window. **App Rules** shows editable `settings.luau` rules and script rules separately, with **Save Rule** and **Revert** for drafts. Clipboard retention limits and scratchpad labels can be edited in the file; clipboard history can be enabled from the [Command Palette's Clipboard mode](/features/command-palette/#clipboard-history).

Settings floats by default. To tile it, turn on **General > Tile Settings Window** and reopen Settings (**Unreleased**, available when building from `main`). It opens on the active workspace and appears in the window switcher, Overview and focus history, and it hides and returns with its workspace like other managed windows. Opening Settings again focuses the existing window. Other OmniWM windows, such as the Command Palette and the Welcome window, stay unmanaged.

**Start at Login** is managed by macOS, and **System-wide Window Corners** changes a macOS preference. Neither is stored in `settings.luau`.

**Settings > Appearance > App & Motion** carries a **System-wide Window Corners** control (macOS 26.4+). It writes the system-wide preference, so it changes standard Mac app windows everywhere — including windows OmniWM does not manage — and apps that draw their own window chrome may ignore it. Affected apps must be fully quit and reopened before the new radius applies.

## Live reload and recovery

- Changing a literal in Settings edits that value in place and preserves surrounding code and comments. A **Code** mark beside a calculated value shows its source line. Click the mark to inspect the expression.
- Editing a calculated value in Settings asks before replacing it. If a function calculates a whole group, the question shows which other values will become fixed. **Cancel** keeps the code. If the source changes while the question is open, the old approval expires.
- A typo such as `gaps.ouetr` or a retired shortcut ID makes OmniWM reject the entire file, including other edits in the same save. While running, it keeps the last working settings, shows the file and line in an error, and blocks saves from the Settings window until you fix the file. **If you start OmniWM with an invalid file, every setting from that file uses its default.** Invalid values and broken helpers follow the same rule.
- A symlink to your dotfiles stays a symlink when Settings writes through it. If the target is read-only, edit its source instead.

## Runtime state lives elsewhere

Volatile runtime state is kept out of the config file so `settings.luau` stays clean for dotfile management. Clipboard history, update-check timestamps, the persisted window restore catalog (including Niri column and Dwindle tree placements), the Quake terminal's custom frame, and the last palette mode live in `${XDG_STATE_HOME:-$HOME/.local/state}/omniwm`. `XDG_STATE_HOME` is honored only when it is an absolute path beginning with `/`; otherwise OmniWM uses `~/.local/state/omniwm`.

The separate **OmniWM Dev** app uses `omniwm-dev` instead of `omniwm` for both its config and state directories. See [Building from Source](/developers/building/) for the development build workflow.

## Dotfiles

To carry your setup to another Mac, commit `settings.luau`, `init.luau`, `shell/`, `apps/` and `flex/` from your config folder. Ignore `.backups/`, `.install-*` and `omniwm-config.d.luau`; OmniWM rewrites the definitions file for the app you run.

Some things stay on each Mac. Values your scripts save with `omniwm.store` live in the state folder. So does the record of which Community recipes you reviewed on that Mac, so on a new Mac each recipe that's on waits in Community for **Review…** before it runs. Saved Allows for Community programs, network hosts and links also ask again on another Mac. You can review them in **Settings > Network & Permissions**.


## What's in the file

The full schema is documented key by key in the [Settings Reference](/config/settings-reference/). At the top level:

| Table / array | Covers |
| --- | --- |
| [`general`](/config/settings-reference/#general) | Hotkeys master switch, Hyper key, default layout, updates, IPC, animations |
| [`focus`](/config/settings-reference/#focus) | Focus-follows-mouse and monitor-edge focus behavior |
| [`mouseWarp`](/config/settings-reference/#mousewarp) | Cursor warping between monitors |
| [`routing`](/config/settings-reference/#routing) | macOS vs. custom routing and saved arrangements per connected display set |
| [`monitors`](/config/settings-reference/#monitors) | Optional ranking that decides which connected display is Main, Secondary, and so on |
| [`gaps`](/config/settings-reference/#gaps) | Inner and outer gaps |
| [`niri`](/config/settings-reference/#niri) | Scrolling (Niri) layout options |
| [`dwindle`](/config/settings-reference/#dwindle) | Dwindle (BSP) layout options |
| [`borders`](/config/settings-reference/#borders) | Focused-window border |
| [`overview`](/config/settings-reference/#overview) | Overview visibility, zoom, input and colors |
| [`windowSwitcher`](/config/settings-reference/#windowswitcher) | Command-Tab / Option-Tab window switcher |
| [`keyboardModes`](/config/settings-reference/#keyboardmodes) | Shortcut pause timeout |
| [`workspaceBar`](/config/settings-reference/#workspacebar) | Workspace bar appearance and behavior |
| [`island`](/config/settings-reference/#island) | Dynamic Island master switch |
| [`gestures`](/config/settings-reference/#gestures) | Mouse and trackpad gestures |
| [`statusBar`](/config/settings-reference/#statusbar) | Menu bar icon extras |
| [`statusMenu`](/config/settings-reference/#statusmenu) | Status menu panel contents |
| [`hiddenBar`](/config/settings-reference/#hiddenbar) | Menu bar icon concealment |
| [`clipboard`](/config/settings-reference/#clipboard) | Clipboard history limits |
| [`launcher`](/config/settings-reference/#launcher) | Saved applications, commands, scripts and CLI launches; execution defaults and discovery folders |
| [`commandPalette`](/config/settings-reference/#commandpalette) | Unified search and the palette modes it covers |
| [`quakeTerminal`](/config/settings-reference/#quaketerminal) | Drop-down terminal |
| [`scratchpads`](/config/settings-reference/#scratchpads) | Scratchpad slot labels |
| [`appearance`](/config/settings-reference/#appearance) | Light/dark appearance of OmniWM's own UI |
| [`shellPermissions`](/config/settings-reference/#shellpermissions) | Remembered OmniShell host/program decisions and built-in service switches |
| [`hotkeys`](/config/settings-reference/#hotkeys) | One entry per assignable action |
| [`workspaces`](/config/settings-reference/#workspaces) | Workspace definitions |
| [`appRules`](/config/settings-reference/#apprules) | Per-app window rules |
| [`monitor*Overrides`](/config/settings-reference/#per-monitor-overrides) | Per-monitor bar, orientation, Niri, Dwindle, and gap overrides |
