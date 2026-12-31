// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum StatusMenuTile: Hashable, Sendable {
    case control(StatusMenuControl)
    case columnWidth

    static let all: [Self] = [
        .control(.workspaceBarEnabled), .control(.bordersEnabled), .control(.inactiveDimmingEnabled),
        .control(.preventSleepEnabled), .control(.focusFollowsMouse), .control(.moveMouseToFocusedWindow),
        .control(.mouseWarpEnabled), .control(.focusCrossesMonitorAtEdge), .control(.moveCrossesMonitorAtEdge),
        .control(.focusFollowsWindowToMonitor), .control(.hiddenBarEnabled), .columnWidth
    ]

    var label: String {
        switch self {
        case let .control(control): control.label
        case .columnWidth: "Window Width"
        }
    }

    var icon: String {
        switch self {
        case let .control(control): control.icon
        case .columnWidth: "arrow.left.and.right"
        }
    }
}

extension StatusMenuTile: RawRepresentable {
    init?(rawValue: String) {
        if rawValue == "columnWidth" { self = .columnWidth }
        else if let control = StatusMenuControl(rawValue: rawValue) { self = .control(control) }
        else { return nil }
    }

    var rawValue: String {
        switch self {
        case let .control(control): control.rawValue
        case .columnWidth: "columnWidth"
        }
    }
}

struct StatusMenuSwitches {
    var tiles: [StatusMenuTile] = []
    var others: [StatusMenuTile] = []
    var specs: [StatusMenuControl: ToggleTileSpec] = [:]

    var isEmpty: Bool {
        tiles.isEmpty && others.isEmpty
    }

    var otherControls: [StatusMenuTile] {
        others.filter { $0 != .columnWidth }
    }
}

extension StatusMenuModel {
    var switches: StatusMenuSwitches {
        guard settings.statusMenu.showControls else { return StatusMenuSwitches() }
        let specs = Dictionary(uniqueKeysWithValues: visibleToggleTiles.map { ($0.control, $0) })
        let available = StatusMenuTile.all.filter { tile in
            switch tile {
            case let .control(control): specs[control] != nil
            case .columnWidth: true
            }
        }
        let tiles = settings.statusMenu.tiles.compactMap(StatusMenuTile.init(rawValue:)).filter(available.contains)
        return StatusMenuSwitches(tiles: tiles, others: available.filter { !tiles.contains($0) }, specs: specs)
    }

    func addTile(_ tile: StatusMenuTile) {
        guard !settings.statusMenu.tiles.contains(tile.rawValue) else { return }
        settings.statusMenu.tiles.append(tile.rawValue)
    }

    func removeTile(_ tile: StatusMenuTile) {
        settings.statusMenu.tiles.removeAll { $0 == tile.rawValue }
    }

    func arrangeTiles(_ tiles: [StatusMenuTile]) {
        var names = tiles.map(\.rawValue)[...]
        let shown = Set(names)
        settings.statusMenu.tiles = settings.statusMenu.tiles.map { shown.contains($0) ? names.removeFirst() : $0 }
    }
}

extension StatusMenuModel {
    func resizeWindow(grows: Bool) {
        guard let controller, let workspace = controller.activeWorkspace()?.id else { return }
        let manager = controller.workspaceManager
        let orientation = manager.monitor(for: workspace).map(settings.monitors.effectiveOrientation)
        _ = controller.commandHandler.performCommand(Self.widthCommand(
            in: manager.activeLayoutKind(for: workspace), orientation: orientation ?? .horizontal, grows: grows
        ))
    }

    static func widthCommand(
        in layout: ActiveLayoutKind, orientation: Monitor.Orientation, grows: Bool
    ) -> HotkeyCommand {
        switch (layout, orientation) {
        case (.niri, .horizontal): .sizing(.resizeContainerPrimarySpan(grow: grows))
        case (.niri, .vertical): .sizing(.resizeWindowSecondarySpan(grow: grows))
        case (.dwindle, _): .dwindle(.resizeAlongAxis(.horizontal, grows))
        }
    }
}
