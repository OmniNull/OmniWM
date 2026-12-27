---
title: App Theming
description: Color Ghostty, kitty, Neovim and your own templates from OmniWM's palette, in light and dark, the moment the palette changes.
sidebar:
  order: 9
---

App theming writes OmniWM's palette into other apps' theme files and asks those apps to reload. It works with every OmniWM palette: the native colors, a bundled or custom [theme](/omnishell/configuration/profiles-palettes/#palettes-and-wallpaper-colors), and the wallpaper palette. With the bar and island turned off, it uses the theme your shell configuration selects. Open **Settings → App Theming**. Nothing is on until you turn it on, and while every app is off, app theming runs nothing: it starts when you turn the first app on and stops when you turn the last one off.

When the palette changes, or macOS switches between light and dark, OmniWM renders every app you turned on straight away. A file is only written when its contents change, each write replaces the file in one step, and one app failing never stops the others. Each app's row shows the files it writes, how it reloads, and the result of the last update.

After writing the theme files, OmniWM signals each configured app to reload its colors.

## Desktop theme integrations

Select a desktop theme with **Control–Option–T**. Its day and night variants follow macOS Appearance. OmniWM applies both palettes directly to its built-in Quake terminal. The existing Ghostty, kitty, Neovim, and custom-template settings also follow the selected palette.

In **App Theming**, turn on the desktop integrations you want:

- **ChatGPT** saves both palettes together and selects **System**, so macOS can switch between the saved light and dark variants. For example, Nord uses ChatGPT’s native Nord preset at night and OmniWM’s Nord palette during the day. If you edit managed colors or appearance mode in ChatGPT, **Use OmniWM Colors** lets OmniWM replace them.
- **iTerm2** supplies an **OmniWM Desktop** dynamic profile. Select it in iTerm2 to follow palette changes.
- **VS Code**, **Cursor**, and **Antigravity IDE** each apply the active palette to the workbench, editor, syntax highlighting, and integrated terminal. They update their own default macOS user settings under `~/Library/Application Support/` in `Code/User/settings.json`, `Cursor/User/settings.json`, or `Antigravity IDE/User/settings.json`, respectively. OmniWM keeps each editor’s selected base theme and unrelated settings. Profile, workspace, and theme-specific overrides can take precedence. If OmniWM encounters conflicting color entries, **Review and Replace…** shows the changes and backs up your settings before applying them. Turning the integration off leaves the last applied colors in place.
- **Apple Terminal** updates a profile named **OmniWM Desktop** and tabs using it. Duplicate the profile you want to use in Terminal Settings, give it that name, then apply the theme. macOS may request Automation access.
- **Obsidian** writes a single CSS snippet with both palettes into the vault you choose. Use **Choose Vault…** to select an existing vault with a `.obsidian` configuration folder. In Obsidian, go to **Settings → Appearance → CSS snippets**, refresh the list if needed, and enable **OmniWM Desktop**. Obsidian reloads the snippet when OmniWM updates it.
- **Zed** writes **OmniWM Desktop Light** and **OmniWM Desktop Dark** to `~/.config/zed/themes/omniwm.json`. Select a variant in Zed’s Theme Selector. Zed watches the theme file for updates. To follow macOS appearance, [set both variants](https://zed.dev/docs/themes#configuring-a-theme) in Zed’s settings with `"mode": "system"`, `"light": "OmniWM Desktop Light"`, and `"dark": "OmniWM Desktop Dark"` under `"theme"`.
- **Lattice** (native 0.33.0 or later) follows desktop theme changes in open windows, without a restart or re-import. Turn it on, then use **Review and Replace…** to approve changing an existing palette selection. OmniWM writes both variants under `~/Library/Application Support/app.leo1oel.lattice/themes/` and changes only `appearance.theme` in Lattice’s `settings.json`. Lattice checks for the new selection about once a second and keeps its own light/dark and accent preferences. Switching to another palette in Lattice pauses OmniWM updates until you approve replacing that selection again. Turning the integration off leaves the last palette in place.
- **Xcode** writes an **OmniWM Desktop** color theme with the active palette. Reopen Xcode and select it in **Settings → Appearance** (or **Themes** in older versions). Reopen Xcode after later palette changes to read the updated file.
- **Google Chrome** generates a custom theme with the active palette. Use **Show Chrome Theme Folder** to locate it, then open `chrome://extensions`, turn on **Developer mode**, and use **Load unpacked** to select that folder. Load the folder again to pick up palette changes. The theme applies to the Chrome profile where you load it.
- **macOS Colors** offers separate controls for the system accent, text selection highlight, and icon style. In **Appearance → App & Motion → Icon style**, choose **Tinted** to use your desktop theme’s accent, **Untinted** for light icons in Light mode and dark icons in Dark mode, or **Managed by macOS** to choose the style in System Settings. The icon style also applies to widgets and folders on supported macOS versions.

For Xcode and Chrome, **Apply theme changes to open app** enables experimental live sync. It uses macOS Accessibility and briefly opens the app’s theme controls. Xcode 27 imports a managed theme for the active palette. Chrome requires **Developer mode** to be enabled once for the active profile. OmniWM reports when it submits the Chrome theme. Check the active profile for the new colors. The **Apply** button retries the current theme.

### ChatGPT theme changes

With **ChatGPT** enabled in **App Theming**, picking a theme with **Control–Option–T** saves its light and dark palettes in the background. You can keep typing in the same chat. ChatGPT loads the saved pair on its next launch and follows macOS Appearance.

For an immediate change in an already open window, choose **App Theming → ChatGPT → Apply to Open ChatGPT**. This button briefly opens ChatGPT’s Appearance settings, imports the current variant, and returns to your chat. ChatGPT may sync the imported accent to your account.


## Ghostty

Turning on **Ghostty** writes two themes, `omniwm-light` and `omniwm-dark`, to `~/.config/ghostty/themes/`. Select them in your Ghostty config:

```ini
theme = light:omniwm-light,dark:omniwm-dark
```

Ghostty then switches between them by itself when macOS changes appearance. On macOS, Ghostty reads `~/.config/ghostty/config.ghostty` and `config` (or the same names under `$XDG_CONFIG_HOME/ghostty`), then `~/Library/Application Support/com.mitchellh.ghostty/config.ghostty` and `config`, each followed by the files it includes with `config-file`, and the last `theme` line wins. OmniWM checks all of them. If none selects the OmniWM themes, the Ghostty row offers **Add to Ghostty Config…**; if a later file sets a different theme, it says **Another Ghostty config sets a different theme** and offers **Fix Ghostty Config…**. Either shows the exact change to every file that needs one (the new line, and each other `theme =` line commented out), backs each file up, refuses if any of them changed since you reviewed it, and then reloads Ghostty.

When the palette changes, OmniWM sends `SIGUSR2` to each running Ghostty, which makes Ghostty 1.2 or newer reload its config. Ghostty 1.1 and older would quit on that signal, so OmniWM only signals a Ghostty whose version it can read as 1.2 or newer, and leaves one alone when Ghostty was updated on disk after it opened. Otherwise the row asks you to reload Ghostty's config yourself with ⌘⇧,. No permission prompt is involved. The Ghostty Quake terminal reloads with it.

## kitty

Turning an app on reloads it once, even when its files already match. Turning on **kitty** writes `light-theme.auto.conf` and `dark-theme.auto.conf` to `~/.config/kitty/`. kitty 0.38 or newer reads these files automatically and switches between them with macOS appearance, so `kitty.conf` doesn't change. OmniWM sends `SIGUSR1` to every process of yours named exactly `kitty` when the palette changes, which makes kitty reload its config. kitty 0.50 or newer also picks up these files on that reload the first time they appear; an older kitty that was already open when you turned kitty on uses them after a restart or at the next light and dark switch ([kitty's changelog](https://sw.kovidgoyal.net/kitty/changelog/)), and the row says so. If you already have these files, from `kitten themes` for example, OmniWM shows the change and keeps a backup before it replaces them.

## Neovim

Turning on **Neovim** writes `~/.config/nvim/lua/omniwm.lua` (under `$XDG_CONFIG_HOME` when it is set), a Lua module holding both the light and the dark palette, rewritten when the palette changes, plus a one-line `colors/omniwm.lua` so `:colorscheme omniwm` works. The module picks the palette from Neovim's `'background'` option, which Neovim sets from your terminal's real background color at startup ([`:h 'background'`](https://neovim.io/doc/user/options.html#'background'); it asks the terminal with an OSC 11 query). So Neovim matches the terminal it runs in, even over SSH, and can't disagree with Ghostty. When `'background'` changes, Neovim reloads the `omniwm` colorscheme, and the module also reapplies itself on `OptionSet background`. `setup()` hands sixteen base16 colors to [base16-nvim](https://github.com/RRethy/base16-nvim), which you need installed, then colors Telescope and mini.pick. This follows the approach of [Noctalia's community Neovim template](https://github.com/noctalia-dev/community-templates/tree/94e9c105622b3d8f18955f51e57a3ae72748c43e/neovim), base16-nvim plus a `SIGUSR1` reload; the module itself is written independently of that template's code.

The module listens for `SIGUSR1` through Neovim's own `Signal` event, in an autocommand group it clears on every load, so reloads never stack up. After each write, OmniWM sends `SIGUSR1` to every process of yours named exactly `nvim`, so every Neovim you are running reloads the module; Neovim [handles that signal itself](https://neovim.io/doc/user/autocmd.html#Signal) and runs every `Signal` autocommand for `SIGUSR1`, so if your own config already uses `SIGUSR1` for something else, that runs on each palette change too. If you switch to another colorscheme, reloads and `'background'` changes leave it alone until you run `:colorscheme omniwm` again. Neovim reloads after the terminals. OmniWM never edits your Neovim config or creates plugin files; it only writes those two files of its own. Add these two lines yourself; the App Theming page has them with a Copy button:

```lua
{ "RRethy/base16-nvim" }, -- in your lazy.nvim plugin list
local ok, omniwm = pcall(require, "omniwm") if ok then omniwm.setup() end -- in init.lua, after your plugins
```

`setup({ transparent = true })` clears the background of `Normal`, `NormalNC`, `SignColumn`, `EndOfBuffer`, `LineNr`, `FoldColumn`, `CursorLineNr`, `CursorLineSign` and `CursorLineFold`, so a translucent terminal shows through, like catppuccin.nvim's `transparent_background`. The module remembers the options from your first `setup` call, so every reload keeps them.

Each time the colors are applied, including after a reload or a change of `'background'`, the module sets `vim.g.colors_name = "omniwm"`, fires `ColorScheme` when base16-nvim didn't, and fires a `User` event named `OmniWMColors`. Its `data` holds `base00` to `base0F` and the named colors `bg`, `surface`, `text`, `accent`, `secondary`, `tertiary`, `error`, `red`, `green`, `yellow`, `blue`, `magenta` and `cyan`, all as `#rrggbb`, so you can reapply your own overrides on every recolor:

```lua
vim.api.nvim_create_autocmd("User", {
  pattern = "OmniWMColors",
  callback = function(event)
    vim.api.nvim_set_hl(0, "WinSeparator", { fg = event.data.accent })
  end,
})
```

For each palette, `base00` is `background`, `base01` `surface`, `base02` `elevatedSurface`, `base03` and `base04` the muted and secondary text (terminal colors 8 and 7), and `base05` to `base07` the foreground. `base08` to `base0F` take base16's usual roles from the terminal colors in the same positions: red (`ansi1`), orange (between `ansi1` and `ansi3`), yellow (`ansi3`), green (`ansi2`), cyan (`ansi6`), blue (`ansi4`), magenta (`ansi5`) and bright red (`ansi9`). They follow **Terminal Colors** with the terminal, so with **Follow Palette** and a wallpaper palette they carry the wallpaper's accents, and Neovim always matches the terminal. All eight keep at least 4.5:1 contrast with the background.

## Custom templates

**Add Custom Template…** themes any app with a text config. A custom template has:

- a template file, and optionally a separate one for dark mode;
- an output file inside `~/.config` (or `$XDG_CONFIG_HOME`) or `~/Library/Application Support`;
- what to do after writing: nothing, or reload Ghostty or kitty.

A custom template is rendered for the current macOS appearance and rendered again when it changes. With **Do Nothing**, the app has to watch its own file, or you reload it by hand; OmniWM never runs a command of your own after writing. A reload hook for other apps may come later as a separate change.

OmniWM never writes inside its own configuration or state folders, `~/Library/LaunchAgents` or `~/.ssh`, follows a symbolic link only when it stays inside your home folder and out of those folders, and never overwrites a file it didn't write without showing you the change and keeping a backup first.

## Template placeholders

Placeholders follow [matugen](https://github.com/InioX/matugen/wiki/Configuration)'s `colors.<name>.<variant>.<format>` form, the same shape [Noctalia's templates](https://docs.noctalia.dev/noctalia/v5.4.0/theming/templates/) use:

```text
{{colors.<name>.<variant>.<format>}}
```

| Part | Values |
| --- | --- |
| `name` | Any palette role: `background`, `surface`, `elevatedSurface`, `highestSurface`, `foreground`, `secondaryForeground`, `mutedForeground`, `border`, `accent`, `accentForeground`, `accentContainer`, `accentContainerForeground`, `secondaryAccent`, `secondaryContainer`, `secondaryContainerForeground`, `tertiaryAccent`, `tertiaryContainer`, `tertiaryContainerForeground`, `success`, `warning`, `error`, `focus`, `shadow`, `scrim`, `badge`, `red`, `orange`, `yellow`, `green`, `mint`, `teal`, `cyan`, `blue`, `indigo`, `purple`, `pink`, `brown`, `gray`; a terminal color `ansi0` to `ansi15`; or a base16 color `base00` to `base0F`, as the Neovim module uses them. |
| `variant` | `default` (the appearance being rendered), `light` or `dark`. |
| `format` | `hex` (`#rrggbb`), `hex_stripped` (`rrggbb`), `rgb` (`rgb(r, g, b)`), `rgba` (`rgba(r, g, b, a)`), `red`, `green`, `blue` (0 to 255) and `alpha` (0 to 1). |

`{{mode}}` is `light` or `dark`. Write `\{{` for a literal `{{`. Spaces inside the braces are allowed. An unknown placeholder or a `{{` without `}}` on the same line stops that template, and the row shows the line. Templates are only filled in: nothing in a template is ever run.

### Terminal colors

`ansi0` to `ansi15`, which the Ghostty and kitty themes and your templates use, are made from the palette for each appearance. **Settings → App Theming → Terminal Colors** (`terminalColors` in the settings file) chooses how:

- **Follow Palette** (`"palette"`, the default). A palette that only carries accent roles, such as the wallpaper palette, fills the six colors from its accents, the way [Noctalia](https://docs.noctalia.dev/) does for wallpaper themes ([its mapping](https://github.com/noctalia-dev/noctalia/blob/b096daa50f842c22332a04dbafd7d561d15825be/src/theme/fixed_palette.cpp), and its `terminal_colors = "palette"` setting): red is `error`, green `accent`, yellow `secondaryAccent`, blue `tertiaryAccent`, magenta a lighter `accent` and cyan a lighter `secondaryAccent`. The terminal then matches the wallpaper, though red and green may not look red and green in diffs. A theme that sets its own `red`, `green`, `yellow`, `blue`, `purple` and `cyan`, as the bundled themes do, keeps them exactly.
- **Standard Hues** (`"standard"`). The six colors keep the palette's `red`, `green`, `yellow`, `blue`, `purple` and `cyan` (Apple's system colors when the palette doesn't set them), tinted toward `accent`: each hue turns toward the accent's hue by half the difference, at most 15 degrees, so red stays red and the order of hues never changes, and its saturation moves partway toward the accent's. Familiar `ls` and `git` colors, with a hint of the wallpaper.

| Colors | From |
| --- | --- |
| `ansi0` | `surface` (`highestSurface` when following an accent-only palette), for backgrounds |
| `ansi1` to `ansi6` | as chosen above |
| `ansi7`, `ansi8`, `ansi15` | `secondaryForeground`, `mutedForeground`, `foreground` |
| `ansi9` to `ansi14` | the colors above, moved further from the background |

Either way, colors 1 to 15 always keep at least 4.5:1 contrast with `background`: a color that is too faint keeps its hue and gets lighter or darker until it reads. Colors 1 to 6 and 9 to 14 are kept distinct when the palette allows; when it doesn't, as with a gray background and gray roles, a color may repeat but still reads.

### Example

A template for [Alacritty](https://alacritty.org):

```toml
[colors.primary]
background = "{{colors.background.default.hex}}"
foreground = "{{colors.foreground.default.hex}}"

[colors.normal]
black = "{{colors.ansi0.default.hex}}"
red = "{{colors.ansi1.default.hex}}"
green = "{{colors.ansi2.default.hex}}"
yellow = "{{colors.ansi3.default.hex}}"
blue = "{{colors.ansi4.default.hex}}"
magenta = "{{colors.ansi5.default.hex}}"
cyan = "{{colors.ansi6.default.hex}}"
white = "{{colors.ansi7.default.hex}}"
```

Save it as, for example, `~/.config/omniwm/app-themes/alacritty.toml`, set the output to `~/.config/alacritty/omniwm.toml`, and add `"~/.config/alacritty/omniwm.toml"` to `general.import` in `alacritty.toml`.

## Credits

The **Follow Palette** terminal colors adapt [Noctalia](https://github.com/noctalia-dev/noctalia) (MIT); retain [its notice](https://github.com/OmniNull/OmniWM/blob/main/Resources/Licenses/Noctalia-LICENSE.txt). The Neovim module follows the approach of Noctalia's community Neovim template, base16-nvim with a `SIGUSR1` reload, without its code.

## Backups and state

Backups go to `~/.local/state/omniwm/app-theming/backups/` (`omniwm-dev` for the Dev app), in a folder only you can open and as files only you can read; OmniWM keeps the newest 20. Each backup is made at the moment of the write, from the exact bytes of the file it replaces. OmniWM reads every file once more right before it replaces it: if the file changed after you reviewed it, or since OmniWM last wrote it, OmniWM leaves it alone and shows you the review again. Only a missing file counts as new; a file OmniWM can't read, or a path that isn't a regular file, stops that app with a message naming it. `state.json`, in `~/.local/state/omniwm/app-theming/` itself, records what OmniWM last wrote to each file, so it can tell your edits from its own, and any reload still owed after a failure, which it retries on the next update. See [`appTheming`](/config/settings-reference/#apptheming) for the settings keys.
