// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let mouse: [Self: Info] = [
        .mouseFocus: Info(
            title: "Focus follows the mouse", icon: "cursorarrow.motionlines", undo: "Mouse Focus",
            anchors: ["Focus Follows Mouse", "Enable Focus Follows Mouse"], words: ["pointer", "hover"],
            section: .mouseTrackpad, tab: "mouse", tint: .purple
        ),
        .mouseRaise: Info(
            title: "Bring that window to the front", short: "Mouse raises windows",
            icon: "square.2.layers.3d.top.filled",
            undo: "Mouse Focus", anchors: ["Raise Window When Focus Follows Mouse"], section: .mouseTrackpad,
            tab: "mouse", tint: .purple
        ),
        .mouseOnlyVisible: Info(
            title: "Only windows you see completely", short: "Only fully visible windows", icon: "eye",
            undo: "Mouse Focus", anchors: ["Only Focus Fully Visible Niri Windows"],
            caption: "A click or a key still reaches the ones that are partly off screen.", section: .mouseTrackpad,
            tab: "mouse", tint: .purple
        ),
        .mouseLock: Info(
            title: "Stay in this window while you hold", short: "Focus lock key", icon: "lock", undo: "Focus Lock",
            anchors: ["Focus Lock Modifier"], section: .mouseTrackpad, tab: "mouse", tint: .purple
        ),
        .mouseEdge: Info(
            title: "Click the edge arrow to see the next window", short: "Edge arrow", icon: "arrow.right.to.line",
            undo: "Edge Navigation", anchors: ["Niri Edge Navigation"],
            caption: "Hover also moves you when focus follows the mouse and partly visible windows can take focus.",
            section: .mouseTrackpad, tab: "mouse", tint: .coral
        ),
        .mouseEdgeTime: Info(
            title: "Repeat on hover every", short: "Edge arrow time", icon: "timer", undo: "Edge Navigation",
            anchors: ["Edge navigation interval"], section: .mouseTrackpad, tab: "mouse", tint: .coral
        ),
        .edgeMasks: Info(
            title: "Hide the strips of parked windows", short: "Hide parked strips", icon: "rectangle.righthalf.filled",
            undo: "Edge Masks", anchors: ["Show Parking Edge Masks"],
            caption: "macOS keeps a narrow strip of every hidden window on screen.", section: .mouseTrackpad,
            tab: "mouse", tint: .coral
        ),
        .mouseMove: Info(
            title: "Move a window with the left button and", short: "Move with the mouse",
            icon: "arrow.up.and.down.and.arrow.left.and.right", undo: "Mouse Move",
            anchors: ["Left-Drag Move Modifier"],
            words: ["drag", "modifier"], section: .mouseTrackpad, tab: "mouse", tint: .blue
        ),
        .mouseResize: Info(
            title: "Resize it with the right button and", short: "Resize with the mouse",
            icon: "arrow.up.left.and.arrow.down.right", undo: "Mouse Resize", anchors: ["Right-Drag Resize Modifier"],
            words: ["drag", "modifier"], section: .mouseTrackpad, tab: "mouse", tint: .blue
        ),
        .groupDrag: Info(
            title: "Dragging a group to another display takes", short: "Dragging a group", icon: "square.on.square",
            undo: "Group Drag", anchors: ["Dwindle Group Across Displays"],
            caption: "For split windows, by the title bar. A tab always moves only itself.", section: .mouseTrackpad,
            tab: "mouse", tint: .blue
        ),
        .titleBarClick: Info(
            title: "Double-click a title bar to resize a tiled window", short: "Title bar double-click",
            icon: "cursorarrow.click.2", undo: "Title Bar", anchors: ["Title Bar Double-Click"],
            words: ["titlebar", "full width", "full height", "fullscreen", "zoom"],
            caption: "In Columns, this toggles full width or height. In Splits, it toggles full screen. When off, OmniWM leaves the double-click to the app and macOS.",
            section: .mouseTrackpad, tab: "mouse", tint: .blue
        )
    ]

    static let tools = overview.merging(switcher) { first, _ in first }.merging(quake) { first, _ in first }

    private static let overview: [Self: Info] = [
        .overviewOn: Info(
            title: "Overview", icon: "square.grid.2x2", undo: "Overview", anchors: ["Enable Overview", "Overview"],
            words: ["expose", "mission control"], section: .overview, tint: .blue
        ),
        .overviewZoom: Info(
            title: "Zoom when it opens", short: "Overview zoom", icon: "plus.magnifyingglass", undo: "Overview Zoom",
            anchors: ["Zoom", "Layout"], caption: "100% shows every workspace. More starts closer to your window.",
            section: .overview, tint: .blue
        ),
        .overviewInvert: Info(
            title: "Scroll the other way", short: "Invert overview scrolling", icon: "arrow.up.arrow.down",
            undo: "Scrolling", anchors: ["Invert Scrolling Direction", "Input"], section: .overview, tint: .orange
        ),
        .overviewWheel: Info(
            title: "Mouse wheel speed", short: "Overview wheel speed", icon: "computermouse", undo: "Wheel Speed",
            anchors: ["Mouse Wheel Speed"], section: .overview, tint: .orange
        ),
        .overviewButton: Info(
            title: "Open it with mouse button", short: "Overview mouse button", icon: "computermouse.fill",
            undo: "Mouse Button", anchors: ["Toggle Overview Mouse Button"],
            caption: "Buttons with another job can’t be chosen.", section: .overview, tint: .orange
        ),
        .overviewBackdrop: Info(
            title: "Behind the windows", short: "Overview backdrop", icon: "rectangle.fill", undo: "Overview Color",
            anchors: ["Backdrop Color", "Appearance"], section: .overview, tint: .pink
        ),
        .overviewNormal: Info(
            title: "Border of every window", short: "Overview borders", icon: "rectangle", undo: "Overview Color",
            anchors: ["Normal Window Border"], section: .overview, tint: .pink
        ),
        .overviewHovered: Info(
            title: "Under the pointer", short: "Overview hover border", icon: "cursorarrow.rays",
            undo: "Overview Color",
            anchors: ["Hovered Window Border"], section: .overview, tint: .pink
        ),
        .overviewMatch: Info(
            title: "Chosen window looks like your focus border", short: "Overview matches border",
            icon: "equal.square", undo: "Overview Color", anchors: ["Selected Border Matches Focus Border"],
            section: .overview, tint: .pink
        ),
        .overviewSelected: Info(
            title: "Chosen window", short: "Overview chosen border", icon: "checkmark.rectangle",
            undo: "Overview Color",
            anchors: ["Selected Window Border"], section: .overview, tint: .pink
        )
    ]

    private static let switcher: [Self: Info] = [
        .switcherOn: Info(
            title: "Window Switcher", icon: "rectangle.stack", undo: "Switcher", anchors: ["Enable Window Switcher"],
            words: ["alt-tab", "command-tab"], section: .windowSwitcher, tint: .purple
        ),
        .switcherCommandTab: Info(
            title: "⌘ Tab shows windows of", short: "⌘ Tab", icon: "command", undo: "⌘ Tab", anchors: ["Command-Tab"],
            section: .windowSwitcher, tint: .purple
        ),
        .switcherOptionTab: Info(
            title: "⌥ Tab shows windows of", short: "⌥ Tab", icon: "option", undo: "⌥ Tab", anchors: ["Option-Tab"],
            section: .windowSwitcher, tint: .purple
        ),
        .switcherScope: Info(
            title: "Last chosen", short: "Switcher scope", icon: "scope", undo: "Switcher",
            anchors: ["Remembered Scope"],
            section: .windowSwitcher, tint: .purple
        ),
        .switcherLook: Info(
            title: "How do you find a window?", short: "Switcher look", icon: "eye", undo: "Switcher Look",
            anchors: ["Look"], words: ["By picture", "By name", "By place", "ring", "list"], section: .windowSwitcher,
            tint: .pink
        ),
        .switcherOrder: Info(
            title: "In the order", short: "Switcher order", icon: "list.number", undo: "Switcher Order",
            anchors: ["Window Order"], section: .windowSwitcher, tint: .blue
        ),
        .switcherFooter: Info(
            title: "Show the bar below", short: "Switcher footer", icon: "rectangle.bottomthird.inset.filled",
            undo: "Switcher", anchors: ["Show Switcher Footer"],
            caption: "It shows the keys and how many windows there are.",
            section: .windowSwitcher, tint: .blue
        ),
        .paletteExpanded: Info(
            title: "Show results right away", short: "Palette opens with results", icon: "list.bullet.rectangle",
            undo: "Palette", anchors: ["Show Results on Open"],
            caption: "Pick one with the arrow keys before you type.", section: .commandPalette, tint: .mint
        ),
        .paletteUnified: Info(
            title: "Search everything at once", short: "Palette searches everything", icon: "magnifyingglass",
            undo: "Palette", anchors: ["Enable Unified Search"], words: ["unified search", "top hits"],
            caption: "The best three results come first. A shortcut for one kind still opens only that.",
            section: .commandPalette, tint: .mint
        ),
        .palettePasteOnEnter: Info(
            title: "Paste with Enter", icon: "doc.on.clipboard", undo: "Palette", anchors: ["Paste with Enter"],
            words: ["clipboard history", "copy", "return"],
            caption: "Enter pastes into the app you came from, and Shift + Enter copies. A click still copies.",
            section: .commandPalette, tint: .mint
        ),
        .tileSettings: Info(
            title: "Arrange this window like the others", short: "Tile Settings", icon: "gearshape",
            undo: "Settings Window",
            anchors: ["Tile Settings Window", "Settings Window"], caption: "From the next time you open it.",
            section: .general, tint: .blue
        ),
        .updateChecks: Info(
            title: "Look for updates by itself", short: "Look for updates", icon: "arrow.down.circle", undo: "Updates",
            anchors: ["Check for Updates Automatically", "Updates"],
            caption: "At most once a day. You decide whether to install one.", section: .general, tint: .mint
        ),
        .weatherService: Info(
            title: "Weather", short: "Weather service", icon: "cloud.sun", undo: "Online Services",
            anchors: ["Weather Service", "Built-in Services"], words: ["open-meteo", "forecast"],
            caption: "Sends the city or place you chose to \(hosts(.weather)).", section: .network, tint: .orange
        ),
        .lyricsService: Info(
            title: "Lyrics", icon: "music.note", undo: "Online Services", anchors: ["Lyrics"],
            words: ["lrclib", "song"],
            caption: "Sends the song’s title, artist, album and length to \(hosts(.lyrics)).",
            section: .network, tint: .pink
        ),
        .externalClaims: Info(
            title: "Let tools borrow windows and displays", short: "Tools may borrow windows",
            icon: "macwindow.badge.plus", undo: "Other Tools", anchors: ["External Claims", "External Tools"],
            words: ["agent screen"],
            caption: "Such as Agent Screen. OmniWM leaves them alone until the tool gives them back.",
            section: .general, tint: .purple
        ),
        .automation: Info(
            title: "Let scripts control OmniWM", short: "Scripts and omniwmctl", icon: "applescript",
            undo: "Other Tools", anchors: ["Automation", "Enable IPC"], words: ["ipc", "omniwmctl", "command line"],
            caption: "For omniwmctl and your own scripts (IPC).", section: .general, tint: .purple
        ),
        .launcherShell: Info(
            title: "Shell", short: "Launcher shell", icon: "apple.terminal", undo: "Shell",
            anchors: ["Execution Defaults", "Shell"], words: ["zsh", "bash", "fish", "nushell", "launcher"],
            section: .launcher, tint: .blue
        ),
        .launcherTerminal: Info(
            title: "Opens in", short: "Launcher terminal", icon: "macwindow", undo: "Terminal",
            anchors: ["Launcher Terminal"], words: ["launcher", "output"],
            caption: "Each command gets a fresh window and keeps its output. An entry can also run in the background.",
            section: .launcher, tint: .blue
        ),
        .terminalColors: Info(
            title: "Terminal colors", icon: "paintpalette", undo: "Terminal Colors", anchors: ["Terminal Colors"],
            words: ["ansi", "follow palette", "standard hues"],
            caption: "From the palette fits your wallpaper, but red may not look red. Familiar keeps red and green for git and ls.",
            section: .appTheming, tint: .pink
        )
    ]

    private static func hosts(_ service: ShellBuiltInService) -> String {
        service.hosts.sorted().formatted(.list(type: .and))
    }

    private static let quake: [Self: Info] = [
        .quakeOn: Info(
            title: "Enable the terminal", short: "Quake Terminal", icon: "terminal", undo: "Terminal",
            anchors: ["Enable Quake Terminal", "Quake Terminal"], words: ["drop-down", "console"],
            section: .quakeTerminal, tint: .pink
        ),
        .quakeProvider: Info(
            title: "Program", short: "Terminal program", icon: "app", undo: "Terminal", anchors: ["Terminal"],
            words: ["ghostty", "kitty", "foot"], section: .quakeTerminal, tint: .pink
        ),
        .quakePosition: Info(
            title: "Place", short: "Terminal position", icon: "rectangle.topthird.inset.filled",
            undo: "Terminal Position", anchors: ["Position", "Position & Size"], section: .quakeTerminal, tint: .blue
        ),
        .quakeDisplay: Info(
            title: "On the display with", short: "Terminal display", icon: "display", undo: "Terminal Display",
            anchors: ["Show On"], section: .quakeTerminal, tint: .blue
        ),
        .quakeWidth: Info(
            title: "Width", short: "Terminal width", icon: "arrow.left.and.right", undo: "Terminal Size",
            anchors: ["Width"], section: .quakeTerminal, tint: .blue
        ),
        .quakeHeight: Info(
            title: "Height", short: "Terminal height", icon: "arrow.up.and.down", undo: "Terminal Size",
            anchors: ["Height"], section: .quakeTerminal, tint: .blue
        ),
        .quakeEffect: Info(
            title: "Background", short: "Terminal background", icon: "square.on.circle", undo: "Terminal Look",
            anchors: ["Background Effect", "Appearance"], section: .quakeTerminal, tint: .purple
        ),
        .quakeOpacity: Info(
            title: "Opacity", short: "Terminal opacity", icon: "circle.lefthalf.filled", undo: "Terminal Look",
            anchors: ["Quake Background Opacity"], section: .quakeTerminal, tint: .purple
        ),
        .quakeBlur: Info(
            title: "Blur", short: "Terminal blur", icon: "drop", undo: "Terminal Look", anchors: ["Background Blur"],
            caption: "Shows once the terminal is see-through.", section: .quakeTerminal, tint: .purple
        ),
        .quakeTime: Info(
            title: "Slides in within", short: "Terminal animation", icon: "timer", undo: "Terminal",
            anchors: ["Animation Duration", "Behavior"], section: .quakeTerminal, tint: .orange
        ),
        .quakeAutoHide: Info(
            title: "Hide it when you go elsewhere", short: "Terminal hides itself", icon: "eye.slash", undo: "Terminal",
            anchors: ["Auto-hide on Focus Loss", "Kitty Behavior", "foot Behavior"], section: .quakeTerminal,
            tint: .orange
        ),
        .quakeOwnPlace: Info(
            title: "Set place and size here", short: "Own terminal place", icon: "macwindow",
            undo: "Terminal Position",
            anchors: ["Override Kitty Placement", "Kitty Placement", "Override foot Placement", "foot Placement"],
            caption: "Otherwise kitty’s or foot’s own file decides. Counts from the next time it shows.",
            section: .quakeTerminal, tint: .blue
        ),
        .quakeOwnOpacity: Info(
            title: "Set the opacity here", short: "Own terminal opacity", icon: "circle.dashed", undo: "Terminal Look",
            anchors: ["Override Kitty Opacity", "Kitty Appearance", "Override foot Opacity", "foot Appearance"],
            caption: "Otherwise kitty’s or foot’s own file decides.", section: .quakeTerminal, tint: .purple
        ),
        .quakeDim: Info(
            title: "Darken the rest of the screen", short: "Terminal darkens the screen", icon: "moon",
            undo: "Terminal Look", anchors: ["Dim Screen"], caption: "While you type in foot.",
            section: .quakeTerminal, tint: .purple
        )
    ]
}
