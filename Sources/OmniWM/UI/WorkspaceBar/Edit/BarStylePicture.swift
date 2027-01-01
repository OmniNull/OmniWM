// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarStylePicture: View {
    private static let zoom: CGFloat = 0.8
    private static let islandZoom: CGFloat = 0.5

    let desktop: ShellDesktopEditor
    let style: String
    var size = CGSize(width: 176, height: 92)
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var bar: CGImage?
    @State private var island: CGImage?
    @State private var problem: String?

    private struct Key: Equatable {
        let revision: UInt64
        let isDark: Bool
        let scale: CGFloat
    }

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        Canvas { context, size in
            context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
        }
        .overlay(alignment: .topLeading) {
            if let bar { Image(decorative: bar, scale: displayScale / Self.zoom).fixedSize().padding(.top, 10) }
        }
        .overlay(alignment: .top) {
            if let island {
                Image(decorative: island, scale: displayScale / Self.islandZoom).fixedSize().padding(.top, 48)
            }
        }
        .overlay {
            if let problem { Image(systemName: "exclamationmark.triangle").foregroundStyle(.yellow).help(problem) }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: Key(revision: desktop.configuration.revision, isDark: colorScheme == .dark, scale: displayScale)) {
            do {
                try await draw()
                problem = nil
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                problem = (error as? ShellScriptFailure)?.message ?? error.localizedDescription
            }
        }
    }

    private func draw() async throws {
        let config = try await desktop.configuration.previewConfig(profile: style)
        let usual = try await desktop.configuration.previewConfig(profile: ShellDefaults.profile)
        if !(config.leading + config.center + config.trailing).isEmpty {
            bar = try await ShellSettingsPreview.cachedImage(
                for: request(.bar, config: config), slot: .init(id: "style-bar-" + style, priority: .thumbnail)
            )
        }
        guard let own = config.island, own != usual.island else { return }
        if own.sizing == .display {
            let surface = try await ShellSettingsPreview.render(request(.island(expanded: false), config: config))
            bar = surface.corner(CGSize(
                width: size.width * displayScale / Self.zoom, height: size.height * displayScale / Self.zoom
            ))
        } else {
            island = try await ShellSettingsPreview.cachedImage(
                for: request(.island(expanded: false), config: config),
                slot: .init(id: "style-island-" + style, priority: .thumbnail)
            )
        }
    }

    private func request(_ surface: ShellSettingsPreview.Surface, config: ShellConfig) -> ShellSettingsPreview.Request {
        let settings = desktop.settings.workspaceBar
        return ShellSettingsPreview.Request(
            config: config, surface: surface, style: ShellSettingsPreview.style(settings: settings, config: config),
            scale: displayScale, dark: colorScheme == .dark,
            fullWidth: config.barOverride?.settings.fullWidth ?? settings.fullWidth,
            sourceGeneration: desktop.configuration.sourceGeneration
        )
    }
}

extension CGImage {
    fileprivate func corner(_ size: CGSize) -> CGImage? {
        let frame = CGRect(origin: .zero, size: size).integral
        guard let part = cropping(to: frame), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: part.width,
                  height: part.height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        return context.makeImage()
    }
}
