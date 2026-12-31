// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    enum DrawerShortcut: Equatable {
        case available
        case spaces
        case needsHost
    }

    var drawers: [ShellDrawerConfig] {
        snapshot?.config.drawers ?? []
    }

    func previewConfig(of drawer: ShellDrawerConfig) -> ShellConfig? {
        guard var config = snapshot?.config else { return nil }
        var shown = ShellDrawerConfig(id: drawer.id, edge: .right, widgets: drawer.widgets, hover: false)
        shown.chrome = drawer.chrome
        config.drawers = [shown]
        return config
    }

    func drawer(_ id: String) -> ShellDrawerConfig? {
        drawers.first { $0.id == id }
    }

    func isStyleDrawer(_ id: String) -> Bool {
        snapshot?.config.styleDrawers.contains(id) == true
    }

    func drawerMembers(_ id: String) -> [String] {
        Self.unique(drawer(id)?.widgets ?? [])
    }

    func drawerCandidates(_ id: String?) -> [String] {
        let members = id.map(drawerMembers) ?? []
        return layout?.widgets.filter { !$0.isBarComponent && !members.contains($0.name) }.map(\.name) ?? []
    }

    func drawerNameProblem(_ name: String) -> String? {
        ShellDrawerName.problem(
            name, drawers: drawers.map(\.id) + (snapshot?.config.styleDrawers ?? []),
            widgets: snapshot.map { ShellDrawerName.widgets($0.layout, config: $0.config) } ?? []
        )
    }

    func drawerShortcut(_ id: String) -> DrawerShortcut {
        if id.contains(where: \.isWhitespace) { return .spaces }
        let action = ActionCatalog.shellTogglePrefix + id
        if settings.hotkeyBindings.contains(where: { $0.id == action }) { return .available }
        return .needsHost
    }

    func drawerTarget(_ id: String, key: String) -> ShellSettingsWriteQueue.Target {
        barTarget(key, table: "drawer." + id)
    }

    func panelRequest(_ names: [String]) -> ShellSettingsPreview.PanelRequest? {
        snapshot.map {
            .init(names: names, config: $0.config, sourceGeneration: configuration.sourceGeneration)
        }
    }

    private nonisolated static func unique(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        return names.filter { seen.insert($0).inserted }
    }
}
