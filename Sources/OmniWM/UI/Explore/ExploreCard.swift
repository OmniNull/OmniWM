// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

enum ExploreTarget: Equatable {
    case settings(SettingsDestination)
    case palette(CommandPaletteMode)
    case terminal, store, sponsors

    @MainActor func open(_ controller: WMController) {
        switch self {
        case let .settings(destination):
            controller.settingsWindowController.show(
                settings: controller.settings, controller: controller, destination: destination
            )
        case let .palette(mode): controller.openCommandPalette(mode: mode)
        case .terminal: controller.toggleQuakeTerminal()
        case .store: controller.openCommunityWindow()
        case .sponsors: controller.openSponsorsWindow()
        }
    }
}

struct ExploreButton: Equatable {
    let title: String
    let target: ExploreTarget

    static func open(_ target: ExploreTarget) -> Self {
        Self(title: "Open", target: target)
    }

    static func settings(_ route: SettingsRoute) -> Self {
        Self(title: "Settings…", target: .settings(.page(route)))
    }

    static func turnOn(_ route: SettingsRoute) -> Self {
        Self(title: "Turn On…", target: .settings(.page(route)))
    }
}

struct ExploreCard: Identifiable {
    let title: String
    let text: String
    let icon: String
    let tint: SettingsTint
    var keys: String?
    var button: ExploreButton?

    var id: String {
        title
    }
}

struct ExploreGroup: Identifiable {
    let title: String
    let cards: [ExploreCard]

    var id: String {
        title
    }

    @MainActor static func all(for controller: WMController) -> [ExploreGroup] {
        [
            ExploreGroup(title: "Find things faster", cards: finding(controller)),
            ExploreGroup(title: "Arrange your windows", cards: arranging(controller)),
            ExploreGroup(title: "Make it yours", cards: personal)
        ]
    }

    @MainActor private static func finding(_ controller: WMController) -> [ExploreCard] {
        let settings = controller.settings
        let findsCommands = settings.commandPalette.isModeEnabled(.commands)
        let findsWindows = settings.commandPalette.isModeEnabled(.windows)
        let hasTerminal = settings.quakeTerminal.enabled
        let switcher = settings.windowSwitcher.enabled ? settings.windowSwitcher.export().shortcuts : nil
        let summon = controller.presentationShortcuts().chords(for: .paletteShortcut(.alternate)).first
        return [
            ExploreCard(
                title: "Command palette",
                text: "Find any window or app. Under Commands: all OmniWM can do.",
                icon: "magnifyingglass", tint: .blue,
                keys: findsCommands ? keys(.openCommandPalette, controller) : nil,
                button: findsCommands ? .open(.palette(.commands)) : .turnOn(SettingsRoute(section: .commandPalette))
            ),
            ExploreCard(
                title: "Bring a window here",
                text: "In the palette’s Windows list, these keys put a window beside yours.",
                icon: "arrow.right.to.line", tint: .blue, keys: findsWindows ? summon?.humanReadableString : nil,
                button: findsWindows ? nil : .turnOn(SettingsRoute(section: .commandPalette))
            ),
            ExploreCard(
                title: "Window switcher",
                text: "Hold a key and press Tab to switch windows, even within the same app.",
                icon: "rectangle.stack", tint: .blue,
                keys: switcher
                    .flatMap { $0.optionTab != .disabled ? "Option+Tab" : $0.isEnabled ? "Command+Tab" : nil },
                button: switcher == nil ? .turnOn(SettingsRoute(section: .windowSwitcher))
                    : .settings(SettingsRoute(section: .windowSwitcher))
            ),
            ExploreCard(
                title: "Quake terminal",
                text: "A terminal that drops down over your windows. The same keys hide it again.",
                icon: "terminal", tint: .blue,
                keys: hasTerminal ? keys(.presentation(.quakeTerminal), controller) : nil,
                button: hasTerminal ? .open(.terminal) : .turnOn(SettingsRoute(section: .quakeTerminal))
            )
        ]
    }

    @MainActor private static func arranging(_ controller: WMController) -> [ExploreCard] {
        let settings = controller.settings
        let workspaces = ExploreCard(
            title: "Workspaces", text: "Give each one a name, a display and its own layout.",
            icon: "square.grid.2x2", tint: .orange, button: .settings(SettingsRoute(section: .workspaces))
        )
        guard settings.workspaces.defaultLayoutType != .dwindle else {
            return [
                ExploreCard(
                    title: "Tabs", text: "Put several windows into one place as tabs, or take one out again.",
                    icon: "rectangle.on.rectangle", tint: .orange, keys: moveKeys(vertical: false, controller)
                ),
                workspaces
            ]
        }
        let orientation = controller.monitorForInteraction().map(settings.monitors.effectiveOrientation)
        let vertical = orientation == .vertical, stacks = settings.niri.moveWindowStacksIntoColumn
        let line = vertical ? "row" : "column"
        return [
            ExploreCard(
                title: "Stack or unstack", text: "Put two windows into one \(line), or give one its own \(line) again.",
                icon: vertical ? "rectangle.split.2x1" : "rectangle.split.1x2", tint: .orange,
                keys: stacks ? moveKeys(vertical: vertical, controller) : nil,
                button: stacks ? nil : .turnOn(SettingsControlKey.stackMoved.route())
            ),
            ExploreCard(
                title: "Tabs", text: "Show a stack as tabs, so the window you use gets all the room.",
                icon: "rectangle.on.rectangle", tint: .orange, keys: keys(.column(.toggleTabbed), controller)
            ),
            ExploreCard(
                title: "\(line.capitalized)s on screen", text: "Choose how many \(line)s you see at once.",
                icon: vertical ? "rectangle.split.1x2" : "rectangle.split.3x1", tint: .orange,
                button: .settings(SettingsControlKey.visibleColumns.route())
            ),
            workspaces
        ]
    }

    private static let personal = [
        ExploreCard(
            title: "Community store", text: "Add widgets, styles and apps that other people made.",
            icon: "storefront", tint: .pink, button: .open(.store)
        ),
        ExploreCard(
            title: "Pinned settings",
            text: "Your favorites in one place. In Edit Pins, drag a block’s corner to see more.",
            icon: "pin", tint: .pink, button: .open(.settings(.tab(.pinned)))
        ),
        ExploreCard(
            title: "Sponsors", text: "Meet the people who keep OmniWM going.",
            icon: "heart", tint: .pink, button: .open(.sponsors)
        )
    ]

    @MainActor private static func moveKeys(vertical: Bool, _ controller: WMController) -> String? {
        let back = keys(.move(vertical ? .up : .left), controller)
        let forth = keys(.move(vertical ? .down : .right), controller)
        let (first, second) = vertical ? ("Up", "Down") : ("Left", "Right")
        guard let back, back.replacing("\(first) Arrow", with: "\(second) Arrow") == forth else { return back ?? forth }
        return back.replacing("\(first) Arrow", with: "\(first) or \(second) Arrow")
    }

    @MainActor private static func keys(_ command: HotkeyCommand, _ controller: WMController) -> String? {
        guard controller.settings.hotkeysEnabled else { return nil }
        return controller.settings.hotkeyBindings.first { $0.command == command && !$0.binding.isUnassigned }?
            .binding.humanReadableString.replacing("Grave", with: "`")
    }
}
