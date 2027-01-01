// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

enum ShellSettingsPreview {
    enum Surface: Equatable, Sendable {
        case bar
        case island(expanded: Bool)
        case drawer(String)
    }

    struct Display: Equatable {
        let monitor: Monitor
        let resolved: ResolvedBarSettings
    }

    struct Sample: Equatable {
        let name: String
        let image: CGImage
        let size: CGSize

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name == rhs.name && lhs.size == rhs.size && lhs.image === rhs.image
        }
    }

    struct Request: Equatable {
        let config: ShellConfig
        let surface: Surface
        let style: ShellBarStyle
        let scale: CGFloat
        let dark: Bool
        let fullWidth: Bool
        let sourceGeneration: UInt64
        var display: Display?
        var samples: [Sample] = []
        var highlighted: Set<String> = []

        var barFullWidth: Bool {
            display?.resolved.fullWidth ?? fullWidth
        }

        func hasSample(of widget: String) -> Bool {
            samples.contains { $0.name == widget }
        }
    }

    @MainActor
    static func style(settings: WorkspaceBarSettings, config: ShellConfig, monitor: Monitor? = nil) -> ShellBarStyle {
        let isolated = settings.isolated(profileOverride: config.barOverride)
        let previewMonitor = monitor ?? ShellSettingsPreviewSamples.monitor()
        let resolved = isolated.resolved(for: previewMonitor)
        let height = monitor.map {
            WorkspaceBarGeometry.resolve(monitor: $0, resolved: resolved, isVisible: true).barHeight
        } ?? CGFloat(resolved.height)
        let snapshot = WorkspaceBarSnapshot(
            projection: .init(items: [], scratchpads: []), backgroundOpacity: resolved.backgroundOpacity,
            barHeight: height
        )
        return ShellBarStyle(
            resolved, settings: isolated, snapshot: snapshot,
            menuBarHidden: WorkspaceBarManager.hidesMenuBar(resolved)
        )
    }

    @MainActor
    static func display(settings: WorkspaceBarSettings, config: ShellConfig, monitor: Monitor) -> Display {
        Display(
            monitor: monitor,
            resolved: settings.isolated(profileOverride: config.barOverride).resolved(for: monitor)
        )
    }

    @MainActor
    static func cachedImage(
        for request: Request, slot: ShellSettingsPreviewCache.Slot? = nil
    ) async throws -> CGImage {
        try await ShellSettingsPreviewCache.shared.image(for: request, slot: slot)
    }

    @MainActor
    static func islandData(for request: Request, config: ShellIslandConfig) -> ShellIslandData {
        let monitor = request.display?.monitor ?? ShellSettingsPreviewSamples.monitor()
        let resolved = request.display?.resolved
            ?? WorkspaceBarSettings().isolated(profileOverride: request.config.barOverride).resolved(for: monitor)
        let reserved = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: resolved.enabled)
            .reservedInsets
        return ShellIslandData(
            monitor: monitor, geometry: ShellIslandGeometry(monitor: monitor, size: config.size(on: monitor)),
            visible: true, fullscreen: false, reservedInsets: reserved
        )
    }

    @MainActor
    static func render(_ request: Request) async throws -> CGImage {
        try await render(request, renderBudget: ShellWidgetPackage.renderBudget)
    }

    @MainActor
    static func render(_ request: Request, renderBudget: UInt64) async throws -> CGImage {
        let config = request.config
        let names: [String]
        let islandSize: CGSize?
        let islandData: ShellIslandData?
        let expanded: Bool?
        switch request.surface {
        case .bar:
            names = config.leading + config.center + config.trailing
            islandSize = nil
            islandData = nil
            expanded = nil
        case let .island(value):
            guard let island = config.island else {
                throw ShellScriptFailure(kind: .runtime, message: "This style does not include an island.")
            }
            names = [island.root]
            if island.sizing == .display {
                let data = self.islandData(for: request, config: island)
                islandData = data
                islandSize = data.size
            } else {
                islandData = nil
                islandSize = island.size
            }
            expanded = value
        case let .drawer(id):
            return try await drawerImage(id, request: request, renderBudget: renderBudget)
        }
        var seen: Set<String> = []
        let components = islandSize == nil ? nil : config.island?.components
        let order = names.filter { seen.insert($0).inserted }
        let inputs = try order.filter { !request.hasSample(of: $0) }.map { name in
            guard let value = input(name, config: config, components: components) else {
                throw ShellScriptFailure(kind: .compile, message: "\(ShellBarLayout.title(of: name)) is not installed.")
            }
            return value
        }
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: inputs, values: ShellSettingsPreviewSamples.values(
                style: request.style, islandSize: islandSize, dark: request.dark, scale: request.scale,
                surface: islandData
            ), settings: config.widgetSettings, expanded: expanded, renderBudget: renderBudget
        )
        let paletteDark = request.dark || (islandSize == nil && request.style.solidBlack)
        let images = try await ShellSettingsPreviewRaster.render(
            trees, theme: config.theme, dark: paletteDark, scale: request.scale, limit: islandSize
        )
        try Task.checkCancellation()
        if let image = images.first, islandSize != nil { return image.image }
        return try await barImage(arrange(images, with: request.samples, in: order), request: request)
    }

    static func arrange(
        _ images: [ShellSettingsPreviewRaster.Image], with samples: [Sample], in order: [String]
    ) -> [ShellSettingsPreviewRaster.Image] {
        guard !samples.isEmpty else { return images }
        return order.compactMap { name in
            images.first { $0.name == name } ?? samples.first { $0.name == name }.map {
                ShellSettingsPreviewRaster.Image(name: $0.name, image: $0.image, size: $0.size)
            }
        }
    }

    static func input(
        _ name: String, config: ShellConfig, components: [ShellComponentInstance]? = nil
    ) -> ShellWidgetSourceLoader.Input? {
        guard let source = config.resolvedWidget(name) else { return nil }
        return ShellWidgetSourceLoader.Input(
            name: name, shellDirectory: config.directories.first ?? source.deletingLastPathComponent(),
            sourceURL: source, directories: config.directories, profile: config.profile, components: components,
            settings: config.widgetSettings[name]
        )
    }
}
