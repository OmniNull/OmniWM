// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct WelcomeThemes: View {
    let controller: WMController
    @State private var name = "My Appearance"
    @State private var selected = ""
    @State private var currentWallpaper: URL?
    @State private var choices: [DesktopThemeChoice] = []
    @Binding var busy: Bool
    @State private var savedName: String?
    @State private var savedAppearance: SavedDesktopAppearance?
    @State private var themeToConfirm: String?
    @FocusState private var themeNameFocused: Bool
    @State private var message: String?
    @State private var failed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let galleryTint = Color(red: 0.63, green: 0.33, blue: 0.22)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            saveAppearance
            if let index = choices.firstIndex(where: { $0.id == selected }) {
                gallery(choice: choices[index], index: index)
            }
            if let message {
                Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(busy)
        .onAppear(perform: refreshChoices)
        .onReceive(NotificationCenter.default.publisher(for: .shellConfigDidChange)) { _ in refreshChoices() }
        .alert(
            "Apply theme without saving?",
            isPresented: Binding(get: { themeToConfirm != nil }, set: { if !$0 { themeToConfirm = nil } }),
            presenting: themeToConfirm
        ) { theme in
            Button("Save First", role: .cancel) { themeNameFocused = true }
                .keyboardShortcut(.defaultAction)
            Button("Apply Anyway", role: .destructive) { apply(theme) }
        } message: { theme in
            Text(
                "Applying \(ShellStyleText.paletteTitle(theme)) can change your colors and wallpaper. Save your current appearance first if you want to switch back to it."
            )
        }
    }

    private var saveAppearance: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bookmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(galleryTint)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Save Your Current Appearance").font(.headline)
                    Text("Keep a copy of your colors and wallpaper before switching.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                TextField("Theme name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($themeNameFocused)
                Button("Save Theme", action: save)
                    .buttonStyle(.bordered)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let savedName {
                Label("Saved as \(ShellStyleText.paletteTitle(savedName))", systemImage: "checkmark.circle")
                    .font(.callout)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 12))
    }

    private func gallery(choice: DesktopThemeChoice, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Desktop Themes").font(.headline)
                Spacer()
                Button {
                    moveSelection(by: -1)
                } label: {
                    Image(systemName: "chevron.left").frame(width: 23, height: 16)
                }
                .accessibilityLabel("Previous theme")
                .disabled(index == 0)
                Button {
                    moveSelection(by: 1)
                } label: {
                    Image(systemName: "chevron.right").frame(width: 23, height: 16)
                }
                .accessibilityLabel("Next theme")
                .disabled(index == choices.count - 1)
            }
            .buttonStyle(.bordered)
            themePreview(choice)
            themeStrip
            HStack {
                Spacer(minLength: 0)
                Button("Apply Theme") { requestApply(choice.id) }
                    .buttonStyle(.borderedProminent)
                    .tint(galleryTint)
                    .disabled(choice.isSelected)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func themePreview(_ choice: DesktopThemeChoice) -> some View {
        let image = wallpaper(for: choice)
        let swatches = choice.swatches.compactMap { NSColor(shellHex: $0).map(Color.init(nsColor:)) }
        return WelcomeWallpaperPreview(url: image, swatches: swatches, pixelSize: 1440)
            .frame(height: 216)
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(choice.title).font(.system(size: 26, weight: .semibold))
                                .lineLimit(1)
                            if choice.isSelected {
                                Label("Current", systemImage: "checkmark")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        if let artist = choice.wallpaperArtist {
                            Text("Wallpaper by \(artist)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(.white)

                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        ForEach(swatches.indices, id: \.self) { index in
                            Circle()
                                .fill(swatches[index])
                                .frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(.white.opacity(0.6)))
                        }
                    }
                    .padding(.bottom, 3)
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.top, 32)
                .padding(.bottom, 13)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.89)], startPoint: .top, endPoint: .bottom)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
    }

    private var themeStrip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 7) {
                    ForEach(choices, id: \.id) { choice in
                        themeCard(choice)
                            .id(choice.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityLabel("Theme previews")
            .onChange(of: selected, initial: true) { _, next in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    reader.scrollTo(next, anchor: .center)
                }
            }
        }
    }

    private func themeCard(_ choice: DesktopThemeChoice) -> some View {
        let isPreviewed = choice.id == selected
        let swatches = choice.swatches.compactMap { NSColor(shellHex: $0).map(Color.init(nsColor:)) }
        return Button {
            selected = choice.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                WelcomeWallpaperPreview(url: wallpaper(for: choice), swatches: swatches, pixelSize: 260)
                    .frame(height: 54)
                    .clipShape(.rect(cornerRadius: 5))
                    .overlay(alignment: .topTrailing) {
                        if choice.isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.white, .black.opacity(0.65))
                                .padding(4)
                        }
                    }
                Text(choice.title)
                    .font(.caption.weight(isPreviewed ? .semibold : .regular))
                    .lineLimit(1)
            }
            .frame(width: 99, alignment: .leading)
            .padding(5)
            .background(
                isPreviewed ? galleryTint.opacity(0.12) : Color.secondary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(isPreviewed ? galleryTint : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityValue(choice.isSelected ? "Current theme" : "")
        .accessibilityAddTraits(isPreviewed ? [.isSelected] : [])
    }

    private func moveSelection(by offset: Int) {
        guard let index = choices.firstIndex(where: { $0.id == selected }),
              choices.indices.contains(index + offset) else { return }
        selected = choices[index + offset].id
    }

    private func wallpaper(for choice: DesktopThemeChoice) -> URL? {
        choice.wallpaper ?? (ShellConfig.isDesktopPalette(choice.id) && !choice.isSelected ? nil : currentWallpaper)
    }

    private func refreshChoices() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        currentWallpaper = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        let available = controller.desktopThemeChoices()
        let featured = ["winter", savedName].compactMap { $0 }
        choices = featured.compactMap { name in available.first(where: { $0.id == name }) }
            + available.filter { !featured.contains($0.id) && ShellConfig.isDesktopPalette($0.id) }
            + available.filter { !ShellConfig.isDesktopPalette($0.id) }
        if !choices.contains(where: { $0.id == selected }) {
            selected = choices.first(where: { $0.isSelected && ShellConfig.isDesktopPalette($0.id) })?.id
                ?? choices.first?.id ?? ""
        }
    }

    private func currentAppearance() -> SavedDesktopAppearance {
        let bar = controller.workspaceBarManager
        let config = bar.commandPaletteConfig
        let screen = NSScreen.main ?? NSScreen.screens.first
        let currentWallpaper = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        return SavedDesktopAppearance(
            theme: bar.appTheme(),
            wallpapers: config.desktopThemeName == config.themeName ? config.themeWallpapers : .init(),
            currentWallpaper: currentWallpaper
        )
    }

    private func save() {
        let snapshot = currentAppearance()
        let title = name
        let shell = controller.workspaceBarManager.shellConfiguration
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                savedName = try await shell.edit(refreshMetadata: false) { directory in
                    (true, try snapshot.save(named: title, in: directory))
                }
                savedAppearance = snapshot
                refreshChoices()
            } catch {
                failed = true
                message = error.localizedDescription
            }
        }
    }

    private func requestApply(_ selection: String) {
        if let savedAppearance, savedAppearance == currentAppearance() {
            apply(selection)
        } else {
            themeToConfirm = selection
        }
    }

    private func apply(_ selection: String) {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            await controller.desktopThemes.apply(selection, controller: controller).value
            refreshChoices()
            if choices.contains(where: { $0.id == selection && $0.isSelected }) {
                failed = false
                message = "Applied \(ShellStyleText.paletteTitle(selection))"
            }
        }
    }
}

private struct WelcomeWallpaperPreview: View {
    let url: URL?
    let swatches: [Color]
    let pixelSize: Int
    @State private var loadedURL: URL?
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: swatches.isEmpty ? [.gray, .black] : swatches,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if loadedURL == url, let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            .clipped()
        }
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else { return }
            let preview = await WelcomeWallpaperPreviews.shared.image(at: url, pixelSize: pixelSize)
            guard !Task.isCancelled else { return }
            image = preview
            loadedURL = url
        }
    }
}

private actor WelcomeWallpaperPreviews {
    static let shared = WelcomeWallpaperPreviews()
    private let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    func image(at url: URL, pixelSize: Int) -> CGImage? {
        guard !Task.isCancelled, url.isFileURL else { return nil }
        let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let key = "\(url.absoluteString)|\(pixelSize)|\(modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = DesktopWallpaperThumbnail.load(url, pixelSize: pixelSize) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}
