// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct DesktopThemeWallpaperPicker: View {
    let editor: ShellDesktopEditor
    let config: ShellConfig
    @State private var isPresented = false

    var body: some View {
        Button("Wallpapers…") { isPresented = true }
            .popover(isPresented: $isPresented) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(ShellStyleText.paletteTitle(config.themeName)).font(.headline)
                    HStack(spacing: 12) {
                        preview(dark: false)
                        preview(dark: true)
                    }
                    Button("Choose One Image for Both…") { choose(["light", "dark"]) }
                }
                .padding()
            }
    }

    private func preview(dark: Bool) -> some View {
        let url = config.themeWallpapers.url(isDark: dark)
        let keys = [dark ? "dark" : "light"]
        return VStack(alignment: .leading, spacing: 5) {
            Text(dark ? String(localized: "Dark") : String(localized: "Light")).font(.subheadline)
            Group {
                if let url, let thumbnail = DesktopWallpaperThumbnail.load(url, pixelSize: 350) {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .frame(width: 166, height: 94)
            .background(.quaternary).clipShape(.rect(cornerRadius: 6))
            if let artist = config.themeWallpapers.artist(isDark: dark) {
                Label(artist, systemImage: "photo")
                    .accessibilityLabel(Text("Wallpaper by \(artist)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 166, alignment: .leading)
            }
            HStack {
                Button("Choose…") { choose(keys) }
                if config.wallpaperOverrides[config.themeName]?.url(isDark: dark) != nil {
                    Button("Reset") { save(nil, keys: keys) }
                }
            }
        }
    }

    private func choose(_ keys: [String]) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(url, keys: keys)
    }

    private func save(_ url: URL?, keys: [String]) {
        let prefix = ShellProfiles.key("themeWallpapers", of: config.profile) + [config.themeName]
        let entries = keys.map { (prefix + [$0], url.map { SettingsLuauValue.string($0.path) }) }
        editor.perform { [configuration = editor.configuration] in
            _ = try await configuration.editFile(refreshMetadata: false, scansSources: false) {
                try ShellProfiles.setNodes(entries, in: $0)
            }
        }
    }
}

enum DesktopWallpaperThumbnail {
    static func load(_ url: URL, pixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary)
    }
}
