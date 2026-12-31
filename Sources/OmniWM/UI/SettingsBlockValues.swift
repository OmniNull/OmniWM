// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsBorderLook: Equatable {
    var enabled: Bool
    var width: Double
    var color: SettingsColor
    var darkColor: SettingsColor?
    var gradient: BorderGradient?

    var hasGradient: Bool {
        gradient?.enabled == true
    }

    mutating func choose(_ next: SettingsColor, isDark: Bool) {
        enabled = true
        gradient?.enabled = false
        if isDark, darkColor != nil { darkColor = next } else { color = next }
    }

    mutating func chooseGradient(_ next: Bool) {
        enabled = true
        if gradient == nil { gradient = .default }
        gradient?.enabled = next
    }

    func ends(isDark: Bool) -> (start: SettingsColor, end: SettingsColor) {
        let gradient = gradient ?? .default
        guard isDark, let dark = gradient.dark else { return (gradient.start, gradient.end) }
        return (dark.start ?? gradient.start, dark.end ?? gradient.end)
    }

    mutating func setEnds(start: SettingsColor? = nil, end: SettingsColor? = nil, isDark: Bool) {
        chooseGradient(true)
        if isDark, gradient?.dark != nil {
            if let start { gradient?.dark?.start = start }
            if let end { gradient?.dark?.end = end }
        } else {
            if let start { gradient?.start = start }
            if let end { gradient?.end = end }
        }
    }
}

extension SettingsControlContext {
    static let borderWidth = SettingsNumberRange(range: 1 ... 12, step: 0.5, unit: "px")

    var border: SettingsField<SettingsBorderLook> {
        let borders = settings.borders
        return everywhere(
            read: {
                SettingsBorderLook(
                    enabled: borders.enabled, width: borders.width, color: borders.color, darkColor: borders.darkColor,
                    gradient: borders.gradient
                )
            },
            write: { look in
                settings.edit {
                    borders.enabled = look.enabled
                    borders.width = look.width
                    borders.color = look.color
                    borders.darkColor = look.darkColor
                    borders.gradient = look.gradient
                }
            },
            field: .init(
                .bordersColor, .bordersDarkColor, .bordersEnabled, .bordersWidth, .bordersGradientEnabled,
                .bordersGradientStart, .bordersGradientEnd
            ),
            apply: { controller.borderSettingsChanged() }
        )
    }

    var feel: SettingsField<MotionFeel> {
        everywhere(
            read: { controller.motionPolicy.animationFeel }, write: { controller.setAnimationFeel($0) },
            field: .init(.generalAnimationFeel)
        )
    }

    var animations: SettingsField<Bool> {
        everywhere(
            read: { controller.motionPolicy.userAnimationsEnabled }, write: { controller.setAnimationsEnabled($0) },
            field: .init(.generalAnimationsEnabled)
        )
    }

    var focusFollowsMouse: SettingsField<Bool> {
        everywhere(settings.focus, \.followsMouse, field: .init(.focusFollowsMouse)) {
            controller.setFocusFollowsMouse(settings.focus.followsMouse)
        }
    }

    func layoutOfRule(_ id: UUID) -> SettingsField<WindowRuleLayoutAction> {
        let field = everywhere(
            read: { settings.appRules.first { $0.id == id } },
            write: { rule in
                guard let rule, let index = settings.appRules.firstIndex(where: { $0.id == id }),
                      rule != settings.appRules[index] else { return }
                settings.appRules[index] = rule
            },
            field: .init(.appRules, row: id.uuidString, leaf: "layout"),
            apply: { controller.updateAppRules() }
        )
        return field.map(get: { $0?.effectiveLayoutAction ?? .auto }, set: { rule, layout in
            if layout == .tile && rule?.scratchpad != nil { return }
            rule?.layout = layout == .auto ? nil : layout
        })
    }
}

@MainActor
@Observable
final class SettingsApps {
    struct App {
        let name: String
        let icon: NSImage
    }

    private(set) var apps: [String: App] = [:]

    func load(_ rules: [AppRule]) {
        for rule in rules where rule.hasBundleId && apps[rule.bundleId] == nil {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleId)
            apps[rule.bundleId] = App(
                name: url.map { FileManager.default.displayName(atPath: $0.path) } ?? rule.bundleId,
                icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared
                    .icon(for: .applicationBundle)
            )
        }
    }

    func name(of rule: AppRule) -> String {
        apps[rule.bundleId]?.name ?? rule.displayLabel
    }
}

@MainActor
struct SettingsBlockScene {
    let pin: SettingsPin
    let context: SettingsControlContext
    let monitors: [Monitor]
    let displays: SettingsBlockDisplays
    let apps: SettingsApps
    let open: () -> Void
    let replace: (SettingsPin) -> Void

    var block: SettingsBlock {
        pin.block
    }

    var isWide: Bool {
        pin.size == .wide || pin.size == .large
    }

    var isForOneDisplay: Bool {
        guard case let .control(key) = block else { return false }
        return !key.isShared
    }

    var scope: String {
        guard case let .control(key) = block else { return displays.name(context.target) }
        let own = context.exceptions(to: key)
        return switch own.count {
        case 0: displays.name(context.target)
        case monitors.count: "Each has its own"
        case 1: "All but \(displays.name(own[0]))"
        default: "All but \(own.count)"
        }
    }

    func on(_ display: OutputId?) -> Self {
        var pin = pin
        pin.display = display
        return with(pin)
    }

    func with(_ pin: SettingsPin) -> Self {
        Self(
            pin: pin, context: displays.context(context, for: pin), monitors: monitors, displays: displays, apps: apps,
            open: open, replace: replace
        )
    }
}

extension SettingsBlockScene: @MainActor Equatable {
    static func == (one: Self, other: Self) -> Bool {
        one.block == other.block && one.pin.display == other.pin.display && one.pin.size == other.pin.size
            && one.monitors == other.monitors && one.displays == other.displays
    }
}

@MainActor
struct SettingsBlockDisplays {
    let choices: [MonitorOverrideTarget]
    let names: [Monitor.ID: String]
    let canDiffer: Bool

    init(context: SettingsControlContext, monitors: [Monitor], pinned: [OutputId]) {
        choices = MonitorOverrideTarget.layoutChoices(
            monitors: monitors, settings: context.settings, displays: pinned
        )
        names = MonitorSettingsTabModel.displayLabels(for: monitors).mapValues(\.numberedName)
        canDiffer = choices.count > 1 || choices.contains { context.rows(of: $0) != SettingsDisplayRows() }
    }

    func target(_ display: OutputId?) -> MonitorOverrideTarget? {
        guard let display else { return nil }
        let id = MonitorOverrideTarget.ID.output(display.selectionIdentity)
        return choices.first { $0.id == id } ?? .saved(display, id)
    }

    func context(_ context: SettingsControlContext, for pin: SettingsPin) -> SettingsControlContext {
        let targeted = context.targeting(target(pin.display))
        return switch pin.block {
        case let .control(key): targeted.control(key)
        case .border: targeted.withUndoName("Border")
        case .movement: targeted.withUndoName("Movement")
        case .focusFollowsMouse: targeted.control(.mouseFocus)
        case .shortcut,
             .appRule,
             .startAtLogin: targeted
        }
    }

    func name(_ target: MonitorOverrideTarget?) -> String {
        guard let target else { return "All displays" }
        return target.monitor.flatMap { names[$0.id] } ?? target.name
    }
}

extension SettingsBlockDisplays: @MainActor Equatable {
    static func == (one: Self, other: Self) -> Bool {
        one.canDiffer == other.canDiffer && one.names == other.names
            && one.choices.elementsEqual(other.choices) { $0.id == $1.id }
    }
}
