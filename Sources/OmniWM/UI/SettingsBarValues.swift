// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlKey {
    static let barDisplayKeys: Set<Self> = [
        .barOn, .barPosition, .barFullWidth, .barOverDock, .barThickness, .barReserve, .barLevel, .barOffsetX,
        .barOffsetY, .barNotch, .barNotchZone, .barNotchFill, .barAutoHide, .barBackground, .barOpacity,
        .barItemBoxes, .barHighlights, .barOtherIcons, .barLabels, .barHideEmpty, .barFloating, .barGroupApps
    ]
}

enum SettingsBarBackground: String, CaseIterable {
    case style = "From the style"
    case none = "None"
    case black = "Black"
}

private struct BarStyleValue<Value: Codable & Equatable & Sendable> {
    let key: String
    let shared: (WorkspaceBarSettings) -> Value
    let resolved: (ResolvedBarSettings) -> Value
    let own: WritableKeyPath<MonitorBarSettings, Value?> & Sendable

    init(
        _ key: String, _ shared: @escaping (WorkspaceBarSettings) -> Value,
        _ resolved: @escaping (ResolvedBarSettings) -> Value,
        _ own: WritableKeyPath<MonitorBarSettings, Value?> & Sendable
    ) {
        self.key = key
        self.shared = shared
        self.resolved = resolved
        self.own = own
    }

    @MainActor
    func override(on monitor: Monitor, in desktop: ShellDesktopEditor) -> Value? {
        if let value = desktop.pending(desktop.displayTarget(monitor, key: key), as: Value?.self) { return value }
        return desktop.monitorSettings(for: monitor)[keyPath: own]
    }
}

private struct BarBackgroundOverride: Equatable {
    let clear: Bool?
    let black: Bool?
}

extension SettingsControlContext {
    private var desktop: ShellDesktopEditor {
        controller.workspaceBarManager.desktopEditor(for: controller)
    }

    private func field<Value>(_ item: BarStyleValue<Value>) -> SettingsField<Value> {
        let desktop = desktop
        guard let target else {
            let read = {
                desktop.pending(desktop.barTarget(item.key), as: Value.self)
                    ?? desktop.barOverride?.settings[keyPath: item.own] ?? item.shared(desktop.barSettings)
            }
            return written(item.key, read: read)
        }
        guard let monitor = target.monitor else {
            let value = item.shared(desktop.barSettings)
            return SettingsField(
                read: { value }, isAvailable: false, mark: .init(), write: { _ in },
                capture: { .capture({ 0 }, restore: { _ in }) }
            )
        }
        let read = { item.override(on: monitor, in: desktop) }
        let write: (Value?) -> Void = { value in
            desktop.setDisplay(monitor, key: item.key, value: value) { $0[keyPath: item.own] = $1 }
        }
        let inherited = item.resolved(desktop.inherited(for: monitor))
        let isOwn = read() != nil
        return SettingsField(
            read: { read() ?? inherited }, isOwn: isOwn, mark: .init(), write: { write($0) },
            capture: { desktop.recorded(read) }, reset: isOwn ? { write(nil) } : nil
        )
    }

    private func style<Value: Codable & Equatable & Sendable>(
        _ key: String, _ own: KeyPath<WorkspaceBarProfileOverride, Value?>, _ shared: KeyPath<
            WorkspaceBarSettings,
            Value
        >
    ) -> SettingsField<Value> {
        let desktop = desktop
        return written(key) {
            desktop.pending(desktop.barTarget(key), as: Value.self)
                ?? desktop.barOverride?[keyPath: own] ?? desktop.barSettings[keyPath: shared]
        }
    }

    private func written<Value: Codable & Equatable & Sendable>(
        _ key: String, read: @escaping () -> Value
    ) -> SettingsField<Value> {
        desktop.field(isShared: target != nil, read: read, write: { [desktop] in desktop.set($0, key: key) })
    }
}

extension SettingsControlContext {
    func bar(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .barOn: .toggle(shown)
        case .barPosition:
            .choices(position, WorkspaceBarPosition.allCases) { $0.displayName }
        case .barFullWidth: .toggle(fullWidth)
        case .barOverDock:
            .toggle(field(.init(
                "fullWidthIgnoresDock", \.fullWidthIgnoresDock, \.fullWidthIgnoresDock, \.fullWidthIgnoresDock
            )))
        case .barThickness:
            .number(
                field(.init("height", \.height, \.height, \.height)), .init(range: 20 ... 200, step: 2, unit: "pt"),
                isActive: true
            )
        case .barReserve:
            .toggle(field(.init(
                "reserveLayoutSpace", \.reserveLayoutSpace, \.reserveLayoutSpace, \.reserveLayoutSpace
            )))
        case .barLevel:
            .choices(
                field(.init("windowLevel", \.windowLevel, \.windowLevel, \.windowLevel)),
                WorkspaceBarWindowLevel.allCases
            ) { $0.displayName }
        case .barOffsetX:
            .number(field(.init("xOffset", \.xOffset, \.xOffset, \.xOffset)), Self.offsets, isActive: true)
        case .barOffsetY:
            .number(field(.init("yOffset", \.yOffset, \.yOffset, \.yOffset)), Self.offsets, isActive: true)
        case .barNotch,
             .barNotchZone,
             .barNotchFill: notch(key)
        case .barAutoHide,
             .barEdge,
             .barShowDelay,
             .barHideDelay,
             .barHold,
             .barHoldDelay,
             .barFullScreen: hiding(key)
        case .barBackground,
             .barOpacity,
             .barItemBoxes,
             .barHighlights,
             .barOtherIcons,
             .barAccent,
             .barText: barLook(key)
        default: barItems(key)
        }
    }

    private static let offsets = SettingsNumberRange(range: -500 ... 500, step: 1, unit: "px")

    private var shown: SettingsField<Bool> {
        guard target == nil else { return field(.init("enabled", \.enabled, \.enabled, \.enabled)) }
        return everywhere(
            read: { settings.workspaceBar.enabled }, write: { controller.setWorkspaceBarEnabled($0) },
            field: .init(.workspaceBarEnabled)
        )
    }

    private var position: SettingsField<WorkspaceBarPosition> {
        field(.init("position", \.position, \.position, \.position))
    }

    private var fullWidth: SettingsField<Bool> {
        field(.init("fullWidth", \.fullWidth, \.fullWidth, \.fullWidth))
    }

    private func notch(_ key: SettingsControlKey) -> SettingsControlValue {
        let mode = notchMode
        let isFull = fullWidth.value
        switch key {
        case .barNotch:
            guard !isFull else {
                return .choices(
                    field(.init(
                        "fullWidthNotchMode", \.fullWidthNotchMode, \.fullWidthNotchMode, \.fullWidthNotchMode
                    )),
                    WorkspaceBarFullWidthNotchMode.allCases
                ) { $0.displayName }
            }
            return .choices(mode, WorkspaceBarNotchMode.allCases) { $0.displayName }
        case .barNotchZone:
            return .number(
                field(.init(
                    "notchActiveZoneWidth", \.notchActiveZoneWidth, \.notchActiveZoneWidth, \.notchActiveZoneWidth
                )),
                .init(range: 100 ... 400, step: 10, unit: "px"), isActive: !isFull && mode.value.isSplit
            )
        default:
            return .number(
                field(.init(
                    "fillLeftOfNotchWidth", { $0.fillLeftOfNotchWidth ?? .auto }, { $0.fillLeftOfNotchWidth ?? .auto },
                    \.fillLeftOfNotchWidth
                )).map(get: { $0.points ?? 0 }, set: { $0 = $1 > 0 ? .points($1) : .auto }),
                .init(range: 0 ... 1200, step: 10, unit: "pt"), isActive: !isFull && mode.value == .fillLeftOfNotch
            )
        }
    }

    private func hiding(_ key: SettingsControlKey) -> SettingsControlValue {
        let delays = SettingsNumberRange(range: 0 ... 1000, step: 50, unit: "ms")
        let isHiding = hidesSomewhere
        return switch key {
        case .barAutoHide: .toggle(hides)
        case .barEdge: .toggle(style("edgeReveal", \.edgeReveal, \.edgeReveal))
        case .barShowDelay:
            .number(
                style(
                    "autoHideRevealDelayMilliseconds", \.autoHideRevealDelayMilliseconds,
                    \.autoHideRevealDelayMilliseconds
                ), delays, isActive: isHiding
            )
        case .barHideDelay:
            .number(
                style(
                    "autoHideHideDelayMilliseconds", \.autoHideHideDelayMilliseconds, \.autoHideHideDelayMilliseconds
                ), delays, isActive: isHiding
            )
        case .barHold: .choices(hold, ModifierChord.allCases) { $0.localizedDisplayName }
        case .barHoldDelay:
            .number(
                style("revealHoldMilliseconds", \.revealHoldMilliseconds, \.revealHoldMilliseconds), delays,
                isActive: hold.value != .off
            )
        default:
            .toggle(style("hideInNativeFullscreen", \.hideInNativeFullscreen, \.hideInNativeFullscreen))
        }
    }

    private func barLook(_ key: SettingsControlKey) -> SettingsControlValue {
        let percent = SettingsNumberRange(range: 0 ... 100, step: 5, unit: "%")
        return switch key {
        case .barBackground: .choices(background, SettingsBarBackground.allCases) { $0.rawValue }
        case .barOpacity:
            .number(
                field(.init(
                    "backgroundOpacity", \.backgroundOpacity, \.backgroundOpacity, \.backgroundOpacity
                )).percent(), percent, isActive: background.value == .style
            )
        case .barItemBoxes:
            .toggle(field(.init(
                "showItemBackgrounds", \.showItemBackgrounds, \.showItemBackgrounds, \.showItemBackgrounds
            )))
        case .barHighlights:
            .toggle(field(.init(
                "showAccentHighlights", \.showAccentHighlights, \.showAccentHighlights, \.showAccentHighlights
            )))
        case .barOtherIcons:
            .number(
                field(.init(
                    "inactiveIconOpacity", { $0.inactiveIconOpacity ?? 0.5 }, { $0.inactiveIconOpacity ?? 0.5 },
                    \.inactiveIconOpacity
                )).percent(), percent, isActive: true
            )
        case .barAccent:
            .color(color("accentColor", \.accentColor, theme: .accent))
        default:
            .color(color("textColor", \.textColor, theme: .foreground))
        }
    }

    private var background: SettingsField<SettingsBarBackground> {
        let transparent = BarStyleValue<Bool>(
            "transparentBackground", \.transparentBackground, \.transparentBackground, \.transparentBackground
        )
        let solid = BarStyleValue<Bool>(
            "solidBlackBackground", \.solidBlackBackground, \.solidBlackBackground, \.solidBlackBackground
        )
        let clear = field(transparent), black = field(solid)
        let isOwn = clear.isOwn || black.isOwn
        let read: () -> SettingsBarBackground = { black.read() ? .black : clear.read() ? .none : .style }
        return SettingsField(
            read: read, isOwn: isOwn, isAvailable: clear.isAvailable, mark: .init(),
            write: {
                clear.write($0 == .none)
                black.write($0 == .black)
            },
            capture: { [desktop, monitor = target?.monitor] in
                guard let monitor else { return desktop.recorded(read) }
                return desktop.recorded {
                    BarBackgroundOverride(
                        clear: transparent.override(on: monitor, in: desktop),
                        black: solid.override(on: monitor, in: desktop)
                    )
                }
            },
            reset: isOwn ? {
                clear.reset?()
                black.reset?()
            } : nil
        )
    }

    private func color(
        _ key: String, _ path: KeyPath<WorkspaceBarProfileOverride, SettingsColor?>, theme role: ShellRole
    ) -> SettingsColorValue {
        let desktop = desktop
        let read: () -> SettingsColor? = {
            if let value = desktop.pending(desktop.barTarget(key), as: SettingsColor?.self) { return value }
            return desktop.barOverride?[keyPath: path]
        }
        let fallback = SettingsColor(red: 1, green: 1, blue: 1, alpha: 1)
        let config = desktop.snapshot?.config ?? desktop.configuration.config
        return SettingsColorValue(
            field: desktop.field(isShared: target != nil, read: read, write: { desktop.set($0, key: key) }),
            inherited: SettingsColor(nsColor: config.theme.resolvedColor(role, dark: isForDark), preservesAlpha: false)
                ?? fallback,
            source: "From the style"
        )
    }

    private func barItems(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .barLabels: .toggle(field(.init("showLabels", \.showLabels, \.showLabels, \.showLabels)))
        case .barHideEmpty:
            .toggle(field(.init(
                "hideEmptyWorkspaces", \.hideEmptyWorkspaces, \.hideEmptyWorkspaces, \.hideEmptyWorkspaces
            )))
        case .barFloating:
            .toggle(field(.init(
                "showFloatingWindows", \.showFloatingWindows, \.showFloatingWindows, \.showFloatingWindows
            )))
        case .barGroupApps:
            .toggle(field(.init(
                "deduplicateAppIcons", \.deduplicateAppIcons, \.deduplicateAppIcons, \.deduplicateAppIcons
            )))
        case .barPreviews: .toggle(style("hoverPreviewsEnabled", \.hoverPreviewsEnabled, \.hoverPreviewsEnabled))
        case .barBadges:
            .choices(badges, [.off, .dot, .text]) { mode in
                switch mode {
                case .off: "Off"
                case .dot: "Dot"
                case .text: "Text"
                }
            }
        case .barBadgeTime:
            .number(
                style(
                    "notificationBadgeRefreshIntervalSeconds", \.notificationBadgeRefreshIntervalSeconds,
                    \.notificationBadgeRefreshIntervalSeconds
                ), .init(range: 1 ... 60, step: 1, unit: "s"), isActive: badges.value != .off
            )
        case .barStats:
            .toggle(desktop.field(
                isShared: target != nil, read: { [desktop] in desktop.showsStatsButton },
                write: desktop.showStatsButton
            ))
        case .islandOn:
            .toggle(everywhere(
                read: { settings.island.enabled }, write: { desktop.setIslandEnabled($0) },
                field: .init(.islandEnabled)
            ))
        default: .nothing
        }
    }
}

extension SettingsControlContext {
    func isRelevantForBar(_ key: SettingsControlKey) -> Bool {
        switch key {
        case .barOverDock: fullWidth.value && [.belowMenuBar, .bottom].contains(position.value)
        case .barNotchZone: !fullWidth.value && notchMode.value.isSplit
        case .barNotchFill: !fullWidth.value && notchMode.value == .fillLeftOfNotch
        case .barEdge,
             .barShowDelay,
             .barHideDelay: hidesSomewhere
        case .barHoldDelay: hold.value != .off
        case .barOpacity: background.value == .style
        case .barBadgeTime: badges.value != .off
        default: true
        }
    }

    private var notchMode: SettingsField<WorkspaceBarNotchMode> {
        field(.init("notchMode", \.notchMode, \.notchMode, \.notchMode))
    }

    private var hides: SettingsField<Bool> {
        field(.init("autoHide", \.autoHide, \.autoHide, \.autoHide))
    }

    private var hidesSomewhere: Bool {
        hides.value || desktop.barSettings.monitorOverrides.contains { $0.autoHide == true }
            || desktop.barOverride?.monitorOverrides.contains { $0.autoHide == true } == true
    }

    private var hold: SettingsField<ModifierChord> {
        style("revealModifier", \.revealModifier, \.revealModifier)
    }

    private var badges: SettingsField<WorkspaceBarNotificationBadgeMode> {
        style("notificationBadges", \.notificationBadges, \.notificationBadges)
    }
}
