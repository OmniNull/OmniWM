// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

enum StatusMenuAnchor {
    case statusItem(NSStatusItem)
    case frame(CGRect, edge: PopupAttachment.Edge, visibleFrame: CGRect)
}

@MainActor
final class StatusMenuHost: NSObject, NSMenuDelegate {
    typealias Action = @MainActor () -> Void
    typealias Presenter = @MainActor (NSMenu, StatusMenuAnchor) -> Void

    let model: StatusMenuModel
    private let focusPolicyEngine: FocusPolicyEngine
    private let presenter: Presenter
    private var activeMenu: NSMenu?
    private var actions: [Action] = []
    private var selectedAction: Action?
    let controlExample: StatusMenuControlExample

    var isVisible: Bool {
        activeMenu != nil
    }

    init(
        model: StatusMenuModel,
        focusPolicyEngine: FocusPolicyEngine,
        motionPolicy: MotionPolicy,
        ownedWindowRegistry: OwnedWindowRegistry,
        presenter: @escaping Presenter = StatusMenuHost.present
    ) {
        self.model = model
        self.focusPolicyEngine = focusPolicyEngine
        controlExample = StatusMenuControlExample(registry: ownedWindowRegistry, motionPolicy: motionPolicy)
        self.presenter = presenter
        super.init()
    }

    // Blocks until menu tracking ends, then returns the chosen action so the caller can run it with the menu gone.
    func trackMenu(from anchor: StatusMenuAnchor) -> Action? {
        guard activeMenu == nil else { return nil }
        model.menuWillOpen()
        let menu = makeMenu()
        activeMenu = menu
        focusPolicyEngine.beginLease(owner: .statusPanel, reason: "status_panel", duration: nil)
        presenter(menu, anchor)
        controlExample.hide()
        focusPolicyEngine.endLease(owner: .statusPanel)
        activeMenu = nil
        actions.removeAll()
        defer { selectedAction = nil }
        return selectedAction
    }

    func dismiss() {
        activeMenu?.cancelTracking()
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard model.settings.statusMenu.showControlHelp else { return }
        controlExample.highlight(item, in: menu)
    }

    private static func present(_ menu: NSMenu, from anchor: StatusMenuAnchor) {
        switch anchor {
        case let .statusItem(statusItem):
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        case let .frame(sourceFrame, edge, visibleFrame):
            let frame = PopupAttachment(sourceFrame: sourceFrame, edge: edge)
                .frame(size: menu.size, visibleFrame: visibleFrame)
            menu.popUp(positioning: nil, at: CGPoint(x: frame.minX, y: frame.maxY), in: nil)
        }
    }

    @objc private func select(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        selectedAction = actions[sender.tag]
    }
}

extension StatusMenuHost {
    private func makeMenu() -> NSMenu {
        actions.removeAll()
        let menu = menu(sections: [
            [headerItem()],
            noticeItems(),
            controlItems(),
            primaryItems(),
            submenuItems(),
            footerItems()
        ])
        menu.delegate = self
        return menu
    }

    private func headerItem() -> NSMenuItem {
        let item = infoItem("OmniWM", image: OmniWMBrandMark.statusItemImage(pointSize: 18))
        item.subtitle = "v\(Bundle.main.appDisplayVersion ?? "0.3.1")"
        return item
    }

    private func noticeItems() -> [NSMenuItem] {
        let model = model
        var items: [NSMenuItem] = []
        if model.isSecureInputIndicated {
            items.append(actionItem("Secure Input is on", icon: "lock.fill", tint: .systemRed) {
                model.showSecureInputExplanation()
            })
        }
        if let title = model.leaveKeyboardModeTitle {
            let tint = StatusBarController.keyboardModeColor(model.keyboardModeKind)
            items.append(actionItem(title, icon: "keyboard", tint: tint) { model.leaveKeyboardMode() })
        }
        if !model.diagnosticsIssues.isEmpty {
            items.append(actionItem(
                "Issues Detected (\(model.diagnosticsIssues.count))",
                icon: "exclamationmark.triangle.fill"
            ) { model.openSettings(section: .diagnostics) })
        }
        if model.displaySpacesMode != .enabled {
            items.append(infoItem(
                model.displaySpacesMode == .disabled
                    ? "Enable “Displays have separate Spaces”"
                    : "Could not verify display Spaces setting",
                image: Self.symbol("exclamationmark.triangle.fill")
            ))
        }
        return items
    }

    private func controlItems() -> [NSMenuItem] {
        let tiles = model.visibleToggleTiles
        guard !tiles.isEmpty else { return [] }
        let showsHelp = model.settings.statusMenu.showControlHelp
        return [.sectionHeader(title: "Controls")] + tiles.map { tile in
            let item = toggleItem(tile.control.label, icon: tile.control.icon, isOn: tile.isOn.wrappedValue) {
                tile.isOn.wrappedValue = $0
            }
            item.setAccessibilityLabel(tile.control.accessibilityName)
            item.setAccessibilityHelp(showsHelp ? tile.control.explanation : nil)
            item.representedObject = tile.control
            return item
        }
    }

    private func primaryItems() -> [NSMenuItem] {
        let model = model
        var items: [NSMenuItem?] = []
        if model.canShowHiddenIcons {
            items.append(visibleItem(.hiddenIcons) { model.showHiddenIcons() })
        }
        items.append(visibleItem(.settings) { model.openSettings() })
        items.append(visibleItem(.appRules) { model.openAppRules() })
        items.append(visibleItem(.openShellFolder) { model.openShellFolder() })
        items.append(visibleItem(.community, title: model.communityTitle) { model.openCommunity() })
        if model.checkForUpdatesAction != nil {
            items.append(visibleItem(.checkForUpdates) { model.checkForUpdates() })
        }
        return items.compactMap { $0 }
    }

    private func submenuItems() -> [NSMenuItem] {
        [
            submenuItem(.advanced, sections: [ipcItems(), settingsFileItems()]),
            submenuItem(.diagnostics, sections: [diagnosticsItems()]),
            submenuItem(.helpLinks, sections: [helpItems()])
        ].compactMap { $0 }
    }

    private func footerItems() -> [NSMenuItem] {
        let model = model
        return [
            visibleItem(.sponsors) { model.openSponsors() },
            actionItem("Quit OmniWM", icon: "power") { model.quit() }
        ].compactMap { $0 }
    }

    private func ipcItems() -> [NSMenuItem] {
        guard model.ipcMenuEnabled else { return [] }
        let model = model
        var items: [NSMenuItem] = [
            .sectionHeader(title: "IPC / CLI"),
            toggleItem(
                "Enable IPC",
                icon: "point.3.connected.trianglepath.dotted",
                isOn: model.settings.ipcEnabled
            ) { model.settings.ipcEnabled = $0 }
        ]
        switch model.cliStatus {
        case .appManaged:
            items.append(actionItem("Remove CLI from PATH…", icon: "trash") { model.removeCLI() })
        case .conflict:
            items.append(infoItem(
                "CLI path is already occupied",
                image: Self.symbol("exclamationmark.triangle.fill")
            ))
        case .homebrewManaged:
            items.append(infoItem("CLI available via Homebrew", image: Self.symbol("checkmark.circle.fill")))
        case .notInstalled:
            items.append(actionItem("Install CLI to PATH…", icon: "terminal") { model.installCLI() })
        case nil:
            break
        }
        return items
    }

    private func settingsFileItems() -> [NSMenuItem] {
        let model = model
        return [
            .sectionHeader(title: "Settings File"),
            actionItem("Reveal Settings File", icon: "folder") { model.performSettingsFileAction(.reveal) },
            actionItem("Edit Settings File", icon: "pencil") { model.performSettingsFileAction(.open) }
        ]
    }

    private func diagnosticsItems() -> [NSMenuItem] {
        let model = model
        return traceItems() + [
            actionItem("Open Troubleshooting…", icon: "stethoscope") { model.openSettings(section: .diagnostics) }
        ]
    }

    private func traceItems() -> [NSMenuItem] {
        let model = model
        let measuresPerformance = model.traceCaptureProfile == .performance
        switch model.traceCapturePhase {
        case .idle:
            return [
                actionItem("Record a Problem", icon: "record.circle") { model.startTraceRecording(profile: .problem) },
                actionItem("Measure Performance", icon: "gauge.with.dots.needle.67percent") {
                    model.startTraceRecording(profile: .performance)
                }
            ]
        case .starting:
            return [infoItem(
                measuresPerformance ? "Starting performance capture…" : "Starting diagnostics…",
                image: Self.symbol("hourglass")
            )]
        case .recording:
            let startedAt = model.traceCaptureStartedAt
            return [actionItem(
                measuresPerformance ? "Stop & Save Performance Capture" : "Stop & Save Recording",
                icon: "stop.circle"
            ) { model.stopTraceRecording(startedAt: startedAt) }]
        case .finalizing:
            return [infoItem(
                measuresPerformance ? "Finalizing performance capture…" : "Finalizing diagnostics…",
                image: Self.symbol("hourglass")
            )]
        }
    }

    private func helpItems() -> [NSMenuItem] {
        let model = model
        return [
            actionItem("Welcome to OmniWM", icon: "sparkles") { model.openWelcome() },
            linkItem("GitHub", icon: "link", url: "https://github.com/OmniNull/OmniWM"),
            linkItem("Sponsor on GitHub", icon: "heart", url: "https://github.com/sponsors/BarutSRB")
        ]
    }
}

extension StatusMenuHost {
    private func menu(sections: [[NSMenuItem]]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for section in sections where !section.isEmpty {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            section.forEach(menu.addItem)
        }
        return menu
    }

    private func actionItem(
        _ title: String,
        icon: String,
        tint: NSColor? = nil,
        perform: @escaping Action
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(select(_:)), keyEquivalent: "")
        item.target = self
        Self.setIcon(Self.symbol(icon, tint: tint), on: item)
        item.tag = actions.count
        actions.append(perform)
        return item
    }

    private func toggleItem(
        _ title: String,
        icon: String,
        isOn: Bool,
        set: @escaping @MainActor (Bool) -> Void
    ) -> NSMenuItem {
        let item = actionItem(title, icon: icon) { set(!isOn) }
        item.state = isOn ? .on : .off
        return item
    }

    private func linkItem(_ title: String, icon: String, url: String) -> NSMenuItem {
        actionItem(title, icon: icon) {
            if let url = URL(string: url) { NSWorkspace.shared.open(url) }
        }
    }

    private func infoItem(_ title: String, image: NSImage?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        Self.setIcon(image, on: item)
        item.isEnabled = false
        return item
    }

    private func visibleItem(
        _ item: StatusMenuItem,
        title: String? = nil,
        perform: @escaping Action
    ) -> NSMenuItem? {
        guard model.isMenuItemVisible(item) else { return nil }
        return actionItem(title ?? item.title, icon: item.icon, perform: perform)
    }

    private func submenuItem(_ item: StatusMenuItem, sections: @autoclosure () -> [[NSMenuItem]]) -> NSMenuItem? {
        guard model.isMenuItemVisible(item) else { return nil }
        let menuItem = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
        Self.setIcon(Self.symbol(item.icon), on: menuItem)
        menuItem.submenu = menu(sections: sections())
        return menuItem
    }

    // macOS 27 hides menu item images unless an item asks for them.
    private static func setIcon(_ image: NSImage?, on item: NSMenuItem) {
        item.image = image
        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
    }

    private static func symbol(_ name: String, tint: NSColor? = nil) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        guard let tint else { return image }
        return image?.withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [tint]))
    }
}
