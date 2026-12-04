# Lefty

Workspaces on the left, your macOS menu bar on the right.

## Previews

![Lefty's bar over the left part of the menu bar](previews/left.png)

## What it changes

A bar over the left part of the menu bar, placed by **Fill Left of Notch**. It holds the Apple, app and OmniWM menus, then the workspaces: numbered circles, with the focused one a filled blue pill. The macOS menu bar items on the right stay as they are. The bar is opaque in the palette's surface colour, so the current app's menus don't show through it. Popouts have rounded panels with a faint glow along the bottom edge. The palette follows the system's light and dark appearance.

## Controls and commands

- The bar stops before the notch, or about halfway across a display without one. For a narrower bar, set **Fill Width** to **Custom** under **Settings > Styles & Widgets > Bar > Screen Placement**, for all displays or for one. App menus wider than the bar stay visible to its right.
- On a crowded bar, the OmniWM menu keeps its place longest, then the Apple and app menus, then the workspaces.

## Credits and licences

Style code is GPL-2.0-only, as declared in [style.luau](style.luau). The look module follows the structure of OmniWM's Sakura style, (C) 2026 OmniNull, GPL-2.0-only. No fonts are bundled; text uses the system font.
