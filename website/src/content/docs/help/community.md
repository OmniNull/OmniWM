---
title: Community & Support
description: Try styles and widgets, add recipes, find updates, and get help with OmniWM.
sidebar:
  order: 2
---

## Styles, Widgets and Recipes

Click OmniWM’s menu bar icon and choose **Community**. Use **Everything** to look around, or choose **Styles**, **Widgets** or **Recipes**. Press **⌘F** to search all of it. The **…** menu has **Sort By** and **Check Again**.

1. Click **+** on a style or widget to preview it on a draft bar. For a style from another maker, add it to your Mac first. Pick a different style to swap it in. Click a checkmark to take one thing out, or **Clear** to start over.
2. Click a block to see who shared it. **More Info** shows what it can do and any programs it runs. Only add work from people you trust. OmniWM hasn’t reviewed the work in the public catalog.
3. Choose **Use It** for one pick or **Use These 3…** for three. If Community asks about several things, choose **Yes, Add It** for each one you want, then **Use This Bar**. A widget and its [recipe](/config/init-luau/#recipes-from-community) are separate choices. Recipes start turned off.
4. **Undo** restores the previous bar. The files you added stay on your Mac.

### Manage what you installed

**Installed** groups styles, widgets and recipes under **In use** and **Not in use**. The number beside it counts updates. You can update an item, switch a recipe on or off, or click **Remove** right in the list.

- To keep a widget installed, right-click it and choose **Take Off the Bar**. This also takes it out of drawers and the island. If that would empty a drawer that came with your style, add another widget there first.
- **Remove** takes a widget off your bar too. Removing your current style switches to Default. Removing a running recipe turns it off first. Programs that already started may still be running.
- Click **Undo** to put it back. If you can undo another change, the button names it, for example **Undo Use Lake**.

For style and widget backups, open **…** and choose **Show Backups in Finder**. Recipe backups are in `flex/.backups/` in your config folder.

Right-click a block or an installed item for shortcuts such as **More Info** and **View on GitHub**.

### Sponsor a maker

Open a block to see who you can support. On Mullion, **Sponsor olujicz on GitHub** opens the maker’s GitHub Sponsors page. In **Installed**, the same button says **Sponsor**. **Sponsor OmniWM on GitHub** opens the project’s [BarutSRB page](https://github.com/sponsors/BarutSRB). If there’s no public page to show, the button stays hidden.

For styles from other repositories, see [Adding a style from GitHub](/omnishell/configuration/profiles-palettes/#installing-styles). To share your own work, see [Publish to Community](/omnishell/guides/publish/).

## Community chat

Join the [OmniWM Fluxer](https://fluxer.gg/EzdHp3aE) or [OmniWM Discord](https://discord.gg/NFrJKNmmrT) for setup help, configuration questions, and sharing your setup. Confirmed bugs still belong on GitHub — see [Reporting bugs](#reporting-bugs).

## Community integrations

- **[omacosy](https://github.com/paulsp94/omacosy)** is an Omarchy-inspired macOS desktop setup that supports OmniWM as a tiling window manager, with a custom status bar and coordinated desktop themes.
- **[OmniWM Computer Use](https://github.com/nick-s5/omniwm-computer-use)** is a community-maintained Codex skill for focus-safe Computer Use, browser automation, and app testing through `omniwmctl` across OmniWM workspaces and displays.
- **[OmniCast](https://github.com/imprisonedmind/omni-cast)** is a community-maintained Raycast extension for controlling OmniWM with plain-English search and commands through `omniwmctl`.

For OmniWM's automation interfaces, see the [CLI & IPC overview](/reference/cli/overview/).

## Related forks

- **[Nehir](https://github.com/apphane-dev/nehir)** is an endorsed OmniWM fork focused on a narrower, more opinionated Niri-style scrolling-column workflow. It may be friendlier for beginners who want guided defaults and a smaller feature surface, while OmniWM remains the broader upstream project with multiple layout modes and the full feature set.
- **[choru-k/OmniWM](https://github.com/choru-k/OmniWM)** is an interesting personal OmniWM fork experimenting with opt-in workflow layers on top of upstream OmniWM, including zone anchors for the Niri strip, a configurable F13-F20 leader-key chord menu, tabbed-column keyboard cycling, and trackpad-friendly modifier resizing. It is best read as a power-user workflow branch rather than a replacement for the main OmniWM release.

## Support development

If you find OmniWM useful, consider supporting development through [GitHub Sponsors](https://github.com/sponsors/BarutSRB).

## Reporting bugs

Report bugs with the [GitHub issue form](https://github.com/OmniNull/OmniWM/issues/new/choose) and include your OmniWM and macOS versions. A trace helps most: open **Settings → Troubleshooting**, click **Start Recording**, reproduce the bug, then click **Stop and Save** and attach the saved `.log`.

:::caution[Review before you attach]
Review the `.log` before attaching it to a public issue. It holds your settings and the names of your apps, widgets and displays. Versions after 0.9.8 leave out window titles and the labels, paths, commands and title matchers in your settings, and replace mail addresses and the path of your home folder. For each title condition that applies to a window’s app, the file says whether it matched, was invalid, or had no title to check. Other conditions can still keep the rule from applying. Version 0.9.8 and older include everything.
:::

## Contributing

Issues and pull requests are welcome on [GitHub](https://github.com/OmniNull/OmniWM). Start with [the contributor guide](/developers/contributing/) for the project guidelines, expectations, and preferred direction.
