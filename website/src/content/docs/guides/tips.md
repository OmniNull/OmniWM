---
title: Tips
description: Mouse, trackpad, and workspace tricks that make OmniWM faster to drive.
sidebar:
  order: 6
---

## Name your workspaces

Create named workspaces in Settings to organize by project or context — emojis work too 🥳.

## Tame problem apps with rules

Use [App Rules](/features/app-rules/) to exclude problematic apps from tiling or assign them to specific workspaces.

## Swap windows by dragging

Drag a tiled window by its title bar to rearrange it or move it onto another display. Native title-bar movement is always available. In [Overview](/features/overview/#arranging-windows), drag any window to any place on any workspace, or press `Command + Return` and type where it should go.

Niri rearranges columns and windows while you drag. In Dwindle every tile offers five places: left, right, above and below insert your window there, and the center swaps the two. Dividers between tiles and the edges of the workspace work too. A Dwindle tab group moves as one tile. Dragging an individual tab by its rail moves just that tab.

While you drag, the place where the window lands lights up above all windows, and a label beside the pointer says it in words, such as "Left of Mail" or "Swaps with Notes". Press `Escape` before you let go to put everything back.

Moves work between Niri and Dwindle in any combination. **Dragging a group to another display takes** in **Settings → Mouse** chooses whether a title-bar or modifier drag carries the whole group or only the active window. A whole group moved into Niri becomes a tabbed column. When something doesn't fit there, the label says so before you let go: a window that is too tall to stack gets a new column at the end, and a swap that doesn't fit is refused. A drop on a fullscreen space cancels.

To move a tile from anywhere inside it, choose the keys for **Move a window with the left button and** under **Settings → Mouse**. This defaults to **Off**. Hold exactly the chosen keys and left-drag. You can use the same keys for right-drag resizing or choose different ones. OmniWM takes the matching left press even at a tile edge or when you click without dragging. Choose a shortcut you don’t need for clicks in your apps.

To move a window to another display, hold the modifier and drag the pointer across the display edge. The place lights up there. Release to move or swap, or bring the pointer back to keep arranging windows on the original display. The **Move windows** trackpad gesture stays on the starting display.

On the starting display, Niri makes room as you drag. Pause over a column to stack, then lift to settle. A tabbed column moves together. In an ordinary stack you move one window. In Dwindle, drag a tile or group over another tile’s middle to swap, near its edge to insert beside it, or over a divider to insert between tiles. Lift to settle. Undo takes back a move.

## Resize a window

Drag a tiled window's edge or corner to resize it. Niri and Dwindle adjust the layout while you drag, and the change finishes when you release. Hold `Option` during an edge drag to resize around the center. Trackpad and keyboard resizing also update the real windows directly.

To resize from inside a tile, choose the keys for **Resize it with the right button and** under **Settings → Mouse**. Hold that modifier and right-drag inside the tile. Where you start the drag chooses the corner, and keyboard focus stays where it was. In Dwindle, the gesture uses the opposite edge if the chosen one has no movable split. Choose **Off** to disable the gesture.

## Scroll the strip with a mouse wheel

Hold `Option + Shift + Mouse Scroll Wheel` (default, configurable) to scroll along the active Niri primary axis: left/right in horizontal orientation or up/down in vertical orientation.

If a smooth mouse wheel needs too much movement to switch columns, find **Scroll columns** under **Settings → Trackpad** and increase **Mouse wheel speed**. The default `1.0x` preserves existing behavior. Higher values speed up window navigation without changing normal scrolling in apps or trackpad sensitivity. The same setting is available as `mouseWheelSensitivity` in the `gestures` table.

## Trackpad gestures

Use three or four fingers (configurable) to scroll along the active Niri primary axis; direction can be inverted. Workspace switching and window move/resize also support two fingers, but column scrolling does not.

A contact that macOS labels as a palm or the side of a hand, or one much larger than a fingertip, does not count toward a gesture's finger count. A palm resting on the trackpad therefore neither turns a two-finger scroll into a three-finger gesture nor stops a three-finger swipe made beside it.

**Comes to rest** under **Settings → Trackpad → Scroll columns** chooses how the strip responds:

- **At a column** (default) — the scroll snaps to the nearest column.
- **Anywhere** — free inertial scrolling with rubber-band edges.

All five gesture assignments appear together on the **Trackpad** page. You can select fingers while a gesture is off. If the fingers are taken, the row asks which gesture should give way and says what would turn off. Turning off **Scroll columns** also turns off modifier + mouse-wheel column scrolling.

If a workspace swipe needs too much finger travel, find **Switch workspaces** and increase **Speed**. The default is **1.0x**. At **2.0x**, once a swipe starts, half the finger travel switches.

## Move and resize with the trackpad (opt-in)

Enable **Move windows** or **Resize windows** in **Settings → Trackpad** to drag the tiled window under the pointer without clicking. Both layouts rearrange as you move. Lift to settle. Resize adjusts the nearest movable edges. The pointer stays in place.

Choose two, three, or four fingers for each action. Defaults are four fingers to move and three to resize, with both actions disabled. Column scrolling is on by default with three fingers, so the Resize row first asks which of the two you want; pick another finger count (two fingers can intercept normal scrolling in apps) or turn off **Scroll columns**. A window gesture needs a finger count unused by other enabled OmniWM gestures, including column scrolling, workspace switching, and Overview. Settings shows what would turn off before it changes anything. You can also reassign or disable those gestures yourself. Adjust the **Speed** of each independently. At the default Move speed of **2.0x**, half a trackpad sweep travels one starting-screen width. Resize starts at **1.0x**.

Turn off matching macOS gestures in **System Settings → Trackpad → More Gestures** to prevent Mission Control, App Exposé, or full-screen app switching from firing alongside window gestures.

## Workspace swipe (opt-in)

Opt in under **Settings → Trackpad**: swipe with a configurable finger count (2/3/4) and axis (horizontal/vertical) to switch to the next/previous workspace on the monitor under the cursor, one switch per swipe. When sharing fingers with enabled column scrolling in Niri, workspace swipes use the perpendicular axis on each display: vertical for horizontal Niri containers, horizontal for vertical containers. Otherwise, they use the selected axis.

:::caution[Mission Control can intercept vertical swipes]
For vertical swipes with three or four fingers, first turn off Mission Control in System Settings → Trackpad → More Gestures so macOS does not intercept the gesture.
:::

## Choose how windows move

**Unreleased**. In **Settings → Movement**, choose a **Feel** to preview a one-column slide. Try **Gentle** for a slower glide or **Crisp** for a quick stop. **Balanced** is the default. In Dwindle, only the pace changes. Fine-tune **Speed** below the preview. Speed also affects OmniShell widgets, popouts and drawers.

If a slow app falls behind when you switch or scroll through Niri columns, try **Show pictures while columns slide**. It needs Screen Recording permission. The windows keep moving underneath, and their content updates up to five times a second until they stop.

## Animate workspace switches from the keyboard

Turn on **Slide to the next workspace** in **Settings → Movement** to animate workspace changes from shortcuts, the command palette and `omniwmctl`. This requires animations and Screen Recording permission. If the switch is unavailable, check whether macOS Reduce Motion is on.

**Direction** defaults to **Like a swipe**. Choose **Sideways** or **Up and down** to set a fixed direction for these switches. Trackpad swipes still follow your fingers.
