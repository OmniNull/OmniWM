// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension ShellConfigurationCoordinator {
    func takeOff(_ widget: String) async throws {
        try await ensureLoaded()
        let widgets = shellDirectory.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
        let target = widgets.appendingPathComponent(widget, isDirectory: true)
        let config = config, profile = config.profile
        let placed = config.widgetReferences + (config.island?.components.map(\.widget) ?? [])
        let names = Set(placed.filter {
            ShellStyleInstaller.isSameItem(widgets.appendingPathComponent(ShellSlotID.base($0)), target)
        })
        guard !names.isEmpty else { return }
        let emptied = config.drawers.filter { !$0.widgets.isEmpty && names.isSuperset(of: $0.widgets) }
        if emptied.contains(where: { config.styleDrawers.contains($0.id) }) {
            throw ShellStyleInstaller.Failure(
                "It’s the only widget in a drawer of your style. Put another one in that drawer first."
            )
        }
        for drawer in config.drawers where !names.isDisjoint(with: drawer.widgets) {
            if emptied.contains(where: { $0.id == drawer.id }) { try await deleteDrawer(drawer.id, profile: profile) }
            else { try await editDrawerWidgets(drawer.id, profile: profile) { $0.removeAll(where: names.contains) } }
        }
        for component in config.island?.components ?? [] where names.contains(component.widget) {
            _ = try await island(.remove(id: component.id), profile: profile)
        }
        if !names.isDisjoint(with: config.leading + config.center + config.trailing) {
            try await editBar(profile: profile) { layout in
                layout.leading.removeAll(where: names.contains)
                layout.center.removeAll(where: names.contains)
                layout.trailing.removeAll(where: names.contains)
            }
        }
    }

    func putBack(
        _ backup: URL, as kind: CatalogKind, named name: String, receipt: ShellStyleInstaller.Receipt?
    ) async throws {
        let shell = shellDirectory
        try await ordered { [self] in
            if kind == .app { beginAppChange(name) }
            defer { if kind == .app { endAppChange(name) } }
            try await persistence().perform { _ in
                try ShellStyleInstaller.putBack(backup, as: kind, named: name, receipt: receipt, in: shell)
            }
            try await saved(refreshMetadata: true, scanInputs: true)
        }
    }
}
