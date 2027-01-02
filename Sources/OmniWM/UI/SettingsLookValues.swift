// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation
import SwiftUI

struct SettingsColorValue {
    let field: SettingsField<SettingsColor?>
    let inherited: SettingsColor
    var source: String?

    @MainActor var shown: SettingsColor {
        field.value ?? inherited
    }
}

extension SettingsControlContext {
    func movement(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .animations: .toggle(animations)
        case .feel: .choices(feel, MotionFeel.allCases) { $0.rawValue.capitalized }
        case .speed:
            .number(everywhere(
                read: { controller.motionPolicy.animationSpeed }, write: { controller.setAnimationSpeed($0) },
                field: .init(.generalAnimationSpeed)
            ), SettingsNumberRange(range: AnimationSpeed.range, step: 0.25, unit: "×"), isActive: true)
        case .slidePictures:
            .toggle(everywhere(settings.niri, \.picturesWhileSliding, field: .init(.niriPicturesWhileSliding)))
        case .slideWorkspaces:
            .toggle(everywhere(settings, \.slideWorkspaceSwitches, field: .init(.generalSlideWorkspaceSwitches)))
        case .slideDirection:
            .choices(
                everywhere(settings, \.workspaceSlideDirection, field: .init(.generalWorkspaceSlideDirection)),
                WorkspaceSlideDirection.allCases
            ) { $0.label }
        case .tabRails:
            .choices(everywhere(
                read: { settings.tabRailMode }, write: { controller.setTabRailMode($0) },
                field: .init(.appearanceTabRailMode)
            ), [TabRailMode.reserved, .overlay, .hidden]) { $0.label }
        case .tabRailPosition:
            .choices(everywhere(
                read: { settings.tabRailPosition }, write: { controller.setTabRailPosition($0) },
                field: .init(.appearanceTabRailPosition)
            ), [TabRailPosition.left, .top]) { $0 == .left ? "Left" : "On top" }
        case .tabRailIcons:
            .toggle(everywhere(
                read: { settings.tabRailAppIcons }, write: { controller.setTabRailAppIcons($0) },
                field: .init(.appearanceTabRailAppIcons)
            ))
        default: .nothing
        }
    }

    private static let borderFadeTimes = SettingsNumberRange(
        range: FocusBorderFadeDuration.range.lowerBound * 1000 ... FocusBorderFadeDuration.range.upperBound * 1000,
        step: 10, unit: "ms"
    )

    private var borderFadeTime: SettingsField<Double> {
        everywhere(
            settings.workspaces, \.focusBorderFadeInDuration, field: .init(.generalFocusBorderFadeInDuration)
        ).map(get: { ($0 * 1000).rounded() }, set: { $0 = $1 / 1000 })
    }

    private var floatingColor: SettingsColorValue {
        let borders = settings.borders
        return isForDark ? SettingsColorValue(
            field: border(\.floatingDarkColor, field: .init(.bordersFloatingDarkColor)),
            inherited: borders.floatingColor ?? borders.darkColor ?? borders.color,
            source: borders.floatingColor == nil ? "Like the others" : "As in light"
        ) : SettingsColorValue(
            field: border(\.floatingColor, field: .init(.bordersFloatingColor)), inherited: borders.color,
            source: "Like the others"
        )
    }

    private var inactiveBorderColor: SettingsColorValue {
        let borders = settings.borders
        guard isForDark else {
            return SettingsColorValue(field: everywhere(
                read: { borders.inactiveColor },
                write: { if let color = $0 { borders.inactiveColor = color } },
                field: .init(.bordersInactiveColor), apply: { controller.borderSettingsChanged() }
            ), inherited: borders.inactiveColor)
        }
        return SettingsColorValue(
            field: border(\.inactiveDarkColor, field: .init(.bordersInactiveDarkColor)),
            inherited: borders.inactiveColor, source: "As in light"
        )
    }

    var borderOn: SettingsField<Bool> {
        border(\.enabled, field: .init(.bordersEnabled))
    }

    func border(_ key: SettingsControlKey) -> SettingsControlValue {
        switch key {
        case .borderOn: return .toggle(borderOn)
        case .borderWidth:
            return .number(border(\.width, field: .init(.bordersWidth)), Self.borderWidth, isActive: true)
        case .borderStyle:
            return .choices(
                gradient.map(\.enabled).marked(field: .init(.bordersGradientEnabled)), [false, true]
            ) { $0 ? "Gradient" : "One color" }
        case .borderColor: return .color(borderColor)
        case .borderGradient:
            return .gradient(
                start: gradientEnd(
                    \.start,
                    dark: \.start,
                    field: .init(.bordersGradientStart),
                    field: .init(.bordersGradientDarkStart)
                ),
                end: gradientEnd(
                    \.end,
                    dark: \.end,
                    field: .init(.bordersGradientEnd),
                    field: .init(.bordersGradientDarkEnd)
                )
            )
        case .borderDirection:
            return .choices(
                gradient.map(\.direction).marked(field: .init(.bordersGradientDirection)),
                BorderGradientDirection.allCases
            ) { $0 == .topLeftToBottomRight ? "↘" : "↙" }
        case .borderAbove: return .toggle(border(\.aboveWindows, field: .init(.bordersAboveWindows)))
        case .borderFade:
            return .toggle(everywhere(
                settings.workspaces, \.focusBorderFadeIn, field: .init(.generalFocusBorderFadeIn)
            ))
        case .borderFadeTime:
            return .number(borderFadeTime, Self.borderFadeTimes, isActive: true)
        case .floatingColor: return .color(floatingColor)
        case .inactiveBorderOn:
            return .toggle(border(\.inactiveEnabled, field: .init(.bordersInactiveEnabled)))
        case .inactiveBorderColor: return .color(inactiveBorderColor)
        case .glowOn,
             .glowRadius,
             .glowStrength,
             .glowColor: return glow(key)
        case .dimOn,
             .dimDirection,
             .dimStrength: return dimming(key)
        default: return .nothing
        }
    }

    private func border<Value: Equatable>(
        _ path: ReferenceWritableKeyPath<BorderSettings, Value>, field: SettingsFieldMark
    ) -> SettingsField<Value> {
        everywhere(settings.borders, path, field: field) { controller.borderSettingsChanged() }
    }

    private var gradient: SettingsField<BorderGradient> {
        border(\.gradient, field: .init(.bordersGradient)).map(get: { $0 ?? .default }, set: { $0 = $1 })
    }

    private var borderColor: SettingsColorValue {
        let borders = settings.borders
        guard isForDark else {
            return SettingsColorValue(field: everywhere(
                read: { borders.color }, write: { if let color = $0 { borders.color = color } },
                field: .init(.bordersColor), apply: { controller.borderSettingsChanged() }
            ), inherited: borders.color)
        }
        return SettingsColorValue(
            field: border(\.darkColor, field: .init(.bordersDarkColor)), inherited: borders.color, source: "As in light"
        )
    }

    private func gradientEnd(
        _ light: WritableKeyPath<BorderGradient, SettingsColor>,
        dark: WritableKeyPath<BorderGradientColors, SettingsColor?>,
        field lightMark: SettingsFieldMark,
        field darkMark: SettingsFieldMark
    ) -> SettingsColorValue {
        let borders = settings.borders
        let shared = (borders.gradient ?? .default)[keyPath: light]
        let field = gradient
        guard isForDark else {
            return SettingsColorValue(field: field.map(
                get: { $0[keyPath: light] },
                set: { gradient, color in if let color { gradient[keyPath: light] = color } }
            ).marked(field: lightMark), inherited: shared)
        }
        return SettingsColorValue(field: everywhere(
            read: { borders.gradient?.dark?[keyPath: dark] }, write: { borders.setDarkGradientColor($0, at: dark) },
            field: darkMark, apply: { controller.borderSettingsChanged() }
        ), inherited: shared, source: "As in light")
    }

    private func glow(_ key: SettingsControlKey) -> SettingsControlValue {
        let borders = settings.borders
        let glow = border(\.glow, field: .init(.bordersGlow)).map(get: { $0 ?? .default }, set: { $0 = $1 })
        switch key {
        case .glowOn: return .toggle(glow.map(\.enabled).marked(field: .init(.bordersGlowEnabled)))
        case .glowRadius:
            return .number(
                glow.map(\.radius).marked(field: .init(.bordersGlowRadius)),
                SettingsNumberRange(range: 0 ... 32, unit: "pt"), isActive: true
            )
        case .glowStrength:
            return .number(
                glow.map(get: { ($0.opacity * 100).rounded() }, set: { $0.opacity = $1 / 100 })
                    .marked(field: .init(.bordersGlowOpacity)),
                SettingsNumberRange(range: 0 ... 100, step: 5, unit: "%"), isActive: true
            )
        default:
            let own = borders.glow?.color
            return .color(isForDark ? SettingsColorValue(
                field: glow.map(\.darkColor).marked(field: .init(.bordersGlowDarkColor)),
                inherited: own ?? borders.darkColor ?? borders.color,
                source: own == nil ? "Like the border" : "As in light"
            ) : SettingsColorValue(
                field: glow.map(\.color).marked(field: .init(.bordersGlowColor)), inherited: borders.color,
                source: "Like the border"
            ))
        }
    }

    private func dimming(_ key: SettingsControlKey) -> SettingsControlValue {
        let borders = settings.borders
        switch key {
        case .dimOn:
            return .toggle(everywhere(
                read: { borders.inactiveWindowDimming.enabled },
                write: { _ = controller.performInactiveDimming(.set(enabled: $0)) },
                field: .init(.bordersInactiveWindowDimmingEnabled)
            ))
        case .dimDirection:
            return .choices(everywhere(
                read: { borders.inactiveWindowDimming.direction },
                write: { _ = controller.performInactiveDimming(.setDirection($0)) },
                field: .init(.bordersInactiveWindowDimmingDirection)
            ), [IPCInactiveDimmingDirection.dark, .light]) { $0 == .dark ? "Darker" : "Lighter" }
        default:
            let range = InactiveWindowDimming.strengthRange
            return .number(everywhere(
                read: { borders.inactiveWindowDimming.strength },
                write: { _ = controller.performInactiveDimming(.setStrength($0)) },
                field: .init(.bordersInactiveWindowDimmingStrength)
            ).percent(), SettingsNumberRange(
                range: range.lowerBound * 100 ... range.upperBound * 100, unit: "%"
            ), isActive: true)
        }
    }

    func isRelevant(_ key: SettingsControlKey) -> Bool {
        switch key {
        case .slideDirection: settings.slideWorkspaceSwitches
        case .tabRailPosition: settings.tabRailMode != .hidden
        case .tabRailIcons: settings.tabRailMode != .hidden && settings.tabRailPosition == .left
        case .borderColor: settings.borders.gradient?.enabled != true
        case .borderGradient,
             .borderDirection: settings.borders.gradient?.enabled == true
        case .borderFadeTime: settings.workspaces.focusBorderFadeIn
        case .mouseEdgeTime: reachesTheEdge && settings.focus.edgeNavigationEnabled
        case .overviewSelected: !settings.overview.matchFocusBorder
        case .statusAllDisplays,
             .statusBadges: settings.statusBar.pillStyle
        case .statusNumber,
             .statusAppName: settings.statusBar.showsWorkspace
        case .statusIcon: settings.statusBar.showsWorkspace || settings.statusBar.showLayout
        case .menuControlHelp: settings.statusMenu.showControls
        case .automation: controller.statusBarController?.settingsMenuModel?.ipcMenuEnabled == true
        case .lineUp,
             .warpMargin: settings.warpsPointer
        case .constrainPointer: settings.warpsPointer && settings.monitors.routingMode == .custom
        case .switcherScope:
            settings.windowSwitcher.commandTab == .remembered || settings.windowSwitcher.optionTab == .remembered
        case .switcherFooter: settings.windowSwitcher.look != .place
        case .quakeDisplay,
             .quakeEffect: settings.quakeTerminal.provider == .ghostty
        case .quakePosition,
             .quakeWidth,
             .quakeHeight: terminalProgram.map { settings.quakeTerminal[keyPath: $0.placement] != nil } ?? true
        case .quakeOpacity: terminalProgram.map { settings.quakeTerminal[keyPath: $0.opacity] != nil } ?? true
        case .quakeOwnPlace,
             .quakeOwnOpacity: terminalProgram != nil
        case .quakeTime: settings.quakeTerminal.provider != .kitty
        case .quakeDim: settings.quakeTerminal.provider == .foot
        case .quakeBlur:
            settings.quakeTerminal.provider == .ghostty && settings.quakeTerminal.backgroundEffect == .standardBlur
        default: key.info.section != .styles || isRelevantForBar(key)
        }
    }

    private var terminalProgram: SettingsTerminalProgram? {
        SettingsTerminalProgram.chosen(in: settings.quakeTerminal)
    }

    private var reachesTheEdge: Bool {
        settings.focus.followsMouse && !settings.focus.followsMouseOnlyFullyVisible
    }

    func isActive(_ key: SettingsControlKey) -> Bool {
        let policy = controller.motionPolicy
        return switch key {
        case .quakeTime: settings.quakeTerminal.enabled && policy.animationsEnabled
        case .quakePosition,
             .quakeDisplay,
             .quakeWidth,
             .quakeHeight,
             .quakeOwnPlace,
             .quakeOwnOpacity,
             .quakeAutoHide,
             .quakeEffect,
             .quakeDim,
             .quakeOpacity,
             .quakeBlur: settings.quakeTerminal.enabled
        case .mouseRaise,
             .mouseOnlyVisible,
             .mouseLock: settings.focus.followsMouse
        case .overviewButton,
             .overviewWheel,
             .overviewZoom,
             .overviewInvert,
             .overviewBackdrop,
             .overviewNormal,
             .overviewHovered,
             .overviewSelected,
             .overviewMatch: settings.overview.enabled
        case .switcherCommandTab,
             .switcherOptionTab,
             .switcherLook,
             .switcherOrder,
             .switcherScope,
             .switcherFooter: settings.windowSwitcher.enabled
        case .glowRadius,
             .glowStrength,
             .glowColor: settings.borders.enabled && settings.borders.glow?.enabled == true
        case .glowOn,
             .floatingColor,
             .inactiveBorderOn,
             .borderAbove,
             .borderDirection: settings.borders.enabled
        case .inactiveBorderColor: settings.borders.enabled && settings.borders.inactiveEnabled
        case .dimDirection,
             .dimStrength: settings.borders.inactiveWindowDimming.enabled
        default: motionAndPermissionsActive(key)
        }
    }

    private func motionAndPermissionsActive(_ key: SettingsControlKey) -> Bool {
        let policy = controller.motionPolicy
        return switch key {
        case .animations: !policy.systemReducesMotion
        case .mouseWarp: !settings.monitors.arrangesAutomatically
        case .weatherService: isAllowed(.weather)
        case .lyricsService: isAllowed(.lyrics)
        case .feel,
             .speed,
             .slideWorkspaces,
             .slideDirection: policy.animationsEnabled
        case .borderFade,
             .borderFadeTime: settings.borders.enabled && policy.animationsEnabled
        default: true
        }
    }
}

extension SettingsControlValue {
    static func choices<Value: Equatable>(
        _ field: SettingsField<Value>, _ values: [Value], label: (Value) -> String
    ) -> Self {
        .choice(
            field.map(get: { value in values.firstIndex(of: value) ?? -1 }, set: { $0 = values[$1] }), values.map(label)
        )
    }
}

extension WorkspaceSlideDirection {
    var label: String {
        switch self {
        case .swipe: "Like a swipe"
        case .horizontal: "Sideways"
        case .vertical: "Up and down"
        }
    }
}

extension TabRailMode {
    var label: String {
        switch self {
        case .reserved: "Beside"
        case .overlay: "Over them"
        case .hidden: "Hidden"
        }
    }
}
