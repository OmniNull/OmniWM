---
title: Dim Inactive Windows
description: Darken or lighten every window except the focused one, so the window you work in stands out.
sidebar:
  order: 10
---

:::note[Unreleased]
Dim Inactive Windows is available when building from `main`.
:::

**Dim Inactive Windows** moves every managed window except the focused one toward black or white, so the window you're working in stands out. It's off by default. Turn it on in **Settings → Appearance → Window Borders → Dim Inactive Windows**, with the **Dim Inactive** tile in the [status-bar menu](/features/hidden-bar/#the-status-bar-menu), or with the **Toggle Dim Inactive Windows** shortcut, which has no default keys.

- **Dim Toward** — **Dark** moves inactive windows toward black, **Light** toward white.
- **Strength** — how far they move, from 0 to 100%. The default is 5%.
- **Displays** — turn off a display to keep its windows at full brightness. A display can only opt out; it can't turn dimming on while the main switch is off.

Only windows you can see dim. Unmanaged windows, OmniWM's own windows, utility and Picture in Picture windows, and every window on a display showing a native full-screen Space keep their normal brightness. A focused sheet or dialog keeps its window bright, and a focused native full-screen window keeps other displays dimmed. Dimming pauses while an unmanaged app or nothing has focus and while Overview is open, and it waits for workspace slides to finish. To keep an app bright, add an [app rule](/features/app-rules/) with **Keep Matching Windows Bright**.

If OmniWM quits unexpectedly while windows are dimmed, the next launch restores them.

## Settings and automation

The setting lives in [`borders.inactiveWindowDimming`](/config/settings-reference/#borders), and display opt-outs in [`monitorBorderOverrides`](/config/settings-reference/#per-monitor-overrides). Every way of changing it saves the setting:

| From | Read | Change |
| --- | --- | --- |
| `omniwmctl` | `query inactive-dimming` | `command toggle-inactive-dimming`, `command set-inactive-dimming <on\|off>`, `command set-inactive-dimming direction <dark\|light>`, `command set-inactive-dimming strength <0-1>` |
| `init.luau` | the [`inactiveDimming` read](/config/init-luau/#reads) | `omniwm.cmd.toggleInactiveDimming()`, `omniwm.cmd.setInactiveDimming("on")`, `omniwm.cmd.setInactiveDimming("direction", "light")`, `omniwm.cmd.setInactiveDimming("strength", 0.2)` |

Strength is a number from `0` to `1` everywhere outside the Settings slider, so `0.05` is 5%.
