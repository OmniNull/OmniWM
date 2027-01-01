// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityBarPicture: Equatable {
    let image: CGImage
    let size: CGSize
    let isVertical: Bool
    var takesWidgets = true

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.image === rhs.image && lhs.size == rhs.size && lhs.isVertical == rhs.isVertical
            && lhs.takesWidgets == rhs.takesWidgets
    }
}

extension CommunityStore {
    struct Surroundings: Equatable {
        let isDark: Bool
        let scale: CGFloat
    }

    private struct Base {
        let config: ShellConfig
        let generation: UInt64
        let isLocal: Bool
    }

    func picture(of draft: CommunityDraft, in place: Surroundings) async throws -> CommunityBarPicture? {
        let base = try await base(for: draft.style.flatMap(catalog.listing))
        var config = base.config
        let widgets = config.takesWidgets ? draft.widgets.compactMap(catalog.listing) : []
        var samples: [ShellSettingsPreview.Sample] = []
        for widget in widgets where !(base.isLocal && catalog.hasCopy(of: widget)) {
            if let sample = try await sample(of: widget, on: config, in: place) { samples.append(sample) }
        }
        config.trailing.insert(contentsOf: widgets.map(\.name), at: 0)
        guard !config.hasEmptyLanes || !config.takesWidgets else { return nil }
        var picture = try await picture(
            of: config, generation: base.generation, samples: samples, highlighted: Set(widgets.map(\.name)), in: place
        )
        picture.takesWidgets = config.takesWidgets
        return picture
    }

    func takesWidgets(_ style: CommunityListing?) async -> Bool {
        guard let config = try? await base(for: style).config else { return true }
        return config.takesWidgets
    }

    private func base(for style: CommunityListing?) async throws -> Base {
        let configuration = catalog.configuration
        if let style, !catalog.hasCopy(of: style), case let .style(offer) = style {
            if !trial.has(offer) { fetching = style.title }
            defer { if fetching == style.title { fetching = nil } }
            return try await Base(config: trial.config(for: offer), generation: 0, isLocal: false)
        }
        let config = try await configuration.previewConfig(profile: style?.name ?? configuration.config.profile)
        return Base(config: config, generation: configuration.sourceGeneration, isLocal: true)
    }

    private func picture(
        of config: ShellConfig, generation: UInt64, samples: [ShellSettingsPreview.Sample], highlighted: Set<String>,
        in place: Surroundings
    ) async throws -> CommunityBarPicture {
        let settings = desktop.settings.workspaceBar
        let style = ShellSettingsPreview.style(settings: settings, config: config)
        let request = ShellSettingsPreview.Request(
            config: config, surface: !config.takesWidgets && config.island != nil ? .island(expanded: false) : .bar,
            style: style,
            scale: place.scale, dark: place.isDark,
            fullWidth: config.barOverride?.settings.fullWidth ?? settings.fullWidth, sourceGeneration: generation,
            samples: samples, highlighted: highlighted
        )
        let image = try await ShellSettingsPreview.cachedImage(for: request)
        let size = CGSize(width: CGFloat(image.width) / place.scale, height: CGFloat(image.height) / place.scale)
        guard request.surface != .bar else {
            return CommunityBarPicture(image: image, size: size, isVertical: style.vertical)
        }
        let top = CGSize(width: size.width, height: min(size.height, CommunityDraftBar.thickness))
        guard let strip = image.cropping(to: CGRect(
            origin: .zero, size: CGSize(width: image.width, height: Int(top.height * place.scale))
        )) else { return CommunityBarPicture(image: image, size: size, isVertical: false) }
        return CommunityBarPicture(image: strip, size: top, isVertical: false)
    }

    private func sample(
        of widget: CommunityListing, on config: ShellConfig, in place: Surroundings
    ) async throws -> ShellSettingsPreview.Sample? {
        if catalog.hasCopy(of: widget), let real = try await realWidget(widget, in: place) { return real }
        let style = ShellSettingsPreview.style(settings: desktop.settings.workspaceBar, config: config)
        let isDark = place.isDark || style.solidBlack
        let renderer = ImageRenderer(content: CommunitySample(
            symbol: CommunityLook(for: widget, in: catalog).symbol, isCompact: style.vertical,
            ink: Color(nsColor: config.theme.resolvedColor(.foreground, dark: isDark))
        ).environment(\.colorScheme, isDark ? .dark : .light))
        renderer.scale = place.scale
        guard let image = renderer.cgImage else { return nil }
        return .init(name: widget.name, image: image, size: CGSize(
            width: CGFloat(image.width) / place.scale, height: CGFloat(image.height) / place.scale
        ))
    }

    private func realWidget(
        _ widget: CommunityListing, in place: Surroundings
    ) async throws -> ShellSettingsPreview.Sample? {
        let configuration = catalog.configuration
        let config = try await configuration.previewConfig(profile: configuration.config.profile)
        let settings = desktop.settings.workspaceBar
        let drawn = try? await ShellSettingsPreview.widgetImage(widget.name, popout: false, request: .init(
            config: config, surface: .bar, style: ShellSettingsPreview.style(settings: settings, config: config),
            scale: place.scale, dark: place.isDark, fullWidth: false, sourceGeneration: configuration.sourceGeneration
        ))
        return drawn?.picture.map { .init(name: widget.name, image: $0.image, size: $0.size) }
    }
}

extension ShellConfig {
    fileprivate var hasEmptyLanes: Bool {
        leading.isEmpty && center.isEmpty && trailing.isEmpty
    }

    fileprivate var takesWidgets: Bool {
        !hasEmptyLanes || island?.sizing != .display
    }
}

struct CommunitySample: View {
    let symbol: String
    let isCompact: Bool
    let ink: Color

    var body: some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
            .fixedSize()
            .padding(.horizontal, isCompact ? 0 : 9)
            .frame(height: 28)
    }
}
