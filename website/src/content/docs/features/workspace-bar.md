---
title: Workspace Bar
description: A per-display bar that shows your workspaces and their windows at a glance.
sidebar:
  order: 4
---

The workspace bar runs along the selected edge of each display, as a floating island or, with **Full width**, across the whole edge. It shows a chip per workspace — with the workspace's name, emoji-friendly — and the icons of the apps open there.

The bar is drawn by [OmniShell](/omnishell/configuration/bars-drawers/) widgets that you can restyle or replace.

Click **Bar** in the [OmniWM menu](/features/hidden-bar/#the-status-bar-menu) to hide the bar on every display. Click it again to restore your settings for each display. You can turn off window hover previews separately.

## Settings

You change the widgets right on the bar. Right-click the bar and choose **Edit Bar…**, or click **Edit Bar** in the OmniWM menu.

- **Move** a widget by dragging it. The others make room, and the side you’re over lights up.
- **Add** one with **Add Widget**: click it, or drag it from the panel to its place. Icons of running menu bar apps are under **Menu Bar Items**.
- **Change** one by clicking it on the bar. **Remove** it with its minus button.
- **Styles** shows a style as a second bar next to yours. Nothing changes until you choose **Use**.

**Undo** and `Command + Z` take back the last change. `Escape` goes back a step, and **Done** closes the editor.

**Settings > Bar** has everything that isn’t a widget: place, size, hiding, look and colors. Choose a display there to give it its own values. Apps you keep off the bar and their icons count for every style. The settings stay available while the bar is off.

## Clicking the bar

- Click a workspace chip to switch to that workspace.
- With the OmniWM menu closed, roll the mouse wheel over the **OmniWM** logo or the **Workspaces** strip to switch workspaces on that display. Roll down for the next workspace or up for the previous one. Widgets with their own scroll actions keep them.
- Right-click a workspace chip and choose **Move All Windows to Workspace** to send its windows to another workspace. Choose the destination under its display name. You can also [move the windows from the CLI](/reference/cli/actions/#workspace-actions).
- Click an app icon to focus that window directly.
- When the bar covers the macOS menus, use the **App Menu** widget to open the focused app’s menu. In JetBrains IDEs such as PhpStorm, selecting a heading such as **File** opens the IDE’s native menu.
- When **One icon per app** is on, multiple windows from one app share a single grouped icon with a count badge; click a grouped icon to open their window list, while a single-window icon focuses that window directly.
- **Unreleased** (available when building from `main`): in the bundled **Workspaces** widget, a down arrow marks minimized windows. Click a single window’s icon to restore it. For a group, open the list and choose the window. If the app is hidden, its hidden badge takes priority.
- macOS-hidden windows are marked with an eye-slash badge; selecting a hidden window unhides its app and focuses that exact window.
- Non-empty [scratchpad](/features/scratchpads/) slots appear as pills; clicking a pill toggles that scratchpad.

In **Edit Bar**, click **Workspaces** and turn on **Show Niri column groups**. The bundled Workspaces widget outlines icons that share a stacked or tabbed Niri column and marks the visible tab. Each group member has its own icon, so you can click it to focus that exact window. **One icon per app** still applies to windows outside the column groups. The option is off by default.

To save space, turn on **Hide icons on inactive workspaces** in the same widget. Every workspace except the one showing on that display shrinks to its label and keeps its click, menu and drop actions. A label appears even when **Workspace names** is off. App badges are hidden with the icons. A style that draws workspaces with its own widget may not use this option. It is off by default.

## System Stats

Optionally show a System Stats button that opens a CPU, memory, GPU, disk, and uptime popup. The `Toggle System Stats` hotkey and `omniwmctl command toggle-system-stats` drive the same popup. They do nothing while the bar holding that button is hidden; if the widget isn't in the bar, as in Vitreus, the popup opens at the screen edge. See the [CLI reference](/reference/cli/overview/). The button is the shell's `system-stats` widget, so it must stay in one of the bar's groups (`trailing` by default).

## Notifications

Click the bell to see notifications. If your style has no bell, add **Notifications** with **Edit Bar… > Add Widget**. Without **Full Disk Access**, choose **Open macOS’s List** to read them in Notification Center or **Set Up…** to show them in the bar. To open Notification Center directly, turn on **Click opens macOS’s notification list** in the widget’s options. Right-click then opens the popout. Dock badges work separately.

To set it up, turn on **OmniWM** under **System Settings > Privacy & Security > Full Disk Access**. If it isn’t in the list, click the plus sign and choose it. Quit and reopen OmniWM if macOS asks. The feed reads Notification Center's database when it changes; native persistence can delay updates by several seconds. With readable notification settings, the widget leaves out apps with notifications or **Notification Center** turned off, macOS's internal system-center sources, and apps that are in neither those settings nor macOS's list of installed apps. The widget tells you if the list is incomplete. **Details** shows participants, attachments, action definitions and native metadata.

Use a notification's close button to request dismissal, or **Clear All** to process the retained snapshot. Missing optional details do not block clearing; an incomplete notification list or inconsistent identifiers do. The popout distinguishes incomplete notification membership from missing details and shows when another action is in progress. Detailed read issues are included in the diagnostics summary. **Cancel** stops Clear All after the current action; it cannot undo requests already dispatched. A **Reply** control appears only when the notification declares one uniquely identifiable text-input action with send-button metadata. Replies and dismissal need matching controls in Notification Center. Unsupported or ambiguous actions report their outcome; macOS may keep some notifications.

“Reply submitted to Notification Center” confirms dispatch of the native action, not delivery to the recipient. If Notification Center remains open after an action, the widget asks you to close it. Custom widgets can use the same [notification data and commands](/omnishell/reference/context-data/#notification-snapshots).

A native macOS notification banner that overlaps the workspace bar can receive clicks. OmniWM temporarily places the affected bar panel behind the banner and restores its normal level when the banner goes away.

## Notification badges

Set **Settings > Bar > Notification badges** to **Dot** or **Text** to show each app's Dock badge at the upper-left of its existing icons. **Text** shows the Dock's count or symbol, using an ellipsis when it cannot fit. Badges are off by default.

The same app-wide badge appears on every matching icon, including expanded scratchpads. Focusing a window does not clear it. Apps without a Dock badge do not show one, and badges do not add otherwise absent app icons.

**Look for new ones every** controls how often badges update, from 1 to 60 seconds (default 5). Turning off badges or the Workspace Bar stops badge checks.

```lua
return {
    workspaceBar = {
        notificationBadges = "text", -- "off", "dot", or "text"
        notificationBadgeRefreshIntervalSeconds = 5,
    },
}
```

## Privacy indicators

While the bar covers the macOS menu bar, the logo of its **Apple Menu** widget shows macOS's privacy indicators: green for the camera, orange for the microphone, purple for screen and system audio recording, blue for location. With more than one the logo is striped like the old Apple logo. Hover over it to see which app uses what. Even a use of a fraction of a second stays visible for two seconds.

There is no setting to turn this off. On a bar without that widget, add **Privacy**, which shows the same indicators in any bar.

The recording and location indicators and the names of the apps come from macOS's system log, which only an administrator's account can read. In another account the logo shows the microphone, with its app, and the camera.

## Layout and appearance options

Configure position, height, and appearance in Settings:

- **Position** — overlap the menu bar, sit below it, or dock at **Bottom**, **Left**, or **Right**. Available globally and per display.
- **Full width** — span the whole edge, with the shell's `leading`, `center` and `trailing` widgets at its start, middle and end. With **Position → Overlapping Menu Bar**, an enabled full-width bar sets macOS's **Automatically hide and show the menu bar** to Always, including while automatic hiding or native fullscreen hides the bar. With **Position → Below Menu Bar**, it leaves macOS's menu-bar auto-hide preference unchanged. **Bottom**, **Left** and **Right** leave it unchanged too. When the last bar requesting automatic hiding moves to another position, is disabled or hidden with Toggle Workspace Bar, or OmniWM quits normally, your previous choice returns if the macOS setting still matches the value OmniWM applied. Otherwise, OmniWM keeps your new choice. A full-width bar overlapping the menu bar on another display can still request automatic hiding, because this is a system-wide setting. A crash can leave automatic hiding active; relaunch OmniWM and move its full-width bars to another position, disable them, or quit normally to restore the saved preference.
- **Run on past a Dock at the side** — A full-width bar below the menu bar (including one a notch setting moves there) or at the bottom spans the whole display width instead of stopping at a visible side Dock. It keeps its height and window level, so an auto-hidden macOS menu bar still slides over a bar below it.
- **Around the notch** — All bars offer `Off`, `Move Below Menu Bar` and `Right of Notch`. With **Full width** on, you can also choose `Left of Notch` or `Split Around Notch`. With it off, choose `Fill Left of Notch`, `Split — Active Left` or `Split — Active Right`. The two split choices put the active workspace on the side you choose. `Right of Notch` centers the bar without a notch, or places it 8 points to the right of the notch; offsets still apply.
- **Hide the bar until you need it** — reveal at the bar's edge and hide when the pointer moves inward past the bar and interactions end. See [Automatic hiding](#automatic-hiding).
- **Show it while holding** — reveal automatically hidden bars while holding a chosen modifier. Displays with automatic hiding off keep their bars visible.
- **Hide empty workspaces** — omit chips for workspaces with no windows.
- **Keep windows clear of the bar** — reserve space at the bar's selected edge for tiled and layout-fullscreen windows.
- **Hide it in full screen** — hide the bar on a monitor while that monitor shows a macOS native fullscreen window, and bring it back on exit; reserved tiled layout space is left untouched so windows do not shuffle around the fullscreen session.
- **Accent color** and **Text color** — from the style, or your own.
- **One display on its own** — choose it on the page to give it its own values. **Match all displays** takes them back.

Overlapping placement reserves only the space below the menu bar reached by the bar's actual bottom edge, after applying Y offset and constraining it to the display. A bar that fits entirely within the menu-bar area adds no reservation. Below-menu-bar, bottom, left, and right placement continue reserving the configured bar thickness regardless of offsets.

### Bottom and side placement

```lua
return {
    workspaceBar = {
        position = "bottom", -- also "left" or "right"
    },
}
```

Placement follows the usable display edge, avoiding a visible Dock. X/Y offsets still apply (positive X moves right; positive Y moves upward). **Keep windows clear of the bar** reserves the configured bar thickness at the selected edge, including layout-fullscreen windows; offsets do not change that reservation.

Side bars stack upright labels and icons and scroll vertically when needed. **Thickness** (`height` in `settings.luau`) controls their width. Drag-and-drop follows the bar's horizontal or vertical order. Stats, hover previews, workspace rename panels, hidden-icon panels, and the fallback OmniWM menu open inward from the displayed bar or icon.

Notch modes, including **Fill Left of Notch**, are ignored at bottom/left/right without changing your saved preference. Existing visibility settings still apply; automatically hidden bars remain overlay-only.

### Automatic hiding

Turn on **Hide the bar until you need it** for all displays or for one:

```lua
return {
    workspaceBar = {
        autoHide = true, -- default: false
        autoHideRevealDelayMilliseconds = 0, -- 0-1000
        autoHideHideDelayMilliseconds = 0, -- 0-1000
    },
}
```

The bar appears when the pointer touches the edge along its span, not anywhere along the display edge. Once visible, it stays up while the pointer moves along that edge on the same display. It hides when the pointer moves inward beyond the bar's thickness (height for horizontal bars, width for side bars) and interactions end. Menus, popups, previews, renaming, and sheets retain their display's bar; dragging can retain visible bars across displays.

When **Mouse Warp** routes the same edge to another display, pause over the bar to reveal it. Keep pushing toward the other display to cross. You can also cross through the gap between split panels.

The reveal edge follows the bar's placement and offsets. With no vertical offset, top bars reveal at the screen edge; below-menu-bar placement retains the path across the menu bar to the bar itself. There is no extra activation or retention padding and no animation.

**Wait before showing** is how long the pointer must stay at the edge before the bar appears; leaving the edge sooner cancels the reveal. **Wait before hiding** is how long the bar stays after the pointer moves inward past it and interactions end; returning to the bar sooner cancels the hide. Both default to 0 ms, apply to every display that auto-hides, and accept up to 1000 ms.

Auto-hidden bars never reserve layout space, even while visible. Manual hiding, disabling, and native-fullscreen suppression take precedence. Touching the edge or holding the reveal modifier can reveal an auto-hidden bar. The modifier hold delay applies only to the modifier trigger, and the auto-hide delays only to the pointer.

`autoHide = false` keeps a display's bar visible even when a reveal modifier is configured, and **Keep windows clear of the bar** still applies. For modifier-only reveal, enable `autoHide`, choose a `revealModifier`, and turn off **Show it at the screen edge** (`edgeReveal = false`). Releasing the modifier hides the bar even when the pointer rests at the edge. For example, keep external bars visible while revealing the built-in display's bar on hover or Control+Shift. The example omits the override's generated identity fields; keep those from the override saved by the per-display settings editor:

```lua
return {
    workspaceBar = {
        autoHide = false,
        revealModifier = "controlShift",
    },
    monitorBarOverrides = {
        {
            monitorName = "Built-in Retina Display",
            autoHide = true,
        },
    },
}
```

### Additional appearance controls

- **Fill Left of Notch** — an additional notch mode that fills the menu-bar area left of the notch, covering application menus. Without a notch it uses the left half of the menu bar. When effective at a top position, this mode always hides in native fullscreen, regardless of **Hide it in full screen**. Widgets span the whole area, with trailing widgets at the bar's right edge; when they do not fit, they give way in the order under **When widgets don’t fit** instead of running under the notch. When macOS expands its menu bar overflow over the bar, the bar hides until the overflow collapses.
- **Menu bar appearance** — a bar placed over the menu bar (**Overlapping Menu Bar** without **Full width**, including **Fill Left of Notch**) draws dark while the menu bar is dark, even when OmniWM is light. What counts is where the bar ends up: on a notched display, **Move Below Menu Bar** places it below the menu bar, so it follows the OmniWM appearance there while the same settings draw dark on a display without a notch. Bars in other positions, and full-width bars that hide the menu bar, follow the OmniWM appearance.
- **Icons you’re not in** — how strongly the icons of other apps show, from 0 to 100%.
- **Background** — from the style, none, or black. None hides the bar's material, tint and border and keeps its contents interactive.
- **Boxes behind the items** — show or hide backgrounds behind workspace groups, floating windows, scratchpads, and stats.
- **Highlight where you are** — show or hide the focused-workspace outline and focused-icon glow.

A single display can have its own values for these too. See the [Settings Reference](/config/settings-reference/#workspacebar) for keys and defaults.

### Show an app’s menu bar item in the workspace bar

Right-click the bar, choose **Edit Bar… > Add Widget**, and pick a running app under **Menu Bar Items**. Click the new item on the bar to change how it appears or opens. See [Menu bar apps](/omnishell/configuration/bars-drawers/#menu-bar-apps) for snapshots, click behavior and separate options for each item.

## Keep your macOS menu bar icons

To keep the real macOS menu bar icons, such as Wi-Fi, the clock or an app like Stats, live and clickable next to OmniShell's bar:

1. Set **Position** to **Overlapping Menu Bar**.
2. Turn off **Full width**.
3. Set **Around the notch** to **Fill Left of Notch**.

The bar covers the app menus on the left, and the macOS icons stay on the right. On a display without a notch, it covers the left half of the menu bar. For one even strip, set **Background** to **Black**, and turn off the menu bar background in macOS's Menu Bar settings.

Use **Width left of the notch** to choose a narrower width in points, for all displays or for one. App menus wider than the bar remain visible to its right. See [`fillLeftOfNotchWidth`](/config/settings-reference/#workspacebar).

## Excluding apps and overriding icons

Exclude individual apps or choose alternate app icons across all monitors in Settings. Icon overrides can also be configured in `settings.luau` (see [Configuration](/config/configuration/)). Use a bracketed string key for each bundle ID so the periods stay part of its name.

```lua
return {
    workspaceBar = {
        iconOverrides = {
            ["com.example.App"] = "icons/custom.icns",
            ["com.cmuxterm.app"] = "bundle-resource:AppIconDark",
        },
    },
}
```

`bundle-resource:` loads a named image packaged inside the selected app. The Settings picker discovers likely app-icon resources on demand; runtime-generated or downloaded Dock icons may not be available. Absolute paths are used as written, `~` expands to your home directory, and relative paths are resolved from the directory containing `settings.luau`.

:::note
Overrides affect only the workspace bar. A valid override takes precedence over the app's standard icon; an unavailable or invalid image falls back to the standard icon, then the dashed placeholder when no app icon is available. OmniWM does not watch image files; use Replace to reload a file changed in place.
:::
