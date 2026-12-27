// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct DesktopThemeSystemColorSettings: Codable, Equatable {
    enum IconStyle: String, Codable, CaseIterable { case tinted, untinted }

    var accent = false
    var highlight = false
    var icons = false
    var iconStyle: IconStyle = .tinted

    var managedIconStyle: IconStyle? {
        get { icons ? iconStyle : nil }
        set {
            icons = newValue != nil
            if let newValue { iconStyle = newValue }
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        accent = try values.decodeIfPresent(Bool.self, forKey: .accent) ?? false
        highlight = try values.decodeIfPresent(Bool.self, forKey: .highlight) ?? false
        icons = try values.decodeIfPresent(Bool.self, forKey: .icons) ?? false
        iconStyle = try values.decodeIfPresent(IconStyle.self, forKey: .iconStyle) ?? .tinted
    }
}

@MainActor @Observable
final class DesktopThemeSystemColors {
    enum Control: CaseIterable { case accent, highlight, icons }
    enum Status: Equatable { case applied, failed(String) }
    enum Request: Equatable {
        case accent(AppThemeColor)
        case highlight(AppThemeColor)
        case icons(AppThemeColor?)
    }

    typealias Apply = @MainActor (Request, LauncherExpiry) async -> Status

    private(set) var results: [Control: Status] = [:]
    @ObservationIgnored private var requested: [Control: Request] = [:]
    @ObservationIgnored private var attempted: [Control: Request] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var active: (control: Control, expiry: LauncherExpiry)?
    @ObservationIgnored private let apply: Apply

    init(apply: @escaping Apply = DesktopThemeMacAppearance.apply) {
        self.apply = apply
    }

    func update(settings: DesktopThemeSystemColorSettings, accent: AppThemeColor?, highlight: AppThemeColor?) {
        var next: [Control: Request] = [:]
        if settings.accent, let accent { next[.accent] = .accent(accent) }
        if settings.highlight, let highlight { next[.highlight] = .highlight(highlight) }
        switch settings.managedIconStyle {
        case .tinted:
            if let accent { next[.icons] = .icons(accent) }
        case .untinted: next[.icons] = .icons(nil)
        case nil: break
        }
        guard requested != next else { return }
        requested = next
        if let active, next[active.control] == nil { cancelActive() }
        attempted = attempted.filter { next[$0.key] != nil }
        results = results.filter { next[$0.key] != nil && next[$0.key] == attempted[$0.key] }
        guard worker == nil, !next.isEmpty else { return }
        worker = Task { await applyPending() }
    }

    func stop() {
        requested.removeAll()
        attempted.removeAll()
        results.removeAll()
        cancelActive()
    }

    func flush() async {
        await worker?.value
    }

    private func cancelActive() {
        active?.expiry.fire()
        active = nil
    }

    // Serialize platform calls so a delayed Automation prompt cannot apply an older theme last.
    private func applyPending() async {
        defer { worker = nil }
        while let control = Control.allCases.first(where: { requested[$0] != nil && requested[$0] != attempted[$0] }),
              let request = requested[control]
        {
            let expiry = LauncherExpiry()
            active = (control, expiry)
            let result = await apply(request, expiry)
            guard active != nil else { continue }
            active = nil
            if requested[control] != nil { attempted[control] = request }
            if requested[control] == request { results[control] = result }
        }
    }
}

extension WMController {
    func updateDesktopThemeSystemColors(theme: ShellTheme?, isDark: Bool) {
        let options = settings.appTheming.values.systemColors
        guard options.accent || options.highlight || options.icons else {
            desktopThemeSystemColors.stop()
            return
        }
        let colors = theme.map { AppThemePalette(theme: $0).scheme(dark: isDark).roles }
        desktopThemeSystemColors.update(
            settings: options,
            accent: colors?[.accent],
            highlight: colors?[.accentContainer]
        )
    }

    func updateDesktopThemeQuake(theme: ShellTheme?) {
        let palette = theme
            .map { AppThemePalette(theme: $0, terminalColors: settings.appTheming.values.terminalColors) }
        quakeTerminalController.ghosttyRuntime.setDesktopPalette(palette, for: quakeTerminalController)
    }
}
