---
title: macOS Fusion
description: Move, stack and resize windows in the Niri layout with the mouse, the way macOS does it.
sidebar:
  order: 9
---

With **macOS Fusion**, you arrange the Niri (scrolling) layout with the mouse, the same way you move windows anywhere else in macOS. Drag a window by its title bar and the other windows make room for it as you go, so you always see where it will land. Let go and it drops into place. You can also put windows into stacks and take them out again, resize them by their edges, and carry a window to another display.

There is nothing to turn on. Native title-bar movement works on landscape and portrait Niri strips and in Dwindle. The examples below show horizontal Niri; vertical strips use the corresponding vertical and horizontal directions. Dwindle uses its own tile and group placement rules; see [drag guidance](/guides/tips/#swap-windows-by-dragging).

:::tip
macOS has its own tiling, which starts when you drag a window to a screen edge or hold `Option`. It gets in the way of dragging. If any of it is on, **Settings > Windows** lists the macOS settings to turn off and give you a button that opens **Desktop & Dock**.
:::

## Moving a window

Drag the window by its title bar. It lifts off the strip and follows the pointer, and its old place stays open as an empty **home spot**.

On a horizontal strip, aim with the centre of the title bar, even if you grabbed it near one end. Near the screen edge the drop target shifts towards the pointer.

**The place where it lands lights up**, above all windows, and a label beside the pointer says it in words: "Right of Mail", "Above Notes", "As a tab with Editor". It always shows what happens if you let go now, also before a gap has opened. Over its old place you only see an outline.

![Dragging Notes past the window next to it: a narrow gap opens on Editor's far side, and Notes lands there on release.](../../../assets/macos-fusion/move-neighbour.svg)

![Pausing on Mail moves the home spot next to it, and the windows in between slide over.](../../../assets/macos-fusion/move-shelf.svg)

![A quick release over the left half of a window lands yours on its left, and over the right half on its right.](../../../assets/macos-fusion/target-halves.svg)

- **The window next to it:** pause over its far third to swap places. A narrow drop space opens beyond it. Pausing over the third nearest the home spot keeps the original order.
- **A window further along:** pause on it. When everything involved fits on screen, the home spot moves next to it and the windows in between slide over. What you see is where the window will land.
- **Which side:** pause over the left or right third to land on that side. Pausing over the middle third opens a [stacking hint](#stacks-and-tabs) when the target has room for one.
- **Quick release:** you can sweep across several windows. If you let go before a gap or hint opens, the left half of the target lands your window to its left and the right half to its right. This also applies to the window next to you.
- **Changing your mind:** move back over the home spot, or over the half of a window that faces it, and the window goes back to its old place. Or press `Escape` while you still hold the button: everything goes back at once, and the window follows the pointer until you let go.
- **The view stays:** after a drop, the strip goes back to where it was before the drag if the dropped window is visible there.
- **Drag a window by its title bar.** Drags inside a window are left to the app. In **Settings → Mouse** you can choose keys that let you move a window with the left button, or resize it with the right one, from anywhere inside it.
- **Clicking doesn't scroll:** pressing on a window that is only partly on screen doesn't move the strip. A plain click scrolls it into view when you let go.

## Reaching windows off screen

When you pause on a window that runs off the screen, a drop space opens beside it and the strip scrolls just far enough to bring it under the pointer.

![A drop space opens beside Terminal, which runs off the screen, and the strip scrolls it under the pointer.](../../../assets/macos-fusion/drop-space-edge.svg)

To reach windows further away, hold the pointer at the left or right edge of the screen. After a short moment the strip scrolls that way at a steady speed, and the drop space moves along beside each window that reaches the pointer. Move away from the edge to stop. If you let go while it's still scrolling, the window lands where the drop space shows.

![Holding the pointer in the edge zone scrolls the strip, bringing in the windows beyond.](../../../assets/macos-fusion/edge-scroll.svg)

## Stacks and tabs

A **stack** is a column with several windows, one above another.

![Dragging Notes down past Files: Files slides up, and Notes lands at the bottom.](../../../assets/macos-fusion/stack-reorder.svg)

![Dragging Notes sideways out of the stack gives it its own column.](../../../assets/macos-fusion/unstack.svg)

![Resting in the middle third of Editor opens a landing hint above or below it.](../../../assets/macos-fusion/stack-centre.svg)

- **Reorder a stack:** drag a stacked window up or down. The other windows slide past it, and each keeps its own height.
- **Take a window out:** drag a stacked window sideways. Once a bit less than half of it is outside the column, it leaves the stack and a drop space opens beside the column on that side. From then on it's an ordinary drag.
- **Stack onto a window:** drag your window over the middle third of another window and rest there a moment. A thin **landing hint** opens above it (over the top half) or below it (over the bottom half); let go while it shows to join that stack. Move on to the left or right third and the hint closes. A window with less than 300 points on screen has no middle third; for a window partly off screen, the thirds are those of the visible part.
- **Width:** the new stack keeps the width of the column you stacked onto, and widens if your window can't be that narrow.
- **Not enough room:** if the windows can't all be as short as the stack needs, because an app won't let its window get that short, OmniWM takes the stacking back and shows a message over the window that went back. The same happens when a keyboard move or a resize leaves a stack without room. Taking windows out of a stack is never undone.
- **Moving a whole stack:** a stack can't be dragged as a whole. Move its windows one at a time, or make the column tabbed first and drag it by its title bar.

In a **tabbed column**, drag the title bar to move the column with all its tabs, drag an entry in the tab rail, or a tab in the top bar, to pull that tab out, and rest a window over the column's middle third to add it as a tab: a blank entry appears right after the active tab, and letting go adds the window there. With **Tabs of stacked windows** set to **Hidden**, the window still joins as a tab, but no blank entry shows. Pulling a tab out needs the rail, so it isn't available while **Tabs of stacked windows** is set to **Hidden**.

![Moving a tabbed column, pulling one tab out of its rail, and adding a window as a new tab.](../../../assets/macos-fusion/tabbed-columns.svg)

## Resizing

Dragging an edge or corner resizes a Niri tile in either orientation. The double-click examples below show a horizontal strip.

![What a double-click does on a window's edges and title bar.](../../../assets/macos-fusion/double-click.svg)

| Double-click | Window alone in its column | Window in a stack | Tabbed column |
| --- | --- | --- | --- |
| Top or bottom edge | Nothing | The stack becomes tabbed | The tabs become a stack again |
| Left or right edge | That side stretches to the screen edge; again, the earlier width | Same, for the whole column | Same, for the whole column |
| Title bar | The column goes to full width; again, back to how it was | Same, for the whole column | Same, for the whole column |

- With **The window you’re in** set to **Always**, a left or right edge double-click widens the column by the same amount and keeps it centred, so it doesn't reach the screen edge.
- A title-bar double-click puts the column back at its earlier width and place. If you resize it while it's at full width, the next double-click goes to full width again.
- Double-clicks on the controls OmniWM recognizes in a title bar, such as buttons, a tab’s close button and text fields, still go to the app.
- **Unreleased** (available when building from `main`). To leave every title-bar double-click to the app and macOS, turn off **Double-click a title bar to resize a tiled window** in **Settings > Mouse**. Edges keep working.
- **Next Size** (`Control + Option + S`) and **Previous Size** (`Control + Option + Shift + S`) step through the preset widths around the column's centre. The cycle starts from the window's width: if that is visually a preset, the first step goes to the next one. A full cycle from a preset brings the window back to the width and place it started at.

**Next Column or Row Size** and **Previous Column or Row Size** also cycle through preset widths. All four commands can skip presets that would leave the width unchanged because a window is already at its minimum size. If no preset gives a distinct width, the cycle advances to its usual next stop.

![Widening Editor by its right edge: on release, the windows to its right slide over.](../../../assets/macos-fusion/edge-drag.svg)

Drag a window's edge or corner to resize it as anywhere in macOS. When you let go, the windows around it slide to make room. After a left or right edge drag, the side you didn't drag stays where it is. In a stack, dragging the edge between two windows changes their share of the column; the stack's outer top and bottom edges don't resize, and a stack or a tabbed column always fills its column's height. A window alone in its column can be dragged shorter from its top or bottom edge; it then rests at the bottom of its column.

## Peripheral Vision

**The next window peeks in** keeps a strip of the next window in view at each screen edge that has more windows beyond it. Click a peek to bring that window into view. Columns and resizes leave room for the peeks, and when a scroll ends on a peek, the view slides a little so it stays clear.

![A narrow strip of the next window shows at each screen edge with more windows beyond.](../../../assets/macos-fusion/edge-peek.svg)

It is set as a share of the display's width, from 0% to 10%. It starts at 0%, which turns it off. Each display can have its own value: pick the display at the top of **Settings > Windows** and set **The next window peeks in**. An edge shared with another display shows no peek.

**The edge arrow** works without a peek too. Move the pointer to the edge of the display, and an arrow appears where windows wait beyond it. After a short moment a plate beside it names the next one and says how many follow. Click to bring it into view; keep clicking to go on. Windows you already see are skipped. With focus following the mouse, resting at the edge does the same, and a line around the arrow shows how long. Turn it off with **Click the edge arrow to see the next window** in **Settings > Mouse**.

## More than one display

Drag a window onto another display and it joins that display's strip: a drop space opens beside the window under the pointer, on the side of the half you're over, and everything works there as on the first display, including stacking. On a display with no windows, let go and the window lands there. It keeps the width it has on screen, up to what that display allows.

![Dragging Notes from one display onto the strip of another.](../../../assets/macos-fusion/two-displays.svg)

At the edge between two displays, the pointer holds for a moment while the strip can still scroll that way. Keep pushing to cross, or flick quickly to cross at once. A display that doesn't use a horizontal Niri strip (a Dwindle workspace, a portrait display or a fullscreen app) gets OmniWM's usual move instead.

## Undo and Redo

**Undo** (`Control + Option + Z`) takes back the last change to the windows in the workspace in front: a move, a stack, a resize or a column turned into tabs, from the mouse or the keyboard. Press it again to go further back, up to 20 changes. **Redo** (`Control + Option + Shift + Z`) puts back what Undo took back. Both keys can be changed under **Undo and redo for windows** in **Settings > Windows**. They work on every Niri workspace, on portrait displays too.

- Each workspace keeps its own history.
- A move to another workspace or display can be undone on either side, and undoing it changes the other workspace too, even one that isn't on screen. A swap between two displays is undone on both.
- Windows that closed since are left out, and windows that opened since stay where they are.
- The history lasts until OmniWM quits. A workspace switched to Dwindle keeps its Niri arrangement and its history for when it switches back.

## Good to know

- **The diagrams show horizontal Niri strips.** On a vertical strip, swap the scroll and stack axes. Dwindle uses its own [drag targets](/guides/tips/#swap-windows-by-dragging). Undo and Redo, and the slide when a window is minimized or hidden, work on every Niri workspace.
- **Widths are yours to set.** On a horizontal strip **Visible columns** starts at **Off**, leaving each column at its own width. Set a number and columns grow to fill the display when fewer are open. A new window opens at the span set in **New columns**, or as wide as its app makes it with **App’s own**. The **Keeping sizes** settings decide what keeps its size when a window is already open, is pulled out of a stack, moves with its workspace to another display, or when the layout settings change.
- **The ends of the strip** can stay on screen: with **No empty space past the ends**, focusing or closing the first or last column leaves no empty space past the end. With **The window you’re in** set to **Always**, the focused column is still centred.
- **A strip that fits is centred** as a whole when **Center columns that all fit** is on.
- **Drags cut short** put the layout back as it was before the drag.

## Settings

All in **Settings → Windows**, with **Scrolling columns** selected. The config file keys are in the [settings reference](/config/settings-reference/).

| Setting | What it does | Default |
| --- | --- | --- |
| **Visible columns** (`fitToVisibleContainerCount`, `visibleContainerCount`) | With fewer columns than this number, columns grow to fill a landscape display; Off leaves every column at its own width | Off |
| **No empty space past the ends** (`keepStripEndsOnScreen`) | Focusing or closing the first or last column leaves no empty space past the end of the strip, except that **The window you’re in** set to **Always** still centres the focused column | Off |
| **The next window peeks in** (`edgePeekPercent`) | How much of the next window stays in view at each screen edge with more windows, as a share of the display's width | 0% (off) |
| **New columns** (`defaultContainerPrimarySpan`) | The span a new container starts at. **App’s own** (`"app"`) uses the app's width in a horizontal strip or height in a vertical strip | 50% |
| **Windows that are already open** (`keepExistingWindowWidth`) | A window already open when OmniWM first tiles it keeps its width in a horizontal strip or height in a vertical strip | Off |
| **Windows pulled out or gathered** (`keepSizeOnUnstack`) | A window moved out of a stack, or gathered into a new column, takes the size of the column it came from | Off |
| **Workspaces moved to another display** (`keepSizesOnDisplayMove`) | A workspace moved to another display keeps its automatically sized columns as they are | Off |
| **When these settings change** (`keepSizesOnSettingsChange`) | Changing Visible columns or the default span leaves open columns as they are | Off |
| **Undo** | Take back the last change to the windows in this workspace | `Control + Option + Z` |
| **Redo** | Put back what Undo took back | `Control + Option + Shift + Z` |
