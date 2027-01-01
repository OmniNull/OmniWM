---
title: Overview Mode
description: See every window on every workspace at once, find one, and put it anywhere.
sidebar:
  order: 3
---

Press `Control + Option + O`. Overview shows all workspaces of a display as one map, and every window stands where it really stands: side by side in a Niri row, split in Dwindle, or floating on top.

- Each workspace is a colored block with its number and name. **You’re here** marks the one you came from.
- A Niri row shows all its windows, also those scrolled out of sight. The bracket above it marks the part your display shows.
- Small windows show their icon and title only. Point at one to read its whole title.
- Empty workspaces are small tiles. The dashed one at the end makes a new workspace.

Every display shows its own workspaces. They keep their places from one opening to the next, so you soon know where to look. They only move when that makes your windows clearly larger. **Hide empty workspaces** in the workspace bar’s settings also applies to Overview on that display, except for the workspace you’re on.

Press `Control + Option + O` again to leave. Turn Overview off in **Settings → Overview** if you don’t use it. Its shortcut, mouse button, trackpad gesture and commands then stop opening it, and they return when you turn it on again.

## Finding and focusing windows

Just type. Titles and app names are searched, including windows behind the front one in a tabbed column or group. Everything else steps back, the found letters stand out, and the count at the right says how many of your windows match.

| What you want to do | How |
| --- | --- |
| Go to a window | Click it, or choose it and press `Return`. |
| Choose with the keyboard | Use the arrow keys. `Left` and `Right` stay in the workspace, `Up` and `Down` go to what you see above and below. |
| Go through all windows in order | Press `Tab` or `Shift + Tab`. |
| Go to the next or previous display | Press `Control + Tab` or `Control + Shift + Tab`. |
| Go to a workspace | Click its empty space, or choose the empty workspace and press `Return`. |
| End the search | Press `Escape`. The view from before the search returns. |
| Leave Overview | Press `Escape` again or click beside the workspaces. You land on the chosen window. |
| Close a window | Press `Command + W`, or point at the window and click its close button. |

The query can be edited as usual: `Command + A` selects it, `Option + Backspace` deletes a word, `Command + Backspace` everything, and `Command + C`, `Command + X` and `Command + V` copy, cut and paste.

Windows in a tabbed column or group share one place. Use the arrows on it, or click the count and choose a title. That only changes which one you see until you go to it.

You can change the keys for displays, choosing and closing in **Settings → Shortcuts → Overview**. If one of them is also the shortcut that opens Overview, that shortcut wins. An active global shortcut wins over a search editing key.

## Coming closer

Overview opens with everything in sight. To see more of a workspace:

- Click its **name**. Overview comes closer and stays open.
- Pinch with two fingers, or hold `Command` and scroll. The spot under the pointer stays where it is. `Option + Shift` and scroll does the same.
- Press `Command + Plus`, `Command + Minus`, and `Command + 0` for everything, or use the magnifiers at the top right.

Once you’re closer, scroll or drag the background to look around, and use the workspace buttons at the top left to jump. Pinch a window up to its real size and let go to open it.

If you’d rather start closer, raise **Zoom when it opens** in **Settings → Overview**. Zooming inside Overview never changes that setting. There you’ll also find the scroll direction, the mouse wheel speed, a mouse button that opens Overview, and the colors.

## Arranging windows

**With the mouse,** drag a window anywhere. The exact place lights up before you let go, and the words next to it say what will happen, as in *To 2 Design, right of Ideas*.

- Drop near the side of a window for a new Niri column, above or below it to stack.
- In Dwindle, the lit half of a window shows where yours goes.
- Drop on a workspace’s name or its button to send the window there without choosing a place. Hold it there to come closer first. The old view returns when you let go.
- Drop on the dashed block for a new workspace.
- Drag a floating window to where it should float.
- Drop a window on its own place, or press `Escape`, to leave it where it was.

**With the keyboard,** choose a window and press `Command + Return`, or click **Move…**.

1. Say where: type a window’s title or a workspace’s number or name, or walk with the arrow keys.
2. The place lights up, with the words next to it.
3. `Return` puts the window there. `Escape` leaves it where it was.

A floating window has no such place, so drag it instead.

Your usual shortcuts for [moving windows](/guides/keyboard-shortcuts/#move-window), columns and workspaces also work on the chosen window. Whole columns can only move between Niri workspaces.

**Undo** with `Command + Z` or the button in the message, and redo with `Shift + Command + Z`. That covers the last 20 moves since you opened Overview.

The moved window stays chosen, and OmniWM switches to its workspace behind Overview. Places where a window can’t go, because it wouldn’t fit there or because another one is in full screen, don’t light up.

## With the trackpad

Turn on the Overview gesture in **Settings → Trackpad**. Swipe up with three or four fingers and Overview follows them, like Mission Control. Let go past halfway or flick to open it, let go early to cancel, and swipe down to close. With animations off in OmniWM or **Reduce Motion** on in macOS, it opens and closes at once.

Scrolling follows the **Natural scrolling** setting of macOS. **Scroll the other way** in **Settings → Overview** reverses it, and **Mouse wheel speed** changes the wheel only.

If another app comes to the front, Overview closes without taking the focus back.

:::note
Pictures of windows need the optional **Screen Recording** permission. Without it, every window shows its app’s icon and everything else works the same.
:::
