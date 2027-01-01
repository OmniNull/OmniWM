// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC

extension ShellSettingsPreview {
    static let widgetScale: CGFloat = 2

    @MainActor
    static func widgetImage(
        _ name: String, popout: Bool, request: Request
    ) async throws -> (picture: ShellSettingsPreviewRaster.Image?, problems: [String]) {
        let config = request.config
        guard let source = config.resolvedWidget(name, includingUnplacedBarComponents: true) else {
            throw try missingWidget(name, in: config)
        }
        let input = config.sourceInput(
            of: source, name: name, settings: config.widgetSettings[name],
            in: config.directories.first ?? source.deletingLastPathComponent()
        )
        let island = input.isIslandRoot ? config.island : nil
        let display = island.flatMap { $0.sizing == .display ? islandData(for: request, config: $0) : nil }
        let islandSize = display?.size ?? island?.size
        let trees = try await ShellSettingsPreviewRenderer.shared.render(
            inputs: [input], values: ShellSettingsPreviewSamples.values(
                style: request.style, islandSize: islandSize, dark: request.dark, scale: request.scale, surface: display
            ), settings: config.widgetSettings, expanded: nil, popout: popout
        )
        guard let tree = trees.first else {
            throw ShellScriptFailure(kind: .runtime, message: "The widget \"\(name)\" has no popout.")
        }
        let onIsland = island != nil && !popout
        let onBlackBar = request.style.solidBlack && island == nil && !popout
        var problems = tree.problems
        let images = try await ShellSettingsPreviewRaster.render(
            trees, theme: config.theme, dark: request.dark || onBlackBar, scale: request.scale,
            limit: onIsland ? islandSize : nil, rootMaterial: onIsland,
            onMissingPicture: { if !problems.contains($0.message) { problems.append($0.message) } }
        )
        return (images.first, problems)
    }

    private static func missingWidget(_ name: String, in config: ShellConfig) throws -> ShellScriptFailure {
        let base = ShellSlotID.base(name)
        guard config.file("widgets/\(base)/\(ShellComponentCatalog.manifestName)") != nil else {
            return ShellScriptFailure(
                kind: .runtime, message: "There is no widget named \"\(name)\" in the style \"\(config.profile)\"."
            )
        }
        _ = try ShellComponentCatalog.load(base, directories: config.directories)
        return ShellScriptFailure(
            kind: .runtime, message: "The component \"\(name)\" has no bar view, so only an island can show it."
        )
    }
}

extension ShellSettingsPreviewRenderer {
    func save(_ image: CGImage, to file: URL) throws {
        let folder = file.deletingLastPathComponent().path
        guard FileManager.default.fileExists(atPath: folder) else {
            throw ShellScriptFailure(kind: .runtime, message: "The folder \(folder) does not exist.")
        }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw ShellScriptFailure(kind: .memory, message: "The picture could not be created.")
        }
        try data.write(to: file, options: .atomic)
    }
}

extension WMController {
    func renderShellWidget(_ widget: String, popout: Bool, to file: URL) async throws -> IPCShellRenderResult {
        guard ShellSlotID.isValid(widget) else {
            throw ShellScriptFailure(kind: .runtime, message: "\"\(widget)\" is not the name of a widget.")
        }
        let configuration = workspaceBarManager.shellConfiguration
        try await configuration.installDefaults()
        let loaded = try await configuration.persistence().perform {
            try ShellConfigurationInputs.loadSelectedStyle(in: $0)
        }
        let drawn = try await ShellSettingsPreview.widgetImage(widget, popout: popout, request: .init(
            config: loaded.config, surface: .bar,
            style: ShellSettingsPreview.style(settings: settings.workspaceBar, config: loaded.config),
            scale: ShellSettingsPreview.widgetScale, dark: Self.effectiveAppearanceUsesDarkAqua,
            fullWidth: false, sourceGeneration: 0
        ))
        let problems = loaded.problems + drawn.problems
        guard let picture = drawn.picture else {
            return IPCShellRenderResult(
                error: "The widget \"\(widget)\" draws nothing with the sample values.", problems: problems
            )
        }
        try await ShellSettingsPreviewRenderer.shared.save(picture.image, to: file)
        return IPCShellRenderResult(
            points: IPCSize(width: picture.size.width, height: picture.size.height),
            pixels: IPCSize(width: Double(picture.image.width), height: Double(picture.image.height)),
            problems: problems
        )
    }
}
