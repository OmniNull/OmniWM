---
title: Multi-Monitor Setup
description: Arrange your displays the way they stand on your desk. OmniWM keeps windows off the display beside them, for as long as it runs.
sidebar:
  order: 4
---

Arrange your displays in **System Settings > Displays > Arrange** the way they stand on your desk. OmniWM does the rest while it runs, and macOS puts everything back when it quits.

**Unreleased** (available when building from `main`). Version 0.9.7 doesn't arrange displays yet. There you [build the staircase yourself](#arrange-them-by-hand), and the Custom Map is called **Custom Arrangement**.

## Monitor Setup

The setup opens by itself when OmniWM first sees more than one display. You can run it again with **Set Up Displays…** in **Settings > Displays**.

1. **Your Displays.** Check that the picture shows your desk. **Show Numbers on Screens** tells you which display is which, and **Open Display Settings…** takes you to where you drag them. Leave **Keep hidden windows out of sight** on.
2. **Give Every Display a Workspace.** A window can only move to a display that has one.

Already using OmniWM? Then you don't need the setup. If your displays share an edge and you use the Niri layout, OmniWM tells you and offers **Fix It**, unless you turned on **Show pictures between two displays**.

## Automatic arranging

With the Niri layout, windows scroll past the edge of a display. If another display starts right there, they would show up on it. OmniWM has to hide them, and you see empty space at that edge.

**Keep hidden windows out of sight** in **Settings > Displays** solves this. While OmniWM runs, it keeps your displays corner to corner: the widest one at the bottom left, each narrower one up and to the right. Nothing starts at a display's edge anymore, so windows can scroll past it.

You keep working with your real desk:

- Shortcuts, the display order and windows you move follow the way your displays stand.
- **The pointer crosses like on your desk** stays on, so the pointer crosses between displays the same way.
- **System Settings > Displays** shows your desk too. While that page is in front, your displays are back where you put them. Drag them as you like. OmniWM arranges them again when you leave.
- macOS puts your displays back when OmniWM quits.
- OmniWM arranges them again after you connect or unplug a display, change a resolution or wake them up, and when a game with its own resolution ends.

If OmniWM can't arrange your displays, the line under the switch says why, for example because they mirror each other. If another app keeps moving them, OmniWM stops and offers **Resume**. To turn arranging on and off with a key, assign **Toggle Automatic Display Arranging** in **Settings > Shortcuts**.

Good to know:

- macOS and other apps see the corner-to-corner positions. A narrower display on the left of your desk is on the right for them, so a Dock on the left or right side of the screen can move to another display.
- On a portrait display, windows scroll up and down. OmniWM still hides the ones past its top edge while another display is connected.
- Displays stacked above each other stay as they are, unless one of them scrolls up and down.
- In rare cases, another app's display change leaves them corner to corner after OmniWM quits. Then drag them back once in System Settings.

## Arrange them by hand

If you'd rather not let OmniWM move your displays, turn the switch off and build the staircase yourself:

1. In **System Settings > Displays > Arrange**, put the widest display at the bottom. Place the next one so that its bottom-left corner touches the lower display's top-right corner, and continue like that.
2. In **Settings > Displays**, turn on **Use your own map** and drag the displays to where they really stand.
3. Leave **The pointer crosses like on your desk** on.

Did you build this staircase before OmniWM could? Put your displays back the way they stand, turn **Keep hidden windows out of sight** on, and turn the Custom Map off. **Set Up Displays…** takes you through it.

## Custom Map

A Custom Map is for directions that should differ from your desk. Displays in the same row or column can exchange focus, windows and the pointer. A display that only sits diagonally from the others can't be reached.

OmniWM remembers a map for each set of connected displays. Your laptop can sit below a display at home and beside another one at work. If no map fits exactly, OmniWM uses the smallest saved one that has all connected displays, and otherwise your desk. Editing or resetting a map saves it for the displays connected now and leaves the others alone.

Workspace homes and other per-monitor settings are separate from these maps. See [`routing` in the Settings Reference](/config/settings-reference/#routing) for the format.

## Per-monitor behavior

Layout behavior follows each display rather than one global setting: monitors using horizontal orientation show Niri columns that scroll left and right, while vertical orientation shows rows that scroll up and down. See [Layout Modes](/guides/layouts/).

Three settings shape how focus and windows travel between displays:

- **At the edge, focus moves to the next display** (`focus.crossesMonitorAtEdge`) lets directional focus continue to the next display when it reaches a layout edge. It is off by default.
- **At the edge, windows move to the next display** sends a window beyond a workspace edge to the next display and always follows it. The dedicated `Move Window to Left / Right / Up / Down Monitor` actions work independently of this setting: they send the focused window directly to the current workspace on the next display and do not wrap when no monitor exists in that direction.
- **Follow a window you send to another workspace** controls whether focus follows ordinary window or column transfers to another workspace, including the dedicated monitor-move actions. When it is off, those transfers leave you in the source workspace; edge-crossing moves always follow.

## Monitor roles

A workspace's home can be **Main**, **Secondary**, **Tertiary**, or a specific display. By default Main is the display with the macOS menu bar and Secondary and Tertiary are the next displays in arrangement order, which leaves you no say over which of two external displays plays which role.

**Which one is first** in **Settings > Displays** fixes that. Select **Choose the Order Yourself**, add displays with **Add a Display** and move them **Earlier** or **Later**: the highest-ranked connected display becomes Main, the next becomes Secondary, the third becomes Tertiary, and unranked displays follow after them. Disconnected entries stay in the list and are skipped, so ranking `DELL, LG, Built-in` gives the two externals the Main and Secondary roles at your desk and hands Main back to the built-in display when you unplug. The Quake terminal's **Main Monitor** option follows the same Main. Leave the list empty to keep the default behavior. See [`monitors` in the Settings Reference](/config/settings-reference/#monitors) for the configuration format.

:::note
A **specific display** home follows that display's UUID, not its name. macOS assigns that UUID when the display connects, and can give the same panel a different one when the connection path changes, such as a different port. The workspace then shows **(Disconnected)** in **Settings > Workspaces**, and switching to it picks the display nearest the workspace's last position until you pick the display again. If the display returns with the UUID it had before, the workspace finds it again with nothing to do.

**Main**, **Secondary** and **Tertiary** are more forgiving but not immune. A role stores no UUID, and a ranking entry whose display is not connected is skipped. If a ranked display returns under a new UUID, that entry is skipped and everything below it moves up a role, so remove the disconnected entry, add the display again, and put it back at the rank you want.

Tertiary needs three connected displays, counting the built-in one, and a workspace pinned past the last role has no home until another display is attached.
:::

## Leave a display alone

**Unreleased** (available when building from `main`). Some displays aren't meant for your windows, such as a virtual display an automation tool creates. Without a change, it can become Secondary and take those workspaces. In **Settings > Displays**, choose the display and turn off **Manage this display**. OmniWM moves its workspaces and windows to your other displays and leaves that display alone from then on. To cover every display with one name, even ones a tool creates later, add a name-only row to [`monitors.unmanaged`](/config/settings-reference/#unmanaged-displays).

## Workspaces and their home monitor

Every workspace has a home monitor, shown as **Home display** in Settings, and every connected display needs at least one workspace assigned to it for cross-display window moves to have a destination. The `Move Workspace to Monitor on Left / Right / Above / Below` actions target the active workspace and intentionally use the same temporary runtime override as `omniwmctl workspace move-to-monitor --force` — they do not rewrite the workspace's home monitor or swap workspaces, and unsafe fullscreen, hidden-app, scratchpad, or focus states still block the move. See the [CLI reference](/reference/cli/overview/) for the scripted equivalent.

:::note
The monitor-related shortcuts (`Focus Next Monitor in Order`, `Focus Last Active Monitor`, and the move actions above) are listed with their defaults in [Keyboard Shortcuts](/guides/keyboard-shortcuts/).
:::
