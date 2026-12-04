# Lefty

Workspaces on the left, your macOS menu bar on the right.

## Previews

![Workspaces on the left, with the cover matched to the wallpaper](previews/left.png)

Shown with the cover matched to the wallpaper and the native palette. By default the cover is the palette's surface colour.

## What it changes

A half-width bar in the menu bar's left corner. Workspaces are numbered circles, and the focused one becomes a filled blue pill. The macOS menu bar items on the right stay as they are. The bar hides the current app's menus and adds an Apple button and an app button that open them. Popouts have rounded panels with a faint glow along the bottom edge. The palette follows the system's light and dark appearance.

## Controls and commands

Change these under **Settings > Styles & Widgets > Bar** by selecting the workspaces widget, or in `shell.luau` under your profile:

```lua
return {
    profile = "lefty",
    profiles = {
        lefty = {
            widgets = {
                workspaces = {
                    cover = "#0C1733", -- surface, background, elevatedSurface or a #RRGGBB colour
                    coverWidth = 616, -- the bar's width in points, minus 8
                    displays = { "SAMSUNG=#364996 700" }, -- per display: name=colour, width or both
                },
            },
        },
    },
}
```

- A transparent bar would show the app menus through the workspaces, so the cover is opaque. Set it to the colour beside it: with **Show menu bar background** on in **System Settings > Menu Bar**, that is the menu bar's tinted background; otherwise, your wallpaper's top edge. macOS derives that tint from the wallpaper, and on some versions it is translucent, so a fixed cover is a close match rather than an exact one. It works best with a still wallpaper.
- `coverWidth` hides app menus up to that width, and the bar grows past it when the workspaces need more room. The default clears the notch at a MacBook's default resolution. At a larger text size, set it to about 0.44 of the display's width minus 60. macOS may move menu bar icons to the left of the notch, and they need that gap to stay visible and clickable.
- The bar is 30 pt tall and stays in the top left corner. With a shorter menu bar, windows move down to make room.
- Keep workspaces as the bar's only widget. Others would not be covered.

## Credits and licences

Style code is GPL-2.0-only, as declared in [style.luau](style.luau). The look module follows the structure of OmniWM's Sakura style, (C) 2026 OmniNull, GPL-2.0-only. No fonts are bundled; text uses the system font.
