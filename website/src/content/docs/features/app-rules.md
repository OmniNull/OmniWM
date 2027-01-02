---
title: App Rules
description: Match windows by app, title, or role and control how OmniWM tiles, places, and sizes them.
sidebar:
  order: 7
---

Click OmniWM’s menu bar icon and choose **More > App Rules**. Rules can match by bundle ID, app-name substring, title substring or regex, and AX role/subrole. When several rules match a window, each setting (layout, destination (workspace or scratchpad), minimum width, minimum height, initial container span, and border placement) comes from the most specific matching rule that sets it. Ties follow list order. A setting left on Automatic, No Override, or turned off adds nothing, so it never erases another rule's value.

## Create a rule from a window

1. Focus the window you want to match, then choose **More > App Rules** in the OmniWM menu.
2. Click **New Rule from Focused Window** below the list of rules. In a narrow window the button says **From Window**.
3. Review the populated app, title, and AX role/subrole matchers. Remove any narrowing matcher you do not want, then choose the rule’s actions.
4. Your choices apply at once. **Undo** or `Command + Z` takes them back.

If the app has no bundle ID, the new rule uses the app name as a substring. Check that the name is specific enough to avoid matching other apps.

It also falls back to the app name when the reported bundle ID has an invalid format. Without a valid ID or an app name, OmniWM cannot create a rule from the window.

For the observed AX values and classification details, click the **ⓘ** beside that button, open **Window details** and use **Copy Debug Dump**. This avoids guessing the role and subrole needed by a precise inclusion rule.

## Structural admission

Rules do not turn every macOS surface into a window OmniWM owns. Structural admission runs first: help tags,
input-method surfaces, and WindowServer children of another window stay unmanaged and cannot be opted in by a
rule. At ordinary WindowServer levels, a closeable, parentless accessory-app `AXWindow` proceeds through normal
classification.

Buttonless accessory roots, prohibited-app roots, non-`AXWindow` roles, and otherwise unsupported AX subroles
require a precise inclusion rule. The rule must identify the app or window, set both `axRole` and `axSubrole` to
the observed values, and choose Tile or Float rather than Automatic. Parentless roots at status-window level or
higher use the same precise shape, but only a user-authored rule can opt them in; built-in rules cannot. For example:

```lua
return {
    appRules = {
        {
            bundleId = "com.example.overlay",
            axRole = "AXWindow",
            axSubrole = "AXStandardWindow",
            layout = "float",
        },
    },
}
```

Use the target's actual bundle ID and AX values. This escape hatch does not admit a parented surface.

macOS keeps focus control of modal dialogs from the Automator workflow runner, including Quick Actions that show a prompt.

### Wine and CrossOver programs

Windows programs running under Wine or CrossOver often report buttonless `AXWindow` / `AXUnknown` windows, which
OmniWM leaves unmanaged by default. A fullscreen game can also sit above the status-window level. To manage such a
program's windows, add a precise rule that matches the program's app name:

```lua
return {
    appRules = {
        {
            bundleId = "",
            appNameSubstring = "Aurora15Connector.exe",
            axRole = "AXWindow",
            axSubrole = "AXUnknown",
            layout = "float",
        },
    },
}
```

Use `layout = "tile"` to tile the window instead. Wine processes usually have no bundle ID, so the rule matches the
app name instead: the `appName` value in the window's debug dump, which **New Rule from Focused Window** fills in
for you. That name is often the `.exe` file name, but it can differ from it. `appNameSubstring = ".exe"` covers every
program whose app name contains `.exe`. A program that CrossOver launches through a helper may report a
`com.codeweavers.CrossOverHelper.*` bundle ID instead. Check the window's debug dump for the actual values.

The rule matches every parentless `AXWindow` / `AXUnknown` window of the program, so it can also catch the program's
own popups. If the main window's title is known and differs from the popups' titles, add `titleSubstring` to narrow
the match.

## Rule actions

- **Window layout (Automatic / Tile / Float / Ignore)** — leave classification automatic, request tiling or floating, or keep OmniWM away from the window.
  When admitting a window or promoting it from Float to Tile, OmniWM uses Float
  if the window has a usable frame and its `AXSize` is read-only or unsupported. A tiling request can wait for another
  read when writability is unknown.
  A manual Tile/Float override wins over a rule's Tile or Float, not over Ignore. Toggling a window's floating state, for example with
  **Toggle Focused Window Floating** or `omniwmctl window toggle-floating <opaque-id>`, sets one, and
  `omniwmctl query windows` shows it as `manualOverride`. `omniwmctl rule apply` keeps the override, with two
  exceptions around scratchpad membership: a window that joins a scratchpad slot is floated and a `forceTile`
  override becomes `forceFloat`; and when the winning rule assigns a workspace, a scratchpad member leaving its
  slot can lose its override before the rules are re-evaluated. When an override wins over a conflicting layout,
  `omniwmctl rule apply` identifies the window and override and continues applying the rule's other effects.
  Toggling a window that has an override removes it, and the window takes its layout from the rules again.
  **Ignore** is **Unreleased** (available when building from `main`). See [Windows OmniWM leaves alone](#windows-omniwm-leaves-alone).
- **Workspace or scratchpad**, a workspace — use a valid workspace assignment as the initial default whenever the matching app currently has no tracked windows. Additional windows open on the workspace active when creation began. Automatic rule reevaluation leaves managed windows in place, while explicit rule application can move them. Readmission, structural replacements, and unique persisted restore matches preserve their existing placement continuity. With **Reopened apps get their place back** on (Settings > Workspaces, off by default), a window reopened by a relaunched app returns to its saved workspace and Niri column width if its title matches or it is the only saved window of its kind, and no other running process of the app already has a window of that kind. While OmniWM keeps running, it can use the departure for two minutes after the app quits. A departure saved during that period can still restore after OmniWM restarts, including after a reboot. This restore takes precedence over the workspace assignment, and the saved width over **App’s own** and **Windows that are already open**. Enable **Apply to every new matching window** to route later
  matching windows to the same workspace when OmniWM starts managing them. Child windows eligible to inherit
  placement from a tracked parent still open on the parent's workspace.
- **Workspace or scratchpad**, a scratchpad — Add each matching window to a [scratchpad](/features/scratchpads/#joining-by-app-rule) slot, 1–10, when OmniWM starts managing it. The picker shows slot labels, but the rule stores the slot number. See [Rule destination](#rule-destination).
- **New column size** (Niri) — start matching resizable windows at 5–100% when they create or claim a new container; the container remains freely resizable afterward.
- **Minimum width** and **Minimum height** — prevent the layout engine from sizing windows below a threshold.
- **Keep matching windows bright** — Keep matching windows at full brightness while [Dim the other windows](/features/dim-inactive-windows/) is on. Any matching rule with it turned on exempts the window.
- **Focus border** — draw the focus border above or just under matching windows instead of following **Settings > Border > Draw it above the windows**, which applies when no matching rule sets a placement. Below: the window's shadow can dim the border. Drawing below keeps the border from triggering Webex's floating mini window. Above: the settled border draws above the window's shadow; Webex may switch to its floating mini window while the meeting is focused.
- **Pass keys to app** — Record global keyboard shortcuts that go to the app while a matching window has focus. For example, add Option+H to a terminal rule. When several rules match, the app receives the shortcuts from all of them.

:::note
Initial container primary span is a one-time seed. It controls width in horizontal orientation and height in vertical orientation. Niri's **When one window is left** setting still takes visual precedence for a lone window, and physical minimum-size constraints can clamp the resolved pixel size without changing the stored initial proportion.
:::

## Windows OmniWM leaves alone

**Unreleased** (available when building from `main`).

Set **Window layout** to **Ignore** for an app that arranges its own windows, such as a player made of several
windows that dock to each other. OmniWM then leaves a matching window to its app. It won't move, resize or hide it when
you switch workspaces or change displays, draws no focus border around it and doesn't list it in the workspace bar.

**Float** is different: a floating window still belongs to a workspace, so OmniWM hides it when you switch away and
puts it back when you return or reconnect a display.

- The most specific matching rule decides, as for Tile and Float. To keep tiling an app's main window and ignore the
  rest, add a second rule with **Tile** and the main window's title.
- No other setting of a matching rule has an effect while Ignore wins, **Pass keys to app** included.
- Turning it on for a window on another workspace or in a scratchpad brings that window back on screen.
- Ignore wins over an earlier manual Tile/Float override. Removing the rule lets OmniWM manage the windows again.

```lua
return {
    appRules = {
        { bundleId = "com.example.player", layout = "ignore" },
    },
}
```

## Rule destination

A workspace and a scratchpad are one setting, **Workspace or scratchpad**, the rule's destination. A rule sets one or the other, never both. When several matching rules set a destination, the most specific one wins and ties follow list order, so a more specific workspace rule beats a less specific scratchpad rule, and the other way round. If the winning workspace doesn't exist, or the app already has tracked windows and **Apply to every new matching window** is off for the winning rule, the window gets default placement. It doesn't fall back to a scratchpad rule that lost.

A scratchpad destination works differently from a workspace destination:

- It applies to every matching window when OmniWM starts managing it, including windows already open at startup.
- Joining the slot floats the window, as assigning it by hand does. The rule never floats a window that doesn't join. Adding or editing a scratchpad rule, or a title change, leaves windows OmniWM already manages as they are. A member stays floating and stays in its slot after its title stops matching or the rule is removed.
- Scratchpad can't be combined with a workspace destination or with **Window layout** set to Tile. Settings > App Rules, `omniwmctl`, and IPC refuse such a rule. In `settings.luau` the rule still loads, but its scratchpad is ignored and the rule list shows a validation message. `omniwmctl` and IPC also refuse a slot outside 1–10, and `settings.luau` ignores one the same way.
- Scratchpad alone doesn't admit a surface that needs a precise inclusion rule (see [Structural admission](#structural-admission)). For such a surface, also set Layout to Float and set `axRole` and `axSubrole`.

`omniwmctl rule apply` is the only way to apply a scratchpad destination to a window OmniWM already manages. When the winning destination is a scratchpad:

- A window already in that slot is left as it is, whether it's parked or visible, so applying twice changes nothing.
- A window in another slot, or in none, joins that slot.
- A joining window that you set to tile by hand is floated again.

When a workspace destination now wins for a scratchpad member, the window leaves its slot, comes back on screen if it was parked, and moves to that workspace with its layout from the rules. When no rule sets a destination, scratchpad membership doesn't change.

## Luau

Rules can also be written in `settings.luau` (see [Configuration](/config/configuration/)). To send every new
matching VS Code window to a configured workspace named `32`, use this rule.

```lua
return {
    appRules = {
        {
            bundleId = "com.microsoft.VSCode",
            assignToWorkspace = "32",
            assignToWorkspaceForAllWindows = true,
        },
    },
}
```

The initial container primary span uses a proportion:

```lua
return {
    appRules = {
        {
            bundleId = "net.kovidgoyal.kitty",
            initialContainerPrimarySpan = 0.5,
        },
    },
}
```

## Default rules

OmniWM ships 13 default rules — minimum-size rules for apps whose windows misbehave when squeezed too small — covering browsers (Chrome, Safari, Zen, Firefox, Dia), Ghostty, Spotify, Discord, Outlook, Messages, and more. A new rule inherits each default minimum-size value it leaves unset. To change or remove a default minimum, edit or remove the default rule.
