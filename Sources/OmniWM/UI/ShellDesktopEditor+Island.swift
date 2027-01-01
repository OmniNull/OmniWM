// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    enum IslandKind: Equatable {
        case absent
        case focusRibbon
        case composed
        case styleDefined
        case unavailable(String)
    }

    var island: ShellIslandConfig? {
        snapshot?.config.island
    }

    var islandKind: IslandKind? {
        guard let snapshot else { return nil }
        guard let island = snapshot.config.island else { return .absent }
        if island.root == ShellIslandConfig.focusRibbon { return .focusRibbon }
        if let problem = snapshot.islandProblem { return .unavailable(problem) }
        return snapshot.island?.settings == nil ? .styleDefined : .composed
    }

    var islandComponents: [ShellComponentInstance] {
        island?.components ?? []
    }

    var islandEntries: [ShellComponentCatalog.Entry] {
        snapshot?.island?.entries ?? []
    }

    static let islandAppearanceKeys = ["appearance", "width", "radius", "backgroundColor", "highlightColor"]
    static let islandActionKeys = ["clickTarget", "rightClickTarget", "swipeTarget"]
    static let islandHoverKeys = [
        "hoverPreview", "hoverDelay", "hoverGrace", "swipeDirection", "swipeSource", "swipeDistance"
    ]
    static let islandMotionKeys = ["springResponse", "springBounce"]
    static let islandFixedKeys = islandAppearanceKeys + islandActionKeys + islandHoverKeys + islandMotionKeys

    var islandRootOptions: [String: ShellComponentOption] {
        snapshot?.island?.settings?.options ?? [:]
    }

    var islandStyleOptionKeys: [String] {
        let shown = Set(Self.islandFixedKeys)
        return islandRootOptions.filter { !shown.contains($0.key) }
            .map { (key: $0.key, title: $0.value.title) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map(\.key)
    }

    var islandRootValues: [String: ShellComponentValue] {
        guard let snapshot, let root = snapshot.config.island?.root else { return [:] }
        return ShellWidgetSettingsModel.values(widget: root, config: snapshot.config)
    }

    var islandFullWidth: Bool {
        barOverride?.settings.fullWidth ?? false
    }

    func component(_ id: String) -> ShellComponentInstance? {
        islandComponents.first { $0.id == id }
    }

    func componentTitle(_ id: String) -> String {
        snapshot?.componentTitles[id] ?? component(id).map { ShellBarLayout.title(of: $0.widget) } ?? id
    }

    func componentDescriptor(_ id: String) -> ShellComponentDescriptor? {
        component(id).flatMap { snapshot?.descriptors[$0.widget] }
    }

    func componentTarget(_ id: String, key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: ["island", id, key])
    }

    func islandRootTarget(_ key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: ["island-root", key])
    }
}
