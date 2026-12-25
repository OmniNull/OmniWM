---
title: init.luau Reference
description: Add shortcuts, palette commands, event handlers, timers and window rules in Luau, with limits and recipes.
sidebar:
  order: 2
---

`init.luau` is optional and lives next to `settings.luau`, so by default it's `~/.config/omniwm/init.luau`. It adds shortcuts, palette commands, event handlers, timers and window rules. Settings values stay in [`settings.luau`](/config/configuration/).

Saving `init.luau`, or any file it loads with `require("./name")`, reloads it. For editor completion and type checking, register `omniwm-config.d.luau` as described in [Configuration](/config/configuration/). It also lists every typed form of each call on this page.

## Your first shortcut

1. Add this line to `init.luau` beside your `settings.luau`, creating the file if needed:

   ```lua
   omniwm.keymap.set("Control+Option+T", omniwm.cmd.switchWorkspace(2))
   ```

2. Save it. OmniWM loads the file right away.
3. Press Control + Option + T. With the default settings, OmniWM switches to workspace 2.

If the file fails to load, the notice identifies the file and error, with a line number when available; fix it and save again. The [recipes](#recipes) further down are ready to copy.

## When a load fails

- **The last script keeps running.** OmniWM keeps the last version that loaded, with every shortcut, command, event handler, timer, rule and placement policy. At startup, nothing from a broken file runs.
- **A notice shows what went wrong.** It names the file, line and error, and offers **Edit init.luau**. The error is also listed under **Issues Detected** in the status menu. Both clear once a save loads.
- **`settings.luau` problems show first.** If both files have one, the `settings.luau` notice appears first.
- **A rule ID already in Settings rejects the whole script.** The notice names the conflicting ID.

## When a callback fails

- **The same notice shows it.** An error inside a running callback, a refused action, or a press dropped because too many are waiting shows in the notice with its file, line and error. It's also listed on **Settings → Keyboard Shortcuts** and in the system log, but not under **Issues Detected**.
- **A load error comes first.** While a save that didn't load is reported, the notice shows that error. The callback error is still listed on **Settings → Keyboard Shortcuts**.
- **A repeat stays quiet.** The same error from the same line changes nothing, so a notice you dismissed stays dismissed. A different error shows the notice again.
- **A save that loads clears it,** together with any load error.

`omniwm.log(...)` writes to the system log. To watch it:

```bash
log stream --predicate 'subsystem == "com.barut.OmniWM" AND category == "config"'
```

Use `omniwm.notify(text)` to show a message on screen instead.

## Functions

Shortcuts, commands, event listeners, rules and placement policies are declared while the file loads. Timers can also be created from a callback. Callbacks queue actions and effects, which OmniWM applies in order once the callback succeeds. An action that needs the focused window can fail if focus has moved by then, which stops the remaining actions.

| Call | What it does |
| --- | --- |
| `omniwm.keymap.set(chord, action, opts?)` | Binds a shortcut, such as `"Control+Option+K"`, to an action. `opts.modeKey` also binds a key for Prefix and Window mode. With `opts.mode`, the chord is a key inside a [key mode](#key-modes) instead. Use `opts.repeatWhileHeld = true` to [repeat](#repeat-while-held) a mode key or sided shortcut. Set `opts.onRelease = true` to [run on release](#run-on-release). `opts.label` names the shortcut in the key mode indicator and Settings' Script Shortcuts list; without it, a function shows as Script Function. |
| `omniwm.keymap.mode(name, opts?)` | Declares a [key mode](#key-modes) and returns the action that enters it. Set `opts.oneShot = true` for a [one-shot mode](#one-shot-modes). |
| `omniwm.keymap.set(chord, function(ctx) … end, opts?)` | Runs a function instead. `opts` can also hold `reads`. |
| `omniwm.command(name, function(ctx) … end, opts?)` | Adds a command to the command palette. Set `opts.fromWidgets = true` to let [OmniShell buttons](#commands-from-widgets) run it. |
| `omniwm.on(event, function(e) … end, opts?)` | Handles an [event](#events). |
| `omniwm.timer({ afterSeconds = n }, fn)` or `omniwm.timer({ everySeconds = n }, fn)` | Starts a [timer](#timers) that runs `fn` once or repeatedly. Returns a handle with `cancel()` and `rearm(seconds)`. Pass `{ reads = … }` to give `fn` a context. |
| `omniwm.cmd.<name>(…)` | Builds a built-in action for `keymap.set` or `dispatch`, such as `omniwm.cmd.focus("left")`. |
| `omniwm.act.openApp(bundleId)`, `omniwm.act.launch(argv)`, `omniwm.act.notify(text)` | Builds an action that opens an app, launches a program or shows a notice. |
| `omniwm.dispatch(action)` | Queues an action from a callback. |
| `omniwm.dispatch("window", action, id, …)` | Queues an action on one window by its ID; see [window actions](#window-actions). |
| `omniwm.dispatch("mark", action, name)` | Queues an action on a [window mark](#window-marks) by name. |
| `omniwm.dispatch("workspace", action, target, …)` | Queues an action on a workspace by name, number or ID; see [workspace actions](#workspace-actions). |
| `omniwm.openApp(bundleId)`, `omniwm.launch(argv)`, `omniwm.notify(text)` | Queues an effect from inside a callback. |
| `omniwm.launch(argv, onResult, opts?)` | Starts a program from a callback and calls `onResult(result, ctx)` with its status and separate stdout and stderr. |
| `omniwm.rule { … }` | Adds a [window rule](#window-rules). |
| `omniwm.placement { … }` | Chooses an [initial placement](#initial-placement) for newly opened tiled windows. |
| `omniwm.store.get(key)`, `omniwm.store.set(key, value)`, `omniwm.store.clear(key?)` | Reads, saves or removes a [saved value](#saved-values) from a callback. |
| `omniwm.log(…)` | Writes to the system log. |

OmniShell widgets have their own `omniwm.run` and `omniwm.open`, which mean something else there; see [widget services](/omnishell/reference/services/).

`argv` is a list such as `{ "/usr/bin/open", "-a", "TextEdit" }`. OmniWM runs the program directly, not through a shell.

## Built-in commands

Use the first word of an [`omniwmctl` command](/reference/cli/commands/) as the camelCase member of `omniwm.cmd`. Pass workspace numbers, column and window indices, and slots as positive safe integers (at most 2⁵³ − 1) or their existing strings. Pass the inactive-dimming strength as a number from `0` to `1`. Keep literal words and sizes as strings. For example, `switch-workspace slot 2` becomes `omniwm.cmd.switchWorkspace("slot", 2)`. The generated `omniwm-config.d.luau` definition lists the members and their accepted arguments. [Your first shortcut](#your-first-shortcut) binds one to a key.

## Commands from widgets

Set `fromWidgets = true` on a named command in `init.luau` to make it callable by its exact name from an [OmniShell click handler](/omnishell/reference/services/#flex-commands). The command stays available in the palette. It receives the same interaction focus and [declared reads](#reads) as a palette invocation, even when the widget is on a different display.

A mouse click on an eligible bar widget, popout, drawer, hosted app window, Hidden Bar menu, or command palette can submit one command. The handler finishes independently of the command. OmniWM resolves the name against the active Flex configuration when it receives the request. After admission, a successful Flex reload drops work that still belongs to the old configuration. A closed source, widget reload, or widget removal drops requests that have yet to reach Flex. Admission also checks whether the screen is locked or displays are asleep.

The widget logs refusals for unexported commands, paused Shell, unavailable Flex, disabled OmniWM, active Overview and full queues. Errors after admission appear in Flex's usual [diagnostics](#when-a-callback-fails).

## Key modes

A key mode gives keys and chords their own meaning until you leave it, like Hyprland's submaps. `omniwm.keymap.mode(name)` declares one and returns the action that enters it. Bind that action to a shortcut, or dispatch it from a callback. `omniwm.keymap.set(key, action, { mode = name })` binds a key inside the mode, and a function works there too.

- A mode chord uses one key with any combination of Shift, Control, Option and Command. Use unsided modifier names such as `Option`. Distinct modes can bind the same chord.
- Escape leaves the mode, and so does `omniwm.cmd.exitKeyboardMode()`. Unbound chords pass through to shortcuts and apps while the mode stays active.
- One mode is on at a time. Entering another mode, Pause, Prefix or Window mode replaces it. A mode has no timeout, and reloading `init.luau` leaves it.
- While a mode is on, the indicator shows its name and keys, and the `keybinds.submap` event reports its name.
- A name has up to 32 lowercase letters, digits, `-` and `_`, and starts with a letter. `normal`, `paused`, `prefix` and `window` are taken. A config declares at most 16 modes, each with 1 to 64 keys. An overlapping global chord in the same script rejects the load.
- A mode chord masks a conflicting Settings shortcut while the script is loaded, including outside the mode. The config notice identifies the saved shortcut and the winning binding.
- Key modes need Input Monitoring, like Prefix and Window mode.

**Navigate with Control in a mode.** Enter with Control + Option + Shift + I, then use Control + H or Control + L to focus left or right. Escape leaves the mode.

```lua
local wm = omniwm
local navigate = wm.keymap.mode("navigate")
wm.keymap.set("Control+Option+Shift+I", navigate)
wm.keymap.set("Control+H", wm.cmd.focus("left"), { mode = "navigate" })
wm.keymap.set("Control+L", wm.cmd.focus("right"), { mode = "navigate" })
```

## One-shot modes

Set `oneShot = true` to return to normal mode before applying a bound action. Unbound keys pass through and leave the mode active. Escape exits the mode. A binding with `onRelease` ends the mode at key-up. A `repeatWhileHeld` binding keeps repeating until key-up.

```lua
local wm = omniwm
local move = wm.keymap.mode("move-once", { oneShot = true })
wm.keymap.set("Control+Option+Shift+U", move)
wm.keymap.set("H", wm.cmd.move("left"), { mode = "move-once" })
```

Enter the mode and press H to move the focused window left. The next H goes to the app.

## Repeat while held

A key in a named mode or a sided shortcut such as `Left Option+L` fires once per press by default. Set `repeatWhileHeld = true` in the binding options to run the action or callback on each repeat from macOS. The held key keeps its binding until key-up, even if you leave the mode in the meantime. A successful reload cancels the held binding. Function repeats share the usual limit of eight waiting presses.

Plain shortcuts keep their existing repeat behavior. Overview and keyboard mode commands still ignore repeats.

```lua
local wm = omniwm
local resize = wm.keymap.mode("resize-held")
wm.keymap.set("Control+Option+Shift+Y", resize)
wm.keymap.set("H", wm.cmd.resize("horizontal", "shrink"), { mode = "resize-held", repeatWhileHeld = true })
wm.keymap.set("Left Option+L", wm.cmd.resize("horizontal", "grow"), { repeatWhileHeld = true })
```

## Run on release

Set `onRelease = true` on a shortcut, a sided shortcut or a mode key to run its action or function once when you lift the key. The binding stays attached to that press if you release its modifiers first or leave its mode. A successful reload, removal, suspension or reassignment of the shortcut cancels the pending action. A failed reload keeps it. Only one of `onRelease` and `repeatWhileHeld` can be true on a binding.

```lua
local wm = omniwm
local review = wm.keymap.mode("review")
wm.keymap.set("Control+Option+Shift+R", review)
wm.keymap.set("H", wm.act.notify("Released H"), { mode = "review", onRelease = true })
```

Enter the mode and hold H. The notice appears only when you lift H, even if you press Escape while holding it.

## Callback context

A shortcut or palette callback receives `ctx`, with these fields:
- `ctx.windowId`: the focused window's ID;
- `ctx.bundleId`: its app;
- `ctx.workspace`: the workspace's name;
- `ctx.layout`: the workspace's layout;
- any lists you declared in `reads`.

### Program output

Pass a result callback to `omniwm.launch` to read a program's output. Supply the executable and each argument as its own string. An absolute path or a name on OmniWM's `PATH` works. Arguments go directly to that program. `launch(argv)` and `act.launch(argv)` keep their launch-only behavior.

The result callback runs separately, with the current focus, workspace and optional `{ reads = { ... } }` snapshot taken when it starts. Later effects in the original callback can proceed once the launch is accepted.

- `status` is `"exited"`, `"signaled"`, `"launch-failed"`, `"io-failed"` or `"timed-out"`.
- `code` is the exit code for `"exited"`, including nonzero codes. `signal` is the signal number for `"signaled"`. `error` describes a launch, output or deadline failure.
- `stdout` and `stderr` contain raw bytes. `stdoutTruncated` and `stderrTruncated` indicate that the corresponding stream is partial.

A successful reload or shutdown stops the old configuration's direct children and discards their results. A failed reload keeps those jobs and callbacks.

## Reads

A callback sees a snapshot of the lists it declares. Shortcuts and palette commands capture their snapshot when queued. Declare them with `{ reads = { "workspaceWindows", "monitors" } }`.

| List | Rows |
| --- | --- |
| `workspaceWindows` | The windows on the callback's workspace |
| `windows` | Every managed window |
| `workspaces` | Workspaces, per monitor, in Next/Previous Workspace order |
| `monitors` | Displays, left to right, then top first |
| `marks` | Resolved [window marks](#window-marks), ordered by the UTF-8 bytes of their names |
| `apps` | A summary of apps with managed windows, ordered by app name |
| `rules` | Saved window rules in Settings order, with validation results |
| `workspaceBar` | The workspace bar's displays, workspaces, scratchpads and app pills: one record |
| `shell` | The published OmniShell report |
| `inactiveDimming` | [Dim Inactive Windows](/features/dim-inactive-windows/): `enabled`, `direction` (`"dark"` or `"light"`) and `strength` (`0` to `1`): one record |
| `placement` | Where the focused window sits: one record, not a list |
| `focusTarget` | The window the callback's workspace focuses: one record |
| `dwindle` | The callback's workspace's Dwindle tree: one record |
| `frames` | Adds frames to the window and monitor lists declared with it |
| `columns` | Adds Niri column numbers to the window lists declared with it |
| `details` | Adds details to the window, workspace and monitor lists declared with it |

The row fields are:
- **window:** `id`, `bundleId`, `title`, `workspace`, `monitor`, `floating`, `fullscreen` (`"native"` for macOS fullscreen, `"omniwm"` for OmniWM's, absent otherwise) and `minimized`, with `frames`, `frame`, and with `columns`, `column`;
- **workspace:** `id`, `name` and `monitor`;
- **monitor:** `id` and `name`. With `frames`, `frame` is the full display, `visibleFrame` leaves out the menu bar and Dock, and `workingFrame` is the tiling area after the workspace bar reservation and outer gaps.

Each `ctx.marks` row has the mark's `name` and the marked window's `id` for [window actions](#window-actions). Its `workspaceId` matches the workspace row's `id`, and `workspace` matches that row's raw `name`. The optional `appName`, `bundleId` and `title` come from cached or OmniShell-hosted metadata.

The list shares its order with `omniwmctl window mark list` and skips marks whose window or workspace cannot be resolved. It has its own row and byte limits. If `truncated.marks` is `true`, treat it as a partial list.

Each `ctx.apps` row has `bundleId`, an optional cached `name`, and optional `windowWidth` and `windowHeight` from a representative window's last known frame. Apps without a known bundle ID are grouped by process and have an empty `bundleId`. The grouping and name order follow `omniwmctl query apps`. The CLI can fetch live app metadata and window bounds. A callback uses cached facts, so its sizes can be absent or older than the live values.

Each `ctx.rules` row has the [window rule fields](#window-rules), its `id`, one-based `position`, and native `specificity`. A rule with `passThrough` includes its list of shortcuts. `isValid`, `invalidRegexMessage` and the ordered `validationMessages` report the saved rule's validation. The rows update when Settings loads or the saved rules change in Settings or through the CLI. Rules from `init.luau` are outside this list.

`ctx.workspaceBar` matches `omniwmctl query workspace-bar` without icons or frames. Its `interactionDisplay` is the `id` of the display OmniWM acts on, and `displays` lists each display in the same order as the CLI.
- **A display** has `id`, `name`, `enabled`, `showLabels`, `backgroundOpacity`, `barHeight`, `workspaces` and `scratchpads`. Its `visible` reports whether a bar panel is shown there now, so it can trail the CLI's `is-visible` for a moment while an auto-hide change is applied.
- **A workspace** has `id`, `rawName`, `displayName`, an optional `number`, `focused`, and its app pills in `windows`: tiled windows first, then floating ones. **A scratchpad** has `index`, an optional `label`, `visible` and its app pills in `windows`.
- **An app pill** has the `id` of its first window, an optional `bundleId` and `name`, `focused`, `windowCount`, and `windows`, each `{ id, title?, focused }`. Pills follow the bar's grouping and order.

Names, bundle IDs and titles come from OmniWM's caches only. An app OmniWM hasn't seen yet has no `name` and is grouped by process, and a window without a cached title shows its app's cached name. If `truncated.workspaceBar` is `true`, the last pills were cut off.

The `ctx.shell` report has the active `profile`, the `widgets` sorted by name, and the list of configuration `problems`, as in `omniwmctl query shell-widgets`. Each widget has its `name`, `source` path, `placements`, `state` (`"loading"`, `"loaded"`, `"failed"` or `"fallback"`), and an optional `error`. The read uses the report OmniShell has already published. With no shell host, it reports the default profile and empty lists. If `truncated.shell` is true, the report is incomplete.

With `details`, a window row can also contain these fields.

| Field | What it reports |
| --- | --- |
| `pid`, `windowNumber` | The process ID and raw macOS window number. Use the row's `id` for window actions. |
| `app` | The cached app name, or the title of an OmniShell-hosted window. This can be absent on a cache miss. |
| `mode` | `"tiling"` or `"floating"`. |
| `layoutReason` | `"standard"` or `"native-fullscreen"`. |
| `manualOverride` | `"force-tile"` or `"force-float"` if the window has a manual layout override. |
| `visible` | Whether OmniWM's model considers the window visible. It can differ from the CLI's live check if an app orders a window out before OmniWM records it. |
| `hiddenReason` | `"workspace-inactive"`, `"tab-inactive"`, `"layout-transient"` or `"scratchpad"` when OmniWM records a hidden state. |
| `appHidden` | Whether the app is hidden. |
| `scratchpad`, `scratchpadSlot` | Whether the window belongs to a scratchpad, and its slot number if assigned. |
| `focusRank` | Position in OmniWM's global focus history. `0` is the most recently focused managed window. A window without a focus record has no rank. |
| `columnSpan`, `columnPosition`, `columnSize` | A Niri tile's settled column span as a proportion of the strip's primary axis, the window's position in that column counting from 1, and the number of windows in the column. A horizontal strip uses width and a vertical strip uses height. These fields are absent when the window has no Niri column. |

With `details`, a workspace row also has these fields. Its `name` is the name `omniwmctl query` calls `raw-name`, and it preserves the exact workspace ID.

| Field | What it reports |
| --- | --- |
| `displayName` | The name the workspace bar shows. |
| `number` | The workspace's number, such as `3` for `"3"`. It's absent above Luau's safe integer limit, 2⁵³ − 1. |
| `layout` | `"niri"` or `"dwindle"`, the layout the workspace uses. `omniwmctl query` reports the setting, which can be `"default"`. |
| `focused`, `visible`, `current` | Whether the workspace holds the focused window, is shown on a display, and is the one shown on the display OmniWM acts on. |
| `windowCounts` | `{ total, tiled, floating, scratchpad }`. |
| `focusedWindow` | The focused window's ID, when it's on this workspace. |
| `scrollOffset` | Niri only: how far the strip is scrolled from its active column, in points. During a scroll, it's where the scroll ends. |
| `columns` | Niri only, on a workspace with a display: one `{ mode, viewport }` per column, in order. `mode` is `"normal"` or `"tabbed"`. `viewport` is `"before"` or `"after"` for a column outside the visible area on that side and `"intersecting"` otherwise, for where a scroll ends. |

With `details`, a monitor row also has these fields.

| Field | What it reports |
| --- | --- |
| `main`, `current` | Whether it's the main display, and the display OmniWM acts on. |
| `uuid` | The display's stable UUID, when macOS reports one. |
| `hasNotch`, `notch` | Whether the display has a notch, and the notch's horizontal extent `{ left, right }`. |
| `orientation` | `"horizontal"` or `"vertical"`, the Niri strip's direction. |
| `innerGap`, `outerGaps` | The resolved gaps: between windows, and `{ left, right, top, bottom }` at the display's edges. |
| `fullscreenUsesOuterGaps` | Whether OmniWM's own fullscreen keeps the outer gaps. |
| `menuBarHeight` | The space above the visible frame. |
| `barFrames` | The frames of the workspace bar panels shown on the display, as the bar last placed them. |
| `reservedInsets` | `{ left, right, top, bottom }`, the space the workspace bar reserves for windows. |

A frame is `{ x, y, width, height }` in points, in the coordinates `omniwmctl query` uses: from the bottom-left corner of the main display, with `y` growing upward. A window's `frame` is where OmniWM last placed or saw it, not a fresh reading from macOS. It's absent while the window isn't on screen: on a workspace that isn't shown, minimized, hidden, on another macOS Space or in native fullscreen. Tiled windows of OmniShell apps have none.

`ctx.placement` describes the focused window, the one `ctx.windowId` names, and is absent without one. It has `workspace` and `display`, the window's workspace name and display ID. A tiled window on a Niri workspace also has:
- `column`: its column's position, counting from 1;
- `columns`: how many columns the workspace shows;
- `members`: the IDs of the windows in that column, in order, with inactive tabs but without minimized or hidden windows;
- `vertical`: `true` when the strip runs vertically. Moving a column `"up"` then takes it toward a larger `column`, and `"down"` toward a smaller one. In a horizontal strip, `"right"` and `"left"` do that.

`ctx.focusTarget` is the window OmniWM focuses when you switch to the callback's workspace. For `workspace.active`, that is the workspace just switched to. It has `id` and `nativeFullscreen`, which is `true` when the window sits in its own macOS fullscreen Space and `focus` can bring it forward. It's absent when the workspace has no window to focus.

`ctx.dwindle` describes the Dwindle tree of the callback's workspace. It has `workspaceId`, `revision`, `preselect` when a direction is pending (`"left"`, `"right"`, `"up"` or `"down"`), and `nodes`, the tree in preorder:
- A split is `{ kind = "split", orientation, ratio }`, followed by its first and then its second subtree. The first is on the left of a `"horizontal"` split and at the bottom of a `"vertical"` one. `ratio` is `1` for an even split.
- A leaf is `{ kind = "leaf", members, active }`: the IDs of the windows in that tile in tab order, and the position of the one shown, counting from 1. Minimized and hidden windows keep their place.

An empty workspace has no nodes. `revision` is text that changes when the tree, a ratio, a tile's windows or tab, or the preselect changes, and stays the same otherwise; a window that closes and opens again counts as a change. `ctx.dwindle` is absent on other layouts and until Dwindle has laid out the workspace's current windows, for example in a `window.close` callback before the layout catches up. A tree with more than 256 windows gives `nil`, with `truncated.dwindle` set to `true`.

`omniwm.dispatch("dwindle", "replace", tree)` replaces the Dwindle layout of the workspace you're on with `tree`, in the same format as `ctx.dwindle`. Read `ctx.dwindle`, build a changed copy, and pass it back:
- `workspaceId` and `revision` come from that read. The workspace must still be the one shown, and its tree mustn't have changed since.
- `nodes` lists every tiled window of the workspace exactly once, inactive tabs included, as one complete tree. Each split is followed by both of its subtrees; each leaf has at least one window and an `active` position. A ratio is from `0` to `2`, with `1` for an even split.
- The focused window must stay the shown tab of its group, and the windows' minimum sizes must fit the display.
- It's refused while a window of the workspace is minimized, hidden, fullscreen, in a scratchpad or on another macOS desktop, while you drag or resize a tile or swipe between workspaces, and until Dwindle has laid out a window that just opened or closed.

A callback can replace one tree. A refusal changes nothing, names the reason in the config notice, and stops the callback's remaining actions. Passing the tree back unchanged does nothing, and Undo returns to the layout before the replacement.

`window.active` callbacks can use `window.toggle-fullscreen` to toggle OmniWM's managed fullscreen on a specific Dwindle window without changing focus. This makes focus-following fullscreen an OmniFlex policy while keeping it opt-in:

```lua
local previousId: string? = nil
local cleanup: { [string]: boolean } = {}

omniwm.on("window.active", function(ctx: ConfigWindowEvent)
    if not ctx.id or not ctx.windows or not ctx.workspaces then return end
    local truncated = ctx.truncated
    if truncated then
        if truncated.windows or truncated.workspaces then return end
        local details = truncated.details
        if details and details.workspaces then return end
        if details and details.windows and previousId == nil then return end
    end
    local dwindle = {}
    for _, workspace in ctx.workspaces do
        if workspace.layout == "dwindle" then
            dwindle[workspace.name] = true
        end
    end
    if previousId == nil then
        for _, window in ctx.windows do
            if dwindle[window.workspace] and window.focusRank == 1 and window.fullscreen == "omniwm" then
                cleanup[window.id] = true
                break
            end
        end
    end
    local seen: { [string]: boolean } = {}
    local current = nil
    for _, window in ctx.windows do
        seen[window.id] = true
        if cleanup[window.id] then
            if not dwindle[window.workspace] or window.id == ctx.id or window.fullscreen ~= "omniwm" then
                cleanup[window.id] = nil
            else
                omniwm.dispatch("window", "toggle-fullscreen", window.id)
            end
        end
        if dwindle[window.workspace] then
            if window.id == ctx.id then
                current = window
            elseif window.id == previousId and window.fullscreen == "omniwm" then
                cleanup[window.id] = true
                omniwm.dispatch("window", "toggle-fullscreen", window.id)
            end
        end
    end
    for id in cleanup do
        if not seen[id] then
            cleanup[id] = nil
        end
    end
    if current and current.fullscreen ~= "omniwm" then
        omniwm.dispatch("window", "toggle-fullscreen", current.id)
    end
    previousId = ctx.id
end, { reads = { "windows", "workspaces", "details" } })
```

The action returns a layout-mismatch refusal outside Dwindle and leaves a window that is already in the requested state untouched by this example.

A window's `column` is the position of its Niri column, counting from 1, numbered like `focus-column` and `omniwmctl query`'s `column-index`. Windows in one column, inactive tabs included, share it, and it counts columns scrolled out of view too. Floating windows, Dwindle windows and windows the layout leaves out, such as minimized ones, have none.

A window `id` is text such as `"9b2f6c0e4d1a7b3c5e8f0a2d4c6e8b1f.48213.912345"`. It names the same window until OmniWM quits, and actions reach that window while OmniWM manages it. A monitor `id` is the display's number as text, such as `"69734208"`.

Each list holds up to 256 rows and 128 KiB of base fields. `truncated.<list>` is `true` when a list was cut. Frames and column numbers have separate allowances. Each list declared with `details` has a separate 16 KiB allowance for them. When it fills, the remaining rows still have their base fields and any requested frames and column numbers, and `truncated.details.<list>` is `true`.

## Events

`omniwm.on(name, function(e) … end, opts?)`. Use `opts.reads` to include the lists you declare. Use `opts.filter` to select events by name or bundle ID.

| Event | Fields | Delivery |
| --- | --- | --- |
| `workspace.active` | `id`, `name` | Latest |
| `window.active` | `id`, `bundleId` | Latest |
| `monitor.focused` | `id`, `name` | Latest |
| `keybinds.submap` | `name`: `normal`, `paused`, `prefix`, `window` or a [key mode's](#key-modes) name | Latest |
| `config.reloaded` | none | Latest |
| `layout.changed` | none | Latest |
| `window.open`, `window.close`, `window.move_to_workspace` | `id`, `bundleId`, `workspaceId`, `workspaceName`, `previousWorkspaceId`, `previousWorkspaceName`, `missed` | Each |
| `workspace.created`, `workspace.removed`, `workspace.move_to_monitor` | `id`, `name`, `monitorId`, `monitorName`, `previousMonitorId`, `previousMonitorName`, `missed` | Each |
| `monitor.added`, `monitor.removed`, `monitor.layout_changed` | `id`, `name`, `frame`, `previousFrame`, `visibleFrame`, `previousVisibleFrame`, `missed` | Each |
| `window.title` | `id`, `bundleId`, `title`, `missed` | Latest per window |
| `window.minimize` | `id`, `bundleId`, `minimized`, `missed` | Latest per window |
| `window.fullscreen` | `id`, `bundleId`, `fullscreen`, `missed` | Latest per window |
| `window.update_state` | `id`, `bundleId`, `floating`, `missed` | Latest per window |
| `window.moved`, `window.resized` | `id`, `bundleId`, `frame`, `previousFrame`, `missed` | Latest per window and event name |
| `app.activated`, `app.deactivated` | `bundleId`, `name`, `missed` | Latest per event name |
| `app.hidden`, `app.shown`, `app.launched`, `app.quit` | `bundleId`, `name`, `missed` | Each |
| `system.sleep`, `system.wake` | `missed` | Each |
| `system.theme` | `theme`, either `light` or `dark` | Latest |

- **Latest:** if several of these happen before the handler runs, it gets the last one.
- **Each:** queued in order, with up to 64 waiting.
- **`missed`:** for queued events, counts events dropped because 64 were already waiting. For app activation and deactivation, counts unread replacements of the same event name that passed a filter. For window moves and resizes, counts unread replacements of the same event name for that window that passed a filter.

Handlers last until the next reload.

Window geometry events use the same coordinates as [frames](#reads). The first clean observation silently establishes the previous frame. An origin change fires `window.moved`, a size change fires `window.resized`, and a change to both can fire both. During a tracked drag, OmniWM observes the window at release and compares that frame to its earlier position. Geometry events skip OmniWM's own frame writes, Niri scroll animations and parked or hidden windows.

`layout.changed` is one global notification. It fires when windows change Niri columns, columns are renumbered, a column's relation to the viewport or its mode changes, or a workspace switches between Niri and Dwindle, including an empty workspace. Pixel-only scroll ticks, bar appearance changes and Dwindle split ratio edits leave this listener idle. Registration and reload start with a silent baseline.

Declare `"workspaces"` and `"details"` to read current layout and column data. Several changes can coalesce into one callback, and its reads describe the captured state. A layout action dispatched from the listener can cause a later notification, so check the current state before dispatching.

OmniWM excludes its own process from app events. An `app.launched` handler can run before the app's windows are tracked. Activation and deactivation use separate pending slots, so their relative order can vary while a callback is busy. Use the latest `app.activated` event to react to the frontmost app.

A `system.sleep` listener can't delay sleep, and it can run after wake if the queue was busy. `system.theme` fires when the appearance flips, including while OmniWM's app theming is off. Registration starts with a silent appearance baseline.

### Event filters

Each filter field takes a string or a nonempty list of strings. A list matches any of its values, and an event must match every field you supply. Comparisons are case sensitive and use the current value, including the destination name on move events.

| Field | Events |
| --- | --- |
| `bundleId` | All `app.*` events and every `window.*` event listed above |
| `workspace` | `workspace.active`, `workspace.created`, `workspace.removed`, `workspace.move_to_monitor`, `window.open`, `window.close`, `window.move_to_workspace` |
| `monitor` | `monitor.focused`, `monitor.added`, `monitor.removed`, `monitor.layout_changed`, `workspace.move_to_monitor` |

Use raw workspace names and display names. A sample that matches no listener leaves the pending event in place. A newer matching sample can replace an older pending one in the shared slot, even when the samples match different listeners.

## Window actions

`omniwm.dispatch("window", action, id, …)` takes these actions. Take `id` from `ctx.windowId`, a row or an event. IDs from `omniwmctl` don't work here.

| Action | Extra arguments |
| --- | --- |
| `focus`, `navigate`, `summon-right`, `close` | none |
| `move-to-workspace` | workspace number, a string workspace ID or name, or a [destination table](#destination-tables) |
| `move-column-to-first`, `move-column-to-last` | none |
| `move-column-to-index` | position as a number or string, such as `2` or `"2"` |
| `move-column` | `"left"`, `"right"`, `"up"` or `"down"` |
| `place-in-own-column` | position as a number or string, such as `2` or `"2"` |
| `toggle-container-full-primary-span`, `reset-window-secondary-span` | none |
| `set-container-primary-span`, `set-window-primary-span`, `set-window-secondary-span` | a size such as `"+10%"` or `"50%"` |
| `cycle-window-primary-span`, `cycle-window-secondary-span` | `"forward"` or `"backward"` |
| `toggle-column-tabbed`, `toggle-floating` | none |
| `toggle-fullscreen` | none, Dwindle only |
| `set-floating-frame` | a table with any of `x`, `y`, `width` and `height` |
| `assign-to-scratchpad` | slot as a number or string, such as `1` or `"1"` |
| `gather` | a list of 1 to 64 IDs in place of `id`, then optionally `"workspace"`, `"monitor"` or `"all"` |

A numeric workspace selector addresses that workspace's numbered ID. A string can also name a workspace by its display name. Numeric positions and slots follow the same positive safe integer rule as built-in commands, and scratchpad slots must be in the supported range.

`set-floating-frame` moves or resizes a floating window, in the coordinates of [frames](#reads). Fields you leave out keep their current value. The window moves as needed to stay on its display's visible frame, and keeps a size larger than that. A tiled window doesn't move, so dispatch `toggle-floating` first in the same callback. Windows attached to another window, such as sheets, are refused. A minimized or hidden window doesn't change. A window on a workspace that isn't shown gets the frame when you switch to it.

`gather` puts the listed windows into one column on the callback's Niri workspace, in the list's order, without changing focus. By default it reaches windows on that workspace only; `"monitor"` adds the other workspaces on its display, and `"all"` every workspace. It's all or nothing: an unknown, repeated or out-of-reach ID, or a window that can't join a column, such as a floating, minimized or hidden one, refuses the whole gather and nothing moves. So does switching away from the callback's workspace before it runs. Like any refused action, it stops the callback's remaining actions.

`place-in-own-column` gives just that window a column of its own at that position on its Niri workspace. A window that shares its column, even with a minimized or hidden window, leaves it; a window alone in its column moves with it. A larger position puts it last. Like the other column actions, it doesn't change focus.

`focus` also takes a table of checks, made when the focus runs rather than when it's queued:
- `{ targetOf = id }` focuses the window only if workspace `id` is still the focused workspace and the window is still the one it focuses. Focus is also compared with the focus state OmniWM captured for the callback: whatever has focus now, a window, an OmniWM panel or nothing, must be the captured owner or this window, and a pending focus request must be absent, the captured request, or one for this window. Focus that moved away and came back can still pass.
- `{ nativeFullscreen = true }` focuses it only if it still sits in its own fullscreen Space.

When a check fails, nothing happens, so a callback that was still queued can't pull you back after you've moved on.

### Checked window batches

`omniwm.dispatch("batch", rows)` applies a dense list of window actions together. Each row needs a session-scoped window `id` from a read or event. Include each window at most once.

| Action | Additional fields |
| --- | --- |
| `move-to-workspace` | `workspaceId`, the UUID of an existing Niri workspace |
| `place-in-own-column` | `slot`, a positive safe integer starting at 1 |

Both actions accept an optional `fromWorkspaceId` UUID. OmniWM checks that the window is still on that workspace when the batch applies. Use `id` from the `workspaces` read for both workspace fields.

A move puts the window in its own column at the destination's end. Moving to the same workspace does nothing. An own-column row uses the order after the preceding rows, and a slot past the last column places it last. If a move takes a workspace's remembered selection, OmniWM picks a window that stays behind, if one remains. A batch refuses to move the focused window or a window about to get focus to another workspace. An own-column row can reposition either window within its workspace while preserving selection and focus.

The batch applies only to eligible tiled Niri windows, including those on background OmniWM workspaces. Floating windows, scratchpads, hosted windows, minimized or app-hidden windows, and fullscreen windows are refused. A window on an inactive macOS Space can be refused, as can an active drag, resize or swipe affecting a touched workspace.

A batch either updates all window memberships and columns together or leaves them as they were. A refusal identifies the row and stops the remaining actions in the callback. Earlier actions outside the batch keep their effects. After the model change, OmniWM asks macOS to apply the new frames. Frames can settle at different times on separate displays.

### Destination tables

`move-to-workspace` also takes a table that picks a display instead of a workspace. The window goes to the workspace that display shows when the move runs.
- `{ display = id }` uses a monitor `id` from `monitors` or a row.
- `{ neighbor = "left", of = id }` uses the next display in that direction from `of`. Without `of`, it starts from the window's display. Set `fallbackNeighbor` to a second direction to look there when the first has no display. If neither direction has a display, the window stays in place.
- `column = n` places the window as the `n`th column on a Niri workspace. A larger `n` puts it last. Without `column`, it becomes the last column. Dwindle workspaces ignore it.
- `fromEdge = true` with `neighbor` and `of` moves the callback's own window only if it is still on the workspace it was on when the key was pressed, on display `of`, and at the Niri edge in the `neighbor` direction. The same edge check applies when the destination uses `fallbackNeighbor`.

## Window marks

Flex and [`omniwmctl window mark`](/reference/cli/actions/#window-marks) share one set of named windows across workspaces. A window can have several names. Marks survive a script reload and disappear when the window closes or OmniWM quits. Run `omniwmctl window mark list` to see them, or declare `{ reads = { "marks" } }` to read `ctx.marks` in a callback.

`omniwm.dispatch("mark", action, name)` takes one of these actions:

| Action | What it does |
| --- | --- |
| `set` | Marks the managed window that was focused when the callback was queued, if that window is still focused. Setting the same name on the same window succeeds without changing it. A name already used for a different window is refused. |
| `focus` | Finds the marked window when the action runs and navigates to it, switching workspaces or unhiding its app as needed. |
| `summon` | Brings the marked tiled window beside the window the callback saw in focus. That anchor must still be focused and selected in the layout on the same workspace. A pending focus request for another window, a hidden or floating target, or summoning the anchor itself can refuse the action. |
| `remove` | Removes the name. An unknown name is refused. |

Names are strings. OmniWM trims whitespace at the edges and compares the remaining UTF-8 bytes exactly. Empty names and names containing control characters after trimming are refused. Mark actions require enabled automation and a closed Overview. A refusal shows its reason and source line in the config notice and stops the remaining actions in that callback.

## Workspace actions

`omniwm.dispatch("workspace", action, target, …)` can focus, move or rename a workspace like [`omniwmctl workspace`](/reference/cli/actions/#workspace-actions), or scroll the Niri viewport. The target is one of these:

- a name: a raw workspace ID such as `"2"`, or a display name set in Settings. Display names are compared without case and must match exactly one workspace;
- a workspace number such as `2`, which means the same as `"2"`;
- `{ id = … }`, with a workspace `id` from a read or an event.

A number, or a string of digits, always means a raw workspace ID, even when another workspace shows that number as its display name. These actions never create a workspace.

| Action | Arguments after the target | What it does |
| --- | --- | --- |
| `focus-name` | None | Switches to the workspace. Focusing the workspace you're on changes nothing. |
| `move-to-monitor` | `"left"`, `"right"`, `"up"` or `"down"`, then an optional `{ force = true }` | Moves the workspace to the next display in that direction from the display it's on now. A workspace assigned to a display in Settings stays there unless you pass `force`. A forced move lasts until the workspace returns to its assigned display, the settings are applied again or OmniWM restarts. |
| `rename` | A display name | Sets the name the workspace bar shows. An empty name, or the raw ID, restores the default. The workspace must be in Settings. |
| `scroll` | A signed, finite offset in points, then optional `{ animate = false }` | Scrolls relative to the active column on a visible Niri workspace. The offset is clamped to Niri's bounds. Animation defaults to on and follows the app's motion setting. A single-window workspace stays in place. |

Scroll keeps the focus and active column. It refuses while a gesture, drag, swipe or resize is active, while the layout is settling, or when the layout policy would move the clamped offset. The immediate relayout keeps an accepted offset. A later relayout or focus change can recenter the viewport.

Workspace actions require enabled automation and a closed Overview. As with marks, a refusal shows its reason and source line in the config notice and stops the remaining actions in that callback.

## Rules and shortcuts: two homes

Hand-edited rules and one shortcut per action live in `settings.luau` and the Settings window. Rules that code builds and extra key chords live here. An enabled shortcut in `init.luau` takes over any overlapping Settings shortcut. The saved assignment remains visible and marked in **Settings → Keyboard Shortcuts**. See [Configuration](/config/configuration/#rules-and-shortcuts-two-homes) for how the two combine.

## Window rules

`omniwm.rule { … }` takes the same fields as [`appRules`](/config/settings-reference/#apprules) in `settings.luau`.
- **Matchers:** `bundleId`, `appNameSubstring`, `titleSubstring`, `titleRegex`, `axRole` and `axSubrole`.
- **Effects:** `layout` (`"auto"`, `"tile"` or `"float"`), `assignToWorkspace`, `assignToWorkspaceForAllWindows`, `initialContainerPrimarySpan`, `minWidth`, `minHeight`, `borderPlacement` (`"above"` or `"below"`), `exemptFromInactiveDimming`, `scratchpad` and `passThrough`.
- **`id`:** optional, but it must not repeat an ID from Settings.

A title rule is checked again when a window's title changes.

**Let an app keep some shortcuts.** `passThrough` lists shortcuts that go to the app instead of OmniWM while a matching window has focus. Here Option+H and Option+L reach Ghostty:

```luau
omniwm.rule {
    bundleId = "com.mitchellh.ghostty",
    passThrough = { "Option+H", "Option+L" },
}
```

- **Names:** the same as `keymap.set`, up to 64 per rule. A name OmniWM doesn't recognize rejects the load.
- **Several rules:** when more than one rule matches the window, the app gets the shortcuts from all of them.
- **Global shortcuts only:** mouse bindings, and keys in key modes, Prefix and Window mode, work as usual.

### Re-apply rules to open windows

`omniwm.dispatch("rule", "apply", target?)` evaluates the currently accepted Settings and Flex rules. It can update ongoing effects or move a window to the workspace or scratchpad a rule names. Rule records and files stay as they are. The initial container span is a one-time setting for new containers.

- Omit the target or pass `nil` to use the managed window that had focus when the callback was queued. It must still have focus on the same workspace when the action runs.
- Pass `{ windowId = id }` to target one window by its Flex ID.
- Pass `{ pid = pid }` to target a process that already has a managed window. The PID must be a positive integer. Like [`omniwmctl rule apply --pid`](/reference/cli/rules/#rule-actions), OmniWM also checks windows of that process from the Accessibility inventory. The per-app AX window query has a 0.5-second timeout.

The action needs enabled automation and a closed Overview. The callback waits for the re-evaluation before continuing. Evaluating at least one window counts as success even when the rules change nothing or native admission defers work. If the target is missing or stale, or the config is retired during evaluation, OmniWM refuses the action and stops the rest of the callback. A deferred retry can apply native automatic rules after the config is retired, but it loses permission to move an existing window to a rule’s workspace or scratchpad.

**Re-apply rules to the focused app after editing a rule.** Add this command to the palette:

```luau
omniwm.command("Re-apply Rules to Focused App", function(ctx)
    for _, window in ctx.workspaceWindows or {} do
        if window.id == ctx.windowId and window.pid then
            omniwm.dispatch("rule", "apply", { pid = window.pid })
            return
        end
    end
end, { reads = { "workspaceWindows", "details" } })
```

## Initial placement

`omniwm.placement { … }` chooses where a new tiled window opens in OmniWM's first layout. Declare policies at load time. The first policy whose `match` fields all match wins. Omit `match` to match every eligible window.

- Match the app by `bundleId` and the ordinary destination by `workspace` or `display`. Use exact names. A workspace can match its raw name or the display name you configured for it. Displays with the same name match the same policies.
- Set the outer `workspace` field to send the window to an existing workspace. Use its raw name or a unique configured display name. If that workspace is missing or unavailable when the window opens, OmniWM uses its ordinary placement. A policy needs a `workspace` or a `niri` field.
- Choose the usual Niri action with `niri.otherwise`. With `niri.atColumnCount = { count = n, action = … }`, its action takes over when the destination already has at least `n` populated columns. Offscreen columns count. Each new window sees the columns created by earlier arrivals in the same layout.
- Use `{ kind = "default" }` for ordinary placement. `{ kind = "own-column" }` opens a new column with the usual sizing, optionally with `tabbed = true`. `{ kind = "focused-tab" }` adds and selects a tab in the column of the window that had focus at create time. The captured window is the anchor even if focus goes elsewhere. If it closes, moves out of the destination, or becomes ineligible, OmniWM uses ordinary placement.

A workspace assignment in a window rule keeps its destination. A Niri policy can still choose a slot there. Tracked parents and restored windows keep their native placement. Policies apply to newly opened ordinary tiled windows, including windows a rule forces to tile. Dwindle uses its ordinary layout in the chosen workspace. Floating, scratchpad, fullscreen and already managed windows keep their normal handling. `window.open` observes the admission.

**Open tabs at two columns on a chosen display.** Replace `"Built-in Display"` with the name of your display. Open two windows and focus either column. The next window opens as the active tab there. Close an entire column and the next window gets its own column again.

```luau
omniwm.placement {
    match = { display = "Built-in Display" },
    niri = {
        otherwise = { kind = "own-column", tabbed = true },
        atColumnCount = { count = 2, action = { kind = "focused-tab" } },
    },
}
```

Column widths follow the usual fitting and size constraints, including any space the tab rail needs.

## OmniShell controls

`omniwm.dispatch("shell", action, …)` shares the runtime state and controls of [`omniwmctl shell`](/reference/cli/actions/#shell-widgets).

| Action | Arguments | What it does |
| --- | --- | --- |
| `set` | A key and a string value | Sets a runtime variable. Setting the same value again succeeds without publishing a change. |
| `unset` | A key | Removes the variable. An absent key changes nothing. |
| `toggle` | A widget or drawer name | Uses the native toggle command on the interaction display. A drawer takes precedence over a same-named widget when it can open there. |
| `trigger` | A widget name, a trigger name and an optional string value | Sends a message to a loaded widget with a trigger handler. Success means its mailbox accepted the message. The handler runs on the widget worker. |

Variables last until OmniWM quits and are shared with widgets through [`ctx.data.vars`](/omnishell/reference/context-data/). `set` and `unset` work before a host starts, and remain available with automation disabled or Overview open. `toggle` and `trigger` need enabled automation and a closed Overview. A refusal reports its reason at the dispatch call and stops the remaining actions in the callback.

There can be 64 variable keys. You can replace an existing value at that limit. Keys and trigger names use up to 64 bytes of ASCII letters, digits, underscores, hyphens or dots, with at least one character. Widget and drawer targets are nonempty and at most 64 bytes. A trigger's widget name cannot start with a dot or contain a slash. Values can be empty and hold up to 4,096 UTF-8 bytes. Omitting the trigger value or passing `nil` is distinct from passing an empty string.

A Flex listener can send a trigger whose widget issues a command that fires the same listener again. OmniWM has no guard for that loop between the two runtimes. Flex limits the actions staged per callback. The widget mailbox has its own queue.

**Tell a widget which mode you are in.** Run this palette command and read `ctx.data.vars["work.mode"]` from the widget:

```luau
omniwm.command("Set Writing Mode", function()
    omniwm.dispatch("shell", "set", "work.mode", "writing")
end)
```

## Timers

A timer can start when the file loads or from a shortcut, command, event listener or another timer. Use `afterSeconds` for one run or `everySeconds` to repeat. Each delay is at least 1 second. A repeating timer starts its next delay when its current run and delivery finish.

When a callback creates a timer, its delay starts after the callback returns successfully and any [saved values](#saved-values) are written. If either fails, that new timer never runs. A refusal from a later native action leaves the timer running.

Call `handle.rearm(seconds)` to change just the next delay. It returns `true` for a live timer and `false` for a canceled or completed timer. The delay has the same 1-second minimum. During load, the delay starts when the script becomes active. In a callback, the new delay starts after the callback and any saved values succeed. If you rearm the same timer more than once in a callback, the last delay wins.

A timer can rearm itself, including a one-shot. Its current run and actions finish first. If the new deadline passes during delivery, the timer runs once as soon as delivery finishes. A repeating timer returns to its original `everySeconds` interval after the run you rescheduled.

Call `handle.cancel()` to stop a timer. You can cancel one as soon as you create it. Canceling an existing timer still takes effect if the callback fails. The handle belongs to the script that created it. A successful reload or stopping Flex cancels that script's timers. A failed reload keeps them running.

The 16-timer limit includes timers declared at load, timers created by callbacks, and timers still being delivered.

## Saved values

`omniwm.store` keeps small values through reloads and restarts, such as a list of apps a callback picked. It works in callbacks, not while the file loads.

- **Reading:** `omniwm.store.get(key)` returns the value, or `nil`. A table comes back as a new copy, nested tables included, so changing it changes nothing until you `set` it.
- **Saving:** `omniwm.store.set(key, value)` takes a boolean, a finite number, a string, or a table of these, and tables can hold tables. For example, `{ apps = { "com.apple.Safari" }, options = { enabled = true } }`. `set(key, nil)` removes the key, as `omniwm.store.clear(key)` does, and `omniwm.store.clear()` removes them all.
- **Lists and tables:** keys 1, 2, 3 and so on make a list, and string keys make a table. `{}` is an empty table. Keys inside a table follow the same rule as store keys. Mixed keys, gaps and a table that contains itself are refused.
- **When it's saved:** a callback sees its own changes right away. OmniWM saves them together when the callback succeeds, and a failed callback saves nothing. If the saved file would pass 64 KiB, the save fails and the old file stays. Setting the value a key already has writes nothing.
- **Keys:** 1 to 64 letters, digits, `.`, `_` and `-`, and case matters. Dotted keys such as `work.apps` keep modules apart.
- **The file:** `~/.local/state/omniwm/script-store.json` by default. If its contents aren't valid, `get`, `set` and `clear(key)` report an error and leave it alone, and `omniwm.store.clear()` starts over. If the file can't be read at all, for example because of its permissions, every store call reports that and nothing replaces it. If a save fails, the callback reports an error at its first change and its actions don't run.

A window ID lasts only while OmniWM runs, so save bundle IDs or names instead.

## Limits

- **Libraries:** base, table, string, math, bit32, utf8 and os. There's no io, coroutine or debug, and `print`, `getfenv` and `setfenv` are removed.
- **Memory:** 32 MiB.
- **Time:** 100 ms of Lua CPU to load, and 25 ms per callback.
- **Source:** up to 1 MiB, in up to 64 modules.
- **Declarations:** up to 4,096 each of shortcuts, rules and callback functions, and up to 4,096 stored actions sharing 1 MiB of text.
- **Per run:** up to 64 actions, effects, timer creations or rearms combined, and separately up to 64 log lines. The log cap also applies while loading.
- **Window batches:** up to 64 rows. Each row counts toward the shared per-callback action limit.
- **Initial placement:** up to 32 policies. Names need 1 to 255 UTF-8 bytes, and column counts range from 1 to 2,147,483,647.
- **Window marks:** each mark dispatch uses one action slot and takes a single name string. The `marks` read holds up to 256 rows and 128 KiB.
- **Waiting presses:** up to 8 shortcut or command presses can wait. Further presses are dropped with an error.
- **Reads:** list and detail limits are described under [Reads](#reads).
- **Timers:** up to 16 per script, with a minimum delay of 1 second. See [Timers](#timers).
- **`launch`:** up to 64 arguments of 4 KiB each, 32 KiB in all.
- **Program output:** up to four capturing launches at a time, including results waiting for a callback. Each stream keeps up to 64 KiB, and each direct child has a 30-second deadline. A refused launch stops the remaining effects. Launches chained from a result share the same burst limit of 64 launches, resetting after one second without a launch.
- **Other text:** bundle IDs up to 255 bytes, and notice text up to 512 bytes.
- **Saved values:** up to 128 keys, 8 levels of tables, 64 entries in each list or table, strings up to 4 KiB, and 64 KiB once saved. A callback can change the store up to 64 times.

## Recipes from Community

**Community** also lists OmniFlex recipes, packages of shortcuts, modes, rules and commands written with this API. Installing one leaves it off, so nothing it declares runs. Recipes live in your config folder, in `flex/<name>/<version>/`, and `flex/recipes.json` lists them in order with whether each is on. OmniWM never edits your `init.luau`.

- **Turn On** loads the recipe as its own script, next to yours, and shows what it adds: shortcuts, modes, window rules, placements, commands, events and timers. Its callbacks can change windows, run OmniWM actions and launch programs. A load error names the recipe, file and line, and everything else keeps running.
- **Your shortcuts win.** A recipe can't take a shortcut, mode key, command name or rule ID from your `init.luau`, your Settings or another recipe that's on; Turn On names the clash instead. If you later claim one of its shortcuts yourself, OmniWM stops the recipe on this Mac and says why. It stays on in `recipes.json`; free the shortcut, then choose **Review…** to start it again.
- **Changes apply live.** Turning a recipe on or off in `recipes.json`, or pulling a new version into `flex/`, applies when the file changes. If the file can't be read, the recipes that were running keep running and **Issues Detected** shows the error.
- **Each Mac reviews a recipe once.** A recipe that's on starts by itself only on a Mac where you turned it on or reviewed it, for that exact version and files. Recipes that arrive with copied dotfiles, or that you turn on by editing `recipes.json`, wait in Community with **Review…** and **Keep Off**, and **Issues Detected** counts them.
- **Installed recipes stay as installed.** A recipe file you edit fails to load until you update or reinstall the recipe. To change one, copy its code into your own `init.luau`.
- **Turn Off** removes everything it added and stops its timers and callbacks. Window changes it already made, and programs it already started, stay.
- **Updating** a recipe that's on loads the new version first and shows what it adds; the old version keeps running until you confirm. Updating one that's off replaces its files, and removing one, which turns it off first, moves them to `flex/.backups/`.
- Up to 8 recipes can be on at once. Each runs in its own Luau VM with a 16 MiB heap, and `omniwm.store` keeps each recipe's values separately.

To publish one, put `package.luau` (the same fields as a palette's, with an OmniFlex category) and `init.luau` at the root of a repository, or in `flex/<name>/` in a collection. A recipe carries only Luau files, `README.md`, a licence file and previews; Community refuses executable files. [Publish to Community](/omnishell/guides/publish/) covers the rest.

## Recipes

Put these in `init.luau`, and save the file to apply them.

**Show the current Git branch.** Change `project` to your repository and run **Show Git Branch** from the command palette.

```lua
local project = "/Users/me/src/my-project"
omniwm.command("Show Git Branch", function()
    omniwm.launch({ "/usr/bin/git", "-C", project, "branch", "--show-current" }, function(result: ConfigLaunchResult)
        local branch = string.gsub(result.stdout, "%s+$", "")
        if result.status == "exited" and result.code == 0
            and not result.stdoutTruncated and #branch > 0 and #branch <= 512 and utf8.len(branch) then
            omniwm.notify(branch)
        else
            omniwm.notify("Couldn't read a Git branch.")
        end
    end)
end)
```

**Show where a floating window lands.** Drag a floating window by its title bar and release it to see its final position.

```lua
omniwm.on("window.moved", function(e: ConfigWindowGeometry)
    for _, window in e.windows or {} do
        if window.id == e.id and window.floating then
            omniwm.notify(string.format("Window moved to (%.0f, %.0f)", e.frame.x, e.frame.y))
            return
        end
    end
end, { reads = { "windows" } })
```

**Notify when Safari becomes active.** Switch to Safari to see the notice.

```lua
omniwm.on("app.activated", function(e: ConfigAppEvent)
    omniwm.notify(e.name or "Safari")
end, { filter = { bundleId = "com.apple.Safari" } })
```

**Focus left from a widget button.** Save this command in `init.luau`, then add the [OmniShell button](/omnishell/reference/services/#flex-commands) and click it.

```lua
omniwm.command("Focus left", function()
    omniwm.dispatch(omniwm.cmd.focus("left"))
end, { fromWidgets = true })
```

**Align the focused column.** Press Control + Option + Shift + A to align left or Control + Option + Shift + D to align right and make room for a neighboring column when it fits. Control + Option + Shift + C centers the column. Each shortcut changes the viewport once and leaves **Center Focused Column** unchanged, including when it is set to **Always**. Use `omniwm.cmd.alignColumn("center")` in place of `omniwm.cmd.centerColumn()`. Saved shortcuts with the `centerColumn` id load as `alignColumn.center`.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+Shift+A", wm.cmd.alignColumn("left"))
wm.keymap.set("Control+Option+Shift+D", wm.cmd.alignColumn("right"))
wm.keymap.set("Control+Option+Shift+C", wm.cmd.alignColumn("center"))
```

**Keep two columns side by side.** If you normally use **Always**, use these bindings in place of the ones above. Control + Option + Shift + A switches to **On Overflow** and aligns the focused column left. You can then move focus between it and its right neighbor while both fit, including gaps and edge peeks. Control + Option + Shift + C restores **Always**.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+Shift+A", function()
    wm.dispatch(wm.cmd.setCenterFocusedColumn("on-overflow"))
    wm.dispatch(wm.cmd.alignColumn("left"))
end)
wm.keymap.set("Control+Option+Shift+C", wm.cmd.setCenterFocusedColumn("always"))
```

`setCenterFocusedColumn` accepts `"never"`, `"always"`, or `"on-overflow"`. It changes the global setting even outside Niri. The choice survives restarts. A display with its own **Center Focused Column** override keeps that value.

**Start a two-second reminder.** Run **Remind me after a pause** from the command palette to get a notice in two seconds. Run it again before the notice appears to restart the wait.

```lua
local pending: ConfigTimer? = nil
omniwm.command("Remind me after a pause", function()
    if pending and pending.rearm(2) then
        return
    end
    pending = omniwm.timer({ afterSeconds = 2 }, function()
        pending = nil
        omniwm.notify("Ready")
    end)
end)
```

**Mark and summon an editor.** Focus a tiled editor and press Control + Option + Shift + E to mark it. Run **Show Editor Mark** from the command palette or `omniwmctl window mark list` to see its workspace. On another workspace, focus a tiled window and press Control + Option + Shift + S to bring the editor beside it. The recipe also works with a mark you set from the CLI.

```lua
local wm = omniwm
local name = "editor"
wm.keymap.set("Control+Option+Shift+E", function()
    wm.dispatch("mark", "set", name)
end)
wm.keymap.set("Control+Option+Shift+S", function()
    wm.dispatch("mark", "summon", name)
end)
wm.command("Show Editor Mark", function(ctx: ConfigContext)
    for _, mark in ctx.marks or {} do
        if mark.name == name then
            wm.notify(name .. " is on workspace " .. mark.workspace)
            return
        end
    end
    if ctx.truncated and ctx.truncated.marks then
        wm.notify("The mark list was cut short.")
    else
        wm.notify("No window is marked " .. name .. ".")
    end
end, { reads = { "marks" } })
```

**Move Work to the right display.** Run **Move Work Right** from the command palette to move the workspace named Work to the display on its right, even if Settings assigns it elsewhere, and rename it so the bar shows where it went.

```lua
omniwm.command("Move Work Right", function(ctx: ConfigContext)
    for _, workspace in ctx.workspaces or {} do
        if workspace.displayName == "Work" then
            local target = { id = workspace.id }
            omniwm.dispatch("workspace", "move-to-monitor", target, "right", { force = true })
            omniwm.dispatch("workspace", "rename", target, "Work, moved")
            return
        end
    end
    omniwm.notify("No workspace is named Work.")
end, { reads = { "workspaces", "details" } })
```

**Count the apps on each workspace.** Run **Show Workspace Apps** from the command palette to see how many app pills each workspace shows on the display OmniWM acts on.

```lua
omniwm.command("Show Workspace Apps", function(ctx: ConfigContext)
    local bar = ctx.workspaceBar
    if not bar then
        return
    end
    for _, display in bar.displays do
        if display.id == bar.interactionDisplay then
            local parts = {}
            for _, workspace in display.workspaces do
                table.insert(parts, workspace.displayName .. ": " .. #workspace.windows)
            end
            omniwm.notify(table.concat(parts, ", "))
            return
        end
    end
end, { reads = { "workspaceBar" } })
```

**Check TextEdit's last known window size.** Run **Show TextEdit Window Size** from the command palette after opening a TextEdit document. The command uses the cached summary for `com.apple.TextEdit`.

```lua
omniwm.command("Show TextEdit Window Size", function(ctx)
    for _, app in ctx.apps or {} do
        if app.bundleId == "com.apple.TextEdit" then
            local width, height = app.windowWidth, app.windowHeight
            if width and height then
                omniwm.notify(string.format("TextEdit: %.0f × %.0f points", width, height))
            else
                omniwm.notify("TextEdit's window size is unknown.")
            end
            return
        end
    end
    if ctx.truncated and ctx.truncated.apps then
        omniwm.notify("The app list is incomplete.")
    else
        omniwm.notify("No managed TextEdit window was found.")
    end
end, { reads = { "apps" } })
```

**Find a saved window rule problem.** Run **Check Saved Window Rules** from the command palette. It reports the first invalid saved rule and its position in Settings, or how many rules it checked.

```lua
omniwm.command("Check Saved Window Rules", function(ctx)
    local rules = ctx.rules or {}
    for _, rule in rules do
        if not rule.isValid then
            local problem = rule.validationMessages[1] or "The saved rule is invalid."
            omniwm.notify(string.format("Window rule %d: %s", rule.position, problem))
            return
        end
    end
    if ctx.truncated and ctx.truncated.rules then
        omniwm.notify("The rule list is incomplete.")
    else
        omniwm.notify(string.format("Checked %d saved window rules. No problems found.", #rules))
    end
end, { reads = { "rules" } })
```

**Show a widget failure when Flex reloads.** Save this in `init.luau`. On a successful reload, it checks OmniShell’s current report and shows the first widget failure. A fallback widget is still running, with an error from the widget it replaced.

```lua
omniwm.on("config.reloaded", function(ctx: ConfigReloadEvent)
    local shell = ctx.shell
    if not shell then return end
    for _, widget in shell.widgets do
        if widget.state == "failed" or widget.state == "fallback" then
            omniwm.notify(widget.name .. ": " .. (widget.error or widget.state))
            return
        end
    end
end, { reads = { "shell" } })
```

**Notice a layout change.** Save this in `init.luau`, then move a Niri column to a different position.

```lua
omniwm.on("layout.changed", function()
    omniwm.notify("Layout changed")
end)
```

To inspect the current workspace's columns instead, declare the workspace details and log each column's position, mode and relation to the visible area.

```lua
omniwm.on("layout.changed", function(e: ConfigLookups)
    for _, workspace in e.workspaces or {} do
        local columns = workspace.columns
        if workspace.current and columns then
            for position, column in columns do
                omniwm.log(position, column.mode, column.viewport)
            end
        end
    end
end, { reads = { "workspaces", "details" } })
```

**Focus the most recently used Safari window.** Run **Focus Recent Safari Window** from the command palette to focus the Safari window you used most recently, including on another workspace. The command needs a focus record and a complete window list with details.

```lua
local wm = omniwm
wm.command("Focus Recent Safari Window", function(ctx: ConfigContext)
    local rows, truncated = ctx.windows, ctx.truncated
    local details = truncated and truncated.details
    if not rows or (truncated and truncated.windows) or (details and details.windows) then
        return
    end
    local bestId: string? = nil
    local bestRank = math.huge
    for _, row in rows do
        local rank = row.focusRank
        if row.bundleId == "com.apple.Safari" and rank and rank < bestRank then
            bestId, bestRank = row.id, rank
        end
    end
    if bestId then
        wm.dispatch("window", "focus", bestId)
    end
end, { reads = { "windows", "details" } })
```

**Grow the focused Niri column.** Control + Option + K adds 12 percentage points to the column's share of the available space. Change `+12%` to choose the step for this key. The standard resize shortcuts use **Settings → Layouts → Niri → Resize Increment**.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+K", wm.cmd.setContainerPrimarySpan("+12%"))
```

**Grow and shrink with the same keys on Niri and Dwindle.** A shortcut in Settings runs one action, but a script can check `ctx.layout`. Option + Equal and Option + Minus grow and shrink the focused Niri column by 5 percentage points, the default Resize Increment, and grow and shrink the focused window on Dwindle. With the default shortcuts, they take over the built-in Niri resize keys while the script is loaded.

```lua
local wm = omniwm
local function resize(chord: string, change: string, operation: "grow" | "shrink")
    wm.keymap.set(chord, function(ctx: ConfigContext)
        if ctx.layout == "dwindle" then
            wm.dispatch(wm.cmd.resizeFocused(operation))
        else
            wm.dispatch(wm.cmd.setContainerPrimarySpan(change))
        end
    end)
end
resize("Option+Equal", "+5%", "grow")
resize("Option+Minus", "-5%", "shrink")
```

**Float an app's windows.** This rule floats new TextEdit documents. Substitute another app's bundle ID to float its windows.

```lua
omniwm.rule { bundleId = "com.apple.TextEdit", layout = "float" }
```

**Open TextEdit from a shortcut or the command palette.** Build its action once and use it in both places.

```lua
local wm = omniwm
local textEdit = wm.act.openApp("com.apple.TextEdit")
wm.keymap.set("Control+Option+Shift+J", textEdit)
wm.command("Open TextEdit", function()
    wm.dispatch(textEdit)
    wm.notify("Opening TextEdit")
end)
```

Use `wm.act.openApp`, `wm.act.launch` or `wm.act.notify` whenever you need an action to bind or save. A callback can build one too, then dispatch it later while the same config is loaded. Identical actions share storage.

Inside a callback, `wm.openApp`, `wm.launch` and `wm.notify` queue effects. OmniWM performs them in order when the callback succeeds and discards them if it fails.

**Vim-style keys alongside the defaults.** Option with H, J, K or L focuses, and adding Shift moves the window.

Leave **Toggle Workspace Layout** assigned to its default Option + Shift + L and save this recipe. That chord now moves the focused window right. The config notice names the chord, Toggle Workspace Layout and the recipe's file and line. Remove `bind("L", "right")` and save to restore the Toggle Workspace Layout shortcut.

```lua
local wm = omniwm
local function bind(letter: string, direction: "left" | "down" | "up" | "right")
    wm.keymap.set("Option+" .. letter, wm.cmd.focus(direction))
    wm.keymap.set("Option+Shift+" .. letter, wm.cmd.move(direction))
end
bind("H", "left")
bind("J", "down")
bind("K", "up")
bind("L", "right")
```

**Stop at the first and last workspace.** These keys step through the display's workspaces without wrapping around.

They don't change the built-in Next/Previous Workspace, the palette or `omniwmctl`. With Hide Empty Workspaces on, they still stop on empty workspaces.

```lua
local wm = omniwm
local function bind(chord: string, step: number)
    wm.keymap.set(chord, function(ctx: ConfigContext)
        local rows = ctx.workspaces
        if not rows or not ctx.workspace or (ctx.truncated and ctx.truncated.workspaces) then return end
        local monitor: string? = nil
        for _, row in rows do
            if row.name == ctx.workspace then
                monitor = row.monitor
                break
            end
        end
        if not monitor then return end
        local names: {string} = {}
        for _, row in rows do
            if row.monitor == monitor then table.insert(names, row.name) end
        end
        local current = table.find(names, ctx.workspace)
        if current and names[current + step] then
            wm.dispatch(wm.cmd.switchWorkspace("slot", current + step))
        end
    end, { reads = { "workspaces" } })
end
bind("Control+Option+Shift+Period", 1)
bind("Control+Option+Shift+Comma", -1)
```

**Send a window to the other display.** With two displays side by side, one key moves the focused window to whichever display it isn't on. Three or more displays need a different approach.

```lua
local wm = omniwm
local left = wm.cmd.moveToMonitor("left")
local right = wm.cmd.moveToMonitor("right")
wm.keymap.set("Control+Option+Shift+M", function(ctx: ConfigContext)
    local monitors, windows = ctx.monitors, ctx.workspaceWindows
    if not monitors or #monitors ~= 2 or not windows then return end
    for _, window in windows do
        if window.id == ctx.windowId then
            wm.dispatch(if window.monitor == monitors[1].id then right else left)
            return
        end
    end
end, { reads = { "workspaceWindows", "monitors" } })
```

**Move a window and follow it, for some keys only.** **Settings → Displays → Behavior → Follow Window to Monitor** does this for every move. Leave that setting off and these keys follow only for themselves, with a brief second focus change. **Cycle the focused window through your displays** below picks the next display instead of a workspace number.

```lua
local wm = omniwm
local function moveAndFollow(chord: string, workspace: number)
    wm.keymap.set(chord, function(ctx: ConfigContext)
        local id = ctx.windowId
        if not id then return end
        wm.dispatch("window", "move-to-workspace", id, workspace)
        wm.dispatch("window", "focus", id)
    end)
end
moveAndFollow("Control+Option+Shift+1", 1)
moveAndFollow("Control+Option+Shift+2", 2)
```

**Return to a floating window after closing a tile.** On Niri workspaces, closing the focused tile returns focus to the floating window you used just before it, if it is still visible on the same workspace. This recipe gives Dwindle workspaces the same behavior by tracking focus changes. Quick focus changes can be merged before the script sees them, and you may see a second focus change.

```lua
local wm = omniwm
type Focus = { id: string, floating: boolean }
local last: { [string]: Focus? } = {}
local predecessor: { [string]: string? } = {}

wm.on("window.active", function(e: ConfigWindowEvent)
    local rows = e.windows
    if not rows or (e.truncated and e.truncated.windows) then return end
    for _, w in rows do
        if w.id == e.id then
            local before = last[w.workspace]
            if before and before.id ~= w.id then
                if not before.floating then
                    for _, other in rows do
                        if other.id == before.id then predecessor[before.id] = nil end
                    end
                end
                if not w.floating then
                    predecessor[w.id] = if before.floating then before.id else nil
                end
            end
            last[w.workspace] = { id = w.id, floating = w.floating }
            return
        end
    end
end, { reads = { "windows" } })

wm.on("window.close", function(e: ConfigWindowEdge)
    local target = predecessor[e.id]
    predecessor[e.id] = nil
    if not target or e.missed ~= 0 then return end
    local dwindle = false
    for _, workspace in e.workspaces or {} do
        if workspace.id == e.workspaceId then dwindle = workspace.layout == "dwindle" end
    end
    if not dwindle then return end
    for _, w in e.windows or {} do
        if w.id == target and w.workspace == e.workspaceName and w.floating and not w.minimized then
            wm.dispatch("window", "focus", target)
            return
        end
    end
end, { reads = { "windows", "workspaces", "details" } })
```

**Cycle the focused window through your displays.** Control + Option + Shift + N moves it to the next display, left to right and then top first, wrapping at the end. Adding P instead of N goes the other way. **Move a window and follow it** above shows how a key can also move focus with the window.

```lua
local wm = omniwm
local function cycle(chord: string, step: number)
    wm.keymap.set(chord, function(ctx: ConfigContext)
        local monitors, placement, id = ctx.monitors, ctx.placement, ctx.windowId
        if not monitors or not placement or not id then return end
        for index, monitor in monitors do
            if monitor.id == placement.display then
                local target = monitors[(index - 1 + step) % #monitors + 1]
                wm.dispatch("window", "move-to-workspace", id, { display = target.id })
                return
            end
        end
    end, { reads = { "placement", "monitors" } })
end
cycle("Control+Option+Shift+N", 1)
cycle("Control+Option+Shift+P", -1)
```

**Send a window to the next display as its own column.** Control + Option + Shift + H and L move the focused window to the display on that side. These bindings give it its own column even when `moveWindowStacksIntoColumn` is enabled.

```lua
local wm = omniwm
local function send(chord: string, direction: "left" | "right")
    wm.keymap.set(chord, function(ctx: ConfigContext)
        if ctx.windowId then
            wm.dispatch("window", "move-to-workspace", ctx.windowId, { neighbor = direction })
        end
    end)
end
send("Control+Option+Shift+H", "left")
send("Control+Option+Shift+L", "right")
```

**Move a window along the strip, out of its group and onto the next display.** Control + Option + Shift + Right Bracket moves the focused window one column forward, and Left Bracket one column back. A window that shares its column with another visible window leaves it first. At the strip's edge the shortcut looks for a display in the strip's direction. If no display is there, a horizontal strip looks down going forward and up going back. A vertical strip looks right going forward and left going back. On a Niri destination workspace, the window becomes the first column going forward and the last going back.

```lua
local wm = omniwm
local function alongStrip(forward: boolean): ConfigFunction
    return function(ctx)
        local p, id = ctx.placement, ctx.windowId
        if not id or not p or not p.column or not p.display then return end
        local direction: "left" | "right" | "up" | "down" =
            if p.vertical then (if forward then "up" else "down") else (if forward then "right" else "left")
        if #p.members > 1 then
            wm.dispatch("window", "place-in-own-column", id, if forward then p.column + 1 else p.column)
        elseif p.column == (if forward then p.columns else 1) then
            local fallback: "left" | "right" | "up" | "down" =
                if p.vertical then (if forward then "right" else "left") else (if forward then "down" else "up")
            wm.dispatch("window", "move-to-workspace", id, {
                neighbor = direction,
                fallbackNeighbor = fallback,
                of = p.display,
                fromEdge = true,
                column = if forward then 1 else nil,
            })
        else
            wm.dispatch("window", "move-column", id, direction)
        end
    end
end
wm.keymap.set("Control+Option+Shift+]", alongStrip(true), { reads = { "placement" } })
wm.keymap.set("Control+Option+Shift+[", alongStrip(false), { reads = { "placement" } })
```

**Land on a native fullscreen window when you switch to its workspace.** Switching to a workspace normally selects a fullscreen window's placeholder. This brings the window forward instead, so macOS shows its fullscreen Space. If you switch away or focus another window before it runs, it does nothing.

```lua
omniwm.on("workspace.active", function(e: ConfigWorkspaceEvent)
    local target = e.focusTarget
    if target and target.nativeFullscreen and e.id then
        omniwm.dispatch("window", "focus", target.id, { targetOf = e.id, nativeFullscreen = true })
    end
end, { reads = { "focusTarget" } })
```

**Center a floating window.** Control + Option + C centers the focused floating window in its display's tiling area.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+C", function(ctx: ConfigContext)
    local windows, monitors = ctx.workspaceWindows, ctx.monitors
    if not windows or not monitors then return end
    for _, window in windows do
        local frame = window.frame
        if window.id == ctx.windowId and window.floating and frame then
            for _, monitor in monitors do
                local area = monitor.workingFrame
                if monitor.id == window.monitor and area then
                    wm.dispatch("window", "set-floating-frame", window.id, {
                        x = area.x + (area.width - frame.width) / 2,
                        y = area.y + (area.height - frame.height) / 2,
                    })
                end
            end
        end
    end
end, { reads = { "workspaceWindows", "monitors", "frames" } })
```

**Snap a floating window to halves and quarters.** Control + Option + Left and Right Arrow fill the left and right half of the display's tiling area. Control + Option + Q, W, A and S fill its quarters: top left, top right, bottom left and bottom right. The fractions measure from the top-left corner, and the recipe turns them into frames. Tiled windows stay where the layout puts them.

```lua
local wm = omniwm
local function place(chord: string, left: number, top: number, width: number, height: number)
    wm.keymap.set(chord, function(ctx: ConfigContext)
        local placement, monitors, id = ctx.placement, ctx.monitors, ctx.windowId
        if not placement or not monitors or not id then return end
        for _, monitor in monitors do
            local area = monitor.workingFrame
            if monitor.id == placement.display and area then
                wm.dispatch("window", "set-floating-frame", id, {
                    x = area.x + left * area.width,
                    y = area.y + (1 - top - height) * area.height,
                    width = width * area.width,
                    height = height * area.height,
                })
            end
        end
    end, { reads = { "placement", "monitors", "frames" } })
end
place("Control+Option+Left Arrow", 0, 0, 0.5, 1)
place("Control+Option+Right Arrow", 0.5, 0, 0.5, 1)
place("Control+Option+Q", 0, 0, 0.5, 0.5)
place("Control+Option+W", 0.5, 0, 0.5, 0.5)
place("Control+Option+A", 0, 0.5, 0.5, 0.5)
place("Control+Option+S", 0.5, 0.5, 0.5, 0.5)
```

**Cycle through the floating windows.** Control + Option + G steps through the focused workspace's floating windows, one per press. From the last one it goes back to the tiled window you started from, if that window is still a tiled window on this workspace; otherwise it starts over. It skips minimized windows and does nothing when the window list was cut short.

```lua
local wm = omniwm
local returnTile: string? = nil
wm.keymap.set("Control+Option+G", function(ctx: ConfigContext)
    local windows, current = ctx.workspaceWindows, ctx.windowId
    if not windows or (ctx.truncated and ctx.truncated.workspaceWindows) then return end
    local floating: { string } = {}
    local tiled: { [string]: boolean } = {}
    local position: number? = nil
    for _, window in windows do
        if window.minimized then continue end
        if window.floating then
            table.insert(floating, window.id)
            if window.id == current then position = #floating end
        else
            tiled[window.id] = true
        end
    end
    if #floating == 0 then return end
    if position == nil then
        returnTile = if current and tiled[current] then current else nil
        wm.dispatch("window", "focus", floating[1])
    elseif position < #floating then
        wm.dispatch("window", "focus", floating[position + 1])
    elseif returnTile and tiled[returnTile] then
        wm.dispatch("window", "focus", returnTile)
    else
        wm.dispatch("window", "focus", floating[1])
    end
end, { reads = { "workspaceWindows" } })
```

**Cycle through every window on the workspace.** Control + Option + J focuses the next window on the focused workspace: its floating windows first, then its tiled ones, then around again. It skips minimized windows and does nothing when the window list was cut short.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+J", function(ctx: ConfigContext)
    local windows, current = ctx.workspaceWindows, ctx.windowId
    if not windows or (ctx.truncated and ctx.truncated.workspaceWindows) then return end
    local ring: { string } = {}
    for _, floating in { true, false } do
        for _, window in windows do
            if window.floating == floating and not window.minimized then table.insert(ring, window.id) end
        end
    end
    if #ring == 0 then return end
    local nextId = ring[1]
    for index, id in ring do
        if id == current then nextId = ring[index % #ring + 1] end
    end
    wm.dispatch("window", "focus", nextId)
end, { reads = { "workspaceWindows" } })
```

**Give every Niri column the same width.** Control + Option + Shift + 2 asks for half of the space along the strip for every column on the workspace, and Control + Option + Shift + 3 for a third, without moving focus. In a vertical strip that's the columns' height. It sizes the columns that are there now, including ones scrolled out of view, and leaves your sizing defaults alone. **Balance Sizes** (Option + Shift + B) instead restores every column's default span and resets the sizes within each column. With more than 64 columns the keys only show a notice, because one callback can queue at most 64 actions.

```lua
local wm = omniwm
local limit = 64
local function equalize(chord: string, span: string)
    wm.keymap.set(chord, function(ctx: ConfigContext)
        local rows = ctx.workspaceWindows
        if not rows or (ctx.truncated and ctx.truncated.workspaceWindows) then return end
        local first: { [number]: string } = {}
        local count = 0
        for _, row in rows do
            local column = row.column
            if column and not first[column] then
                first[column] = row.id
                count += 1
            end
        end
        if count > limit then
            wm.notify("Too many columns to resize at once")
            return
        end
        for _, id in first do
            wm.dispatch("window", "set-container-primary-span", id, span)
        end
    end, { reads = { "workspaceWindows", "columns" } })
end
equalize("Control+Option+Shift+2", "50%")
equalize("Control+Option+Shift+3", "33.333%")
```

**Summon a group of apps.** These rules put Slack, Discord and Telegram in scratchpad slot 2 as OmniWM starts managing their windows, and Control + Option + Shift + C shows or hides them together on the workspace you're on. Use the same slot number in both places. The windows float while they're in the slot.

```lua
local wm = omniwm
local chat = { "com.tinyspeck.slackmacgap", "com.hnc.Discord", "ru.keepcoder.Telegram" }
for _, bundleId in chat do
    wm.rule { bundleId = bundleId, scratchpad = 2 }
end
wm.keymap.set("Control+Option+Shift+C", wm.cmd.scratchpad("toggle", 2))
```

**Route windows to different workspaces together.** Control + Option + Shift + B sends eligible Safari windows to workspace 2 and eligible Mail windows to workspace 3. Change the workspace names to two of your Niri workspaces. Press the shortcut while another app has focus.

```lua
local wm = omniwm
local destinations: { [string]: string } = {
    ["com.apple.Safari"] = "2",
    ["com.apple.mail"] = "3",
}
wm.keymap.set("Control+Option+Shift+B", function(ctx: ConfigContext)
    local windows, workspaces = ctx.windows, ctx.workspaces
    if not windows or not workspaces then return end
    if ctx.truncated and (ctx.truncated.windows or ctx.truncated.workspaces) then return end

    local ids: { [string]: string } = {}
    for _, workspace in workspaces do
        ids[workspace.name] = workspace.id
    end

    local rows: { ConfigBatchRow } = {}
    for _, window in windows do
        local destination = window.bundleId and destinations[window.bundleId]
        if destination and window.id ~= ctx.windowId and not window.floating
            and not window.minimized and not window.fullscreen and window.workspace ~= destination then
            local workspaceId, fromWorkspaceId = ids[destination], ids[window.workspace]
            if not workspaceId or not fromWorkspaceId then return end
            local row: ConfigBatchRow = {
                action = "move-to-workspace", id = window.id,
                workspaceId = workspaceId, fromWorkspaceId = fromWorkspaceId,
            }
            table.insert(rows, row)
        end
    end
    if #rows > 64 then
        wm.notify("Too many windows to route at once")
    elseif #rows > 0 then
        wm.dispatch("batch", rows)
    end
end, { reads = { "windows", "workspaces" } })
```

**Gather an app group into one column.** Control + Option + Shift + G collects Safari and Ghostty windows from every workspace into one column on the Niri workspace you're on, in the order the windows list gives them. Floating, minimized and fullscreen windows stay where they are. If a matching window is on a Dwindle workspace, the gather refuses and nothing moves. A truncated windows list does nothing rather than gather part of the group.

```lua
local wm = omniwm
local group: { [string]: boolean } = { ["com.apple.Safari"] = true, ["com.mitchellh.ghostty"] = true }
local limit = 64
wm.keymap.set("Control+Option+Shift+G", function(ctx: ConfigContext)
    local rows = ctx.windows
    if not rows or (ctx.truncated and ctx.truncated.windows) then return end
    local ids: { string } = {}
    for _, row in rows do
        if row.bundleId and group[row.bundleId] and not row.floating and not row.minimized and not row.fullscreen then
            table.insert(ids, row.id)
        end
    end
    if #ids > limit then
        wm.notify("Too many windows to gather at once")
    elseif #ids > 0 then
        wm.dispatch("window", "gather", ids, "all")
    end
end, { reads = { "windows" } })
```

**Rotate a Dwindle workspace.** Control + Option + Shift + R turns every split of the Dwindle workspace you're on: side by side becomes stacked and stacked becomes side by side, keeping each split's ratio and every tab. Press it again to turn it back.

```lua
local wm = omniwm
wm.keymap.set("Control+Option+Shift+R", function(ctx: ConfigContext)
    local tree = ctx.dwindle
    if not tree then return end
    local nodes: { ConfigDwindleNode } = {}
    for index, node in tree.nodes do
        if node.kind == "split" then
            local turned = if node.orientation == "horizontal" then "vertical" else "horizontal"
            nodes[index] = { kind = "split", orientation = turned, ratio = node.ratio }
        else
            nodes[index] = node
        end
    end
    wm.dispatch("dwindle", "replace", {
        workspaceId = tree.workspaceId, revision = tree.revision, preselect = tree.preselect, nodes = nodes,
    })
end, { reads = { "dwindle" } })
```

**Resize and move with the same keys.** Control + Option + Shift + Y turns on a resize mode where H and L shrink and grow the selected Dwindle window across, and Control + Option + Shift + U a move mode where they move the focused window. Q also leaves the move mode, and Escape leaves either one.

```lua
local wm = omniwm
local resize = wm.keymap.mode("resize")
local move = wm.keymap.mode("move")

wm.keymap.set("Control+Option+Shift+Y", resize)
wm.keymap.set("Control+Option+Shift+U", move)

wm.keymap.set("H", wm.cmd.resize("horizontal", "shrink"), { mode = "resize" })
wm.keymap.set("L", wm.cmd.resize("horizontal", "grow"), { mode = "resize" })
wm.keymap.set("H", wm.cmd.move("left"), { mode = "move" })
wm.keymap.set("L", wm.cmd.move("right"), { mode = "move" })
wm.keymap.set("Q", wm.cmd.exitKeyboardMode(), { mode = "move" })
```

**Remember a workspace's apps.** **Remember Work Apps** in the command palette saves the apps on the workspace you're on. **Open Work Apps** opens them again, after a reload or restart too, and **Forget Work Apps** clears the list.

```lua
local wm = omniwm
local key = "work.apps"

wm.command("Remember Work Apps", function(ctx: ConfigContext)
    local windows = ctx.workspaceWindows
    if not windows or (ctx.truncated and ctx.truncated.workspaceWindows) then
        return
    end
    local apps: { ConfigStoreValue } = {}
    local seen: { [string]: boolean } = {}
    for _, window in windows do
        local app = window.bundleId
        if app and not seen[app] then
            seen[app] = true
            table.insert(apps, app)
        end
    end
    wm.store.set(key, apps)
    wm.notify("Remembered " .. #apps .. " apps")
end, { reads = { "workspaceWindows" } })

wm.command("Open Work Apps", function()
    local apps = wm.store.get(key)
    if type(apps) == "table" then
        for _, app in apps do
            if type(app) == "string" then
                wm.openApp(app)
            end
        end
    end
end)

wm.command("Forget Work Apps", function()
    wm.store.clear(key)
end)
```
