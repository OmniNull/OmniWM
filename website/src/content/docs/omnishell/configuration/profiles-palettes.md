---
title: Profiles and palettes
description: Choose an OmniShell style, understand profile overrides, and customize palette and wallpaper colors.
sidebar:
  order: 1
---

A **profile** supplies the widgets, libraries, layout and appearance for a desktop style. A **palette** changes its colors. Select a style in **Settings > Styles & Widgets**, then choose **Use Style**. Browsing previews leaves the desktop unchanged until you apply one. The bar and island enable switches remain independent. Saved choices stay with their profile when you switch away and return.

## The shell folder

```
~/.config/omniwm/shell/
├── shell.luau          # chooses the profile, holds your settings for each one
├── omniwm.d.luau       # type definitions for your editor
├── widgets/            # your widgets, used before any profile's
├── fonts/              # fonts for every profile
├── default/            # managed by OmniWM
└── <profile>/          # styles you install and your own profiles
```

`default/` holds the bundled widgets and themes, and OmniWM updates it with each release. If you edit a managed file, the next update keeps your copy beside it as `<file>.edited-<date>`. **Settings > Advanced > Shell Development > Edit Widget Source…** or `omniwmctl shell eject <widget>` creates an editable copy before you customize an inherited widget. For an OmniWM-managed profile, the copy goes into top-level `widgets/`; for your own profile, it goes into `<profile>/widgets/`. Top-level user overrides take precedence over the selected profile; widgets in your own profiles are left alone.

`omniwmctl shell init <widget>` creates `widgets/<widget>/init.luau` at the top level, where every profile can use it and no style update replaces it. With a profile of your own selected, it creates `<profile>/widgets/<widget>/init.luau` instead. It refuses a name that a widget in any profile already has.

Fonts in top-level `fonts/` and in `<profile>/fonts/` are available to that profile's widgets by family name. Put shared fonts in `fonts/` and style-specific fonts in that profile’s `fonts/` folder.

A profile is any other folder in the shell folder. Choose it in **Settings > Styles & Widgets** with **Use Style**, with `profile = "<name>"` in `shell.luau`, or with `omniwmctl shell profile <name>`. The **Palette** picker recolors the selected style and `omniwmctl shell theme <name>` the active profile, and that profile keeps the choice. Anything a profile does not contain comes from `default/`.

Each optional style describes its appearance, controls and credits in its [README](https://github.com/OmniNull/OmniWM/tree/main/styles). Each style brings its own palette when it needs one.

## Installing styles

Open **Community** from the OmniWM status menu, or with the **Community** button in **Settings > Styles & Widgets**, to install, update or remove a style, then choose **Use Style**. Installing leaves your current style selected. Installed styles need the Luau profile and manifest described below.

For another public repository, choose **Add from GitHub…**, paste its main-page URL (`https://github.com/owner/repository`), and choose **Load**. Only install styles from authors you trust: a style runs code in OmniWM. Each browse uses one snapshot of the repository's default branch. Official styles use your app's release tag; development builds can use the checkout.

A package that carries a program shows **Contains a program** in its row and details, and the Install, Update and Replace sheets name each program. A program runs with your full user rights, outside OmniShell's sandbox; processes it starts, and their effects, can outlast an update or removal; network and link permissions don't limit it. If GitHub couldn't list a whole repository, or is limiting requests, its styles show **Programs not checked**, and the sheet checks the downloaded files instead. Official styles never carry programs.

The official styles include [Lefty](https://github.com/OmniNull/OmniWM/tree/main/styles/lefty). It places the workspace bar over the app menus using [Fill Left of Notch](/features/workspace-bar/#keep-your-macos-menu-bar-icons).

Other GitHub repositories with installed styles appear under **Added from GitHub**. Browsing alone does not save one; removing its last installed style removes its link.

**Update** appears when the same source offers a newer style version. If you edited its files, **Back Up and Update** asks first. A same-named style from another source offers **Replace…**, showing both sources. Replacements and removals keep the previous copy in your shell folder's `.backups/`.

## Writing a style

Put `style.luau` at the root of a single-style repository, or use `styles/<name>/style.luau` for each style in a collection. Community reads the manifest without running style code. It uses the same literal-table reader as `widgets/<name>/settings.luau` and `component.manifest.luau`. These files return data directly: strings, numbers, booleans and tables. Keep calculations and `require` calls in executable files such as `component.luau`. Profile and theme files may also use calculations and local helpers.

A style's `style.luau` gives, in English, its title, summary, version (such as `1.0.0`) and the style API it was written for. OmniWM keeps Default when a style was written for another API or a newer OmniWM.

## Profile settings

```lua
return {
    profile = "default",
    profiles = {
        default = {
            theme = "nord", -- a generic palette or themes/<name>.luau
            leading = { "omniwm", "workspaces", "scratchpads" },
            center = { "clock" },
            trailing = { "volume", "system-stats" },
            widgets = {
                volume = {
                    step = 5, -- any keys: the widget reads them as ctx.data.settings
                    interval = 2, -- seconds between timed updates for this widget
                },
            },
            drawer = {
                controls = {
                    edge = "right", -- left, right, top or bottom
                    widgets = { "volume", "media", "calendar" },
                    hover = true, -- open when the pointer reaches the edge
                },
            },
            workspaceBar = {
                height = 40, -- also editable in Styles & Widgets
            },
            hiddenBar = {
                enabled = true, -- also rehideIntervalSeconds
            },
        },
    },
    weather = {
        city = "Toronto", -- or latitude = 43.65, longitude = -79.38
        units = "celsius", -- or "fahrenheit"
        refresh = 15, -- minutes, at least 5
    },
}
```

In **Settings > Styles & Widgets**, open **Bar** or **Island**, then expand **Calendars** under **All styles**. All calendars start visible. Uncheck a calendar to hide its events from the agenda, selected days and month dots. Hidden events do not count toward the seven-day agenda’s 100-event limit. Reminders are unchanged.

OmniShell saves hidden calendar IDs in the top-level `hiddenCalendars` list in your personal `shell.luau`. Calendars with the same name can be selected separately. If a full account sync changes a calendar’s ID, it appears as a new calendar and you may need to hide it again.

Everything except `profile`, `weather` and `hiddenCalendars` belongs to one profile, under `profiles.<name>`, so changing one profile never changes another. A profile folder's own `shell.luau` takes the same keys without the prefix, and your `profiles.<name>` settings win over it. Style options in **Settings > Styles & Widgets** save to the selected style. Use nested tables for groups. Groups merge across layers and a list such as `leading` replaces the entire inherited list. Display-specific choices are saved in `profiles.<name>.monitorBarOverrides`; they override that profile’s general bar settings. Resetting a control restores the profile default without changing another profile.

The bar lane, widget and drawer keys are described in [Bars, popouts, and drawers](/omnishell/configuration/bars-drawers/). Island roots and component instances are described in [Islands and components](/omnishell/configuration/islands-components/).

## Palettes and wallpaper colors

Default includes AMOLED, Catppuccin, Cozy, Dracula, Everforest, Flexoki, Gavino, Gruvbox, Kanagawa, Monolith, Nord, Ristretto, Rosé Pine, Solarized, Tokyo Night, and Winter. A style’s own palettes are offered while that style is selected or previewed.

A theme in `themes/<name>.luau` sets palette roles under `light` and `dark` (for example `accent = "#FF9500"`) and may set the bar's look under its own `workspaceBar`.

### Adaptive desktop themes

Press **Control–Option–T** to open **Switch Desktop Theme**. Type a name to filter the list, use the arrow keys to browse, and press Return to apply. Change the shortcut in **Settings → Keyboard Shortcuts**, or open the same picker with `omniwmctl command open-command-palette themes`.

OmniWM applies the palette to the active style, command palette, window switcher, and embedded Quake terminal. With focused-window borders enabled, it uses the theme’s border gradient. The palette and any wallpaper pair follow **System Settings → Appearance → Light, Dark, or Auto** on connected displays. **Follow macOS** releases wallpaper control. **Wallpaper Colors** also releases it and starts sampling the current desktop again.

Open **Settings → Styles & Widgets → Palette → Wallpapers…** to choose a Light or Dark image, or use one image for both. Reset restores the bundled image for that appearance when the preset has one. Palettes without bundled images still work with your own wallpaper. Selecting a palette through the regular **Palette** control or `omniwmctl shell theme` changes the colors and releases desktop theme control.

A custom palette can supply wallpapers and focused-window border colors in `themes/<name>.luau`.

```luau
return {
    wallpaperLight = "wallpapers/fjord-day.jpg",
    wallpaperDark = "wallpapers/fjord-night.jpg",
    wallpaperArtist = "Artist name",
    borderGradient = {
        light = { "accent", "teal" },
        dark = { "#81A1C1", "#8FBCBB" },
    },
    light = { accent = "#4C6E98", teal = "#588483" },
    dark = { accent = "#88C0D0" },
}
```

Wallpaper paths are relative to the theme file and must stay within its themes folder. Leave a path out to keep your existing wallpaper for that appearance. Use `wallpaperArtistLight` and `wallpaperArtistDark` when the images have different credits. Choosing a custom image hides the bundled credit until you reset it.

To animate part of an image, add a `wallpaperMotion.light` or `wallpaperMotion.dark` table with a local `video` path and a `region = { x, y, width, height }`. The region uses values from zero to one, measured from the top left of the image. Motion pauses when the display sleeps, the screen locks, Reduce Motion is on, or window management stops.

Border gradient stops accept palette roles or hex colors. An omitted or invalid pair uses the appearance’s accent and tertiary accent. Border width, direction, and glow still come from **Window Borders**. Keyboard mode indicator colors take priority while a mode is active.

### Wallpaper palette

`theme = "wallpaper"` makes the palette from the main display's wallpaper, Material 3 style, and `scheme` picks how: `tonalSpot` (the default), `content`, `vibrant`, `expressive`, `fidelity`, `fruitSalad`, `rainbow`, `neutral` or `monochrome`; **Settings > Styles & Widgets > Palette** and `omniwmctl shell theme wallpaper <scheme>` set both. OmniWM writes it to `themes/wallpaper.luau` and makes it again when the wallpaper, the Space or the displays change. A still image wallpaper is read from its file, so the palette matches it as soon as it is set. An Aerial is read from the thumbnail macOS keeps for it, and if there is none, from what it shows on screen; when neither can be read the palette keeps its colors. Dynamic wallpapers and live wallpaper apps that draw at the desktop level like [Pixeldish](https://github.com/dappermint/pixeldish), are read from what they show on screen. OmniWM also looks at the main display's wallpaper once a minute, so a wallpaper that changes on its own, like a shuffled folder or a live wallpaper app, gets its palette within a minute.

### Palette roles and bar fill

Besides the base roles, the palette has Material 3 style `highestSurface`, `accentContainer`, `secondaryAccent`, `secondaryContainer`, `tertiaryAccent` and `tertiaryContainer`, each container with a `…Foreground` for text on it; a theme that leaves them out gets readable ones made from its own accent and surfaces.

`shell.luau`'s `workspaceBar` wins over the theme's. There, `barFill = "surface"` paints the bar with a palette role instead of its Settings background, and `barBorder = "border"` adds a 1 pt edge to that fill; add `/0.8` to a role for 80% opacity.

**Custom Accent Color** and **Custom Text Color** work with every palette. The accent color also reaches popouts, the command palette and the themes OmniWM writes for [other apps](/features/app-theming/). The text color stays on the bar, so white text for a dark wallpaper doesn't end up on a light panel. Resetting a color restores the palette value. The native material and motion appear on the live desktop; Settings previews use the actual widget sources with sample data.

Styles that declare an effect expose its controls under **Styles & Widgets > Bar**. To make your own effects, see [Effects and shaders](/omnishell/reference/effects-shaders/).

Use [development diagnostics](/omnishell/configuration/development/#diagnostics) to find unknown keys, invalid values and theme errors.

[App Theming](/features/app-theming/) writes these roles into Ghostty, kitty and your own templates.
