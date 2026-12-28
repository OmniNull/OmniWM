// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BorderSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var isForDark = false
    @State private var monitors = Monitor.current()

    private static let dimming = SettingsGroup(
        title: "Dim the other windows", icon: "circle.lefthalf.filled", tint: .purple, toggle: .dimOn,
        keys: [.dimDirection, .dimStrength]
    )

    static let groups = [
        SettingsGroup(
            title: "The window you’re in", icon: "rectangle", tint: .pink, toggle: .borderOn,
            keys: [
                .borderWidth, .borderStyle, .borderColor, .borderGradient, .borderDirection, .borderAbove, .borderFade,
                .borderFadeTime
            ]
        ),
        SettingsGroup(title: "Floating windows", icon: "macwindow.on.rectangle", tint: .mint, keys: [.floatingColor]),
        SettingsGroup(
            title: "Other windows", icon: "rectangle.dashed", tint: .blue, toggle: .inactiveBorderOn,
            keys: [.inactiveBorderColor]
        ),
        SettingsGroup(
            title: "Glow", icon: "sun.max", tint: .yellow, toggle: .glowOn, keys: [
                .glowRadius,
                .glowStrength,
                .glowColor
            ]
        ),
        dimming
    ]

    var body: some View {
        let shared = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let context = shared.coloring(dark: isForDark)
        let groups = settings.borders.enabled ? Self.groups : [Self.groups[0], Self.dimming]
        SettingsPageFrame { _ in
            SettingsBorderPane(context: context, isForDark: $isForDark)
        } list: {
            SettingsGroupList(
                groups: groups, context: context, navigation: navigation,
                extra: { group in if group == Self.dimming { displays(context) } },
                after: { group in
                    if group == groups.first { SettingsCodeCount(settings: settings, paths: [["borders"]]) }
                }
            )
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.current()
        }
    }

    private func displays(_ context: SettingsControlContext) -> some View {
        let borders = settings.borders
        let choices = MonitorOverrideTarget.choices(monitors: monitors, layers: [borders.monitorOverrides])
        let labels = MonitorSettingsTabModel.displayLabels(for: monitors)
        return ForEach(choices) { display in
            let field = context.dimming(on: display)
            let name = MonitorOverridePicker.label(for: display, in: choices, labels: labels)
            SettingsControlRow(title: "On \(name)", field: field, context: context) {
                SettingsSwitchControl(title: name, field: field, context: context.withUndoName("Dimming"))
            }
            .padding(.trailing, SettingsPinnable.gutter)
        }
    }
}

extension SettingsControlContext {
    func dimming(on display: MonitorOverrideTarget) -> SettingsField<Bool> {
        let borders = settings.borders
        let row = display.settings(in: borders.monitorOverrides)?.id.uuidString
        return SettingsField(
            read: { borders.dimsInactiveWindows(on: display) },
            mark: .init(.monitorBorderOverrides, row: row, leaf: "inactiveWindowDimming"),
            write: {
                borders.setDimsInactiveWindows($0, on: display)
                controller.borderSettingsChanged()
            },
            capture: {
                .capture({ display.rows(in: borders.monitorOverrides) }, restore: { rows in
                    display.replaceRows(in: &borders.monitorOverrides, with: rows)
                    controller.borderSettingsChanged()
                })
            }
        )
    }

    func coloring(dark: Bool) -> Self {
        var context = self
        context.isForDark = dark
        return context
    }
}

struct SettingsDarkColors: Equatable {
    var border: SettingsColor?
    var floating: SettingsColor?
    var inactive: SettingsColor?
    var glow: SettingsColor?
    var gradient: BorderGradientColors?

    var isEmpty: Bool {
        border == nil && floating == nil && inactive == nil && glow == nil && gradient?.start == nil && gradient?
            .end == nil
    }
}

extension BorderSettings {
    var darkColors: SettingsDarkColors {
        get {
            SettingsDarkColors(
                border: darkColor, floating: floatingDarkColor, inactive: inactiveDarkColor,
                glow: glow?.darkColor, gradient: gradient?.dark
            )
        }
        set {
            darkColor = newValue.border
            floatingDarkColor = newValue.floating
            inactiveDarkColor = newValue.inactive
            glow?.darkColor = newValue.glow
            gradient?.dark = newValue.gradient
        }
    }
}

private struct SettingsBorderPane: View {
    let context: SettingsControlContext
    @Binding var isForDark: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let borders = context.settings.borders
        let hasDark = !borders.darkColors.isEmpty
        let scheme = isForDark ? .dark : hasDark ? .light : colorScheme
        VStack(spacing: 16) {
            SettingsLookPicture(
                border: .from(settings: context.settings, isDark: isForDark), dimming: borders.inactiveWindowDimming
            )
            .environment(\.colorScheme, scheme)
            .aspectRatio(1.16, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 16))
            ViewThatFits(in: .horizontal) {
                modes(hasDark ? ["Light", "Dark"] : ["Light and dark", "Dark only"])
                modes(["Both", "Dark"])
            }
            Text(
                isForDark ? "You’re choosing the colors for dark mode." : hasDark
                    ? "You’re choosing the colors for light mode." : "Dark mode uses the same colors."
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            if hasDark {
                let field = context.withUndoName("Dark Colors").everywhere(
                    borders, \.darkColors, field: .init(
                        .bordersDarkColor, .bordersFloatingDarkColor, .bordersInactiveDarkColor,
                        .bordersGlowDarkColor,
                        .bordersGradientDarkStart, .bordersGradientDarkEnd
                    )
                ) { context.controller.borderSettingsChanged() }
                Button("Use the light colors in dark mode") {
                    context.withUndoName("Dark Colors").choose(SettingsDarkColors(), in: field)
                }
            }
        }
        .font(.callout)
    }

    private func modes(_ names: [String]) -> some View {
        Picker("Colors for", selection: $isForDark) {
            Text(names[0]).tag(false)
            Text(names[1]).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

struct SettingsLookPicture: View, Equatable {
    let border: BorderConfig
    let dimming: InactiveWindowDimming

    nonisolated static func == (one: Self, other: Self) -> Bool {
        one.border == other.border && one.dimming == other.dimming
    }

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        Canvas { context, size in
            func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
                CGRect(x: x * size.width, y: y * size.height, width: width * size.width, height: height * size.height)
            }
            context.drawBackdrop(ready ? .dusk : nil, in: CGRect(origin: .zero, size: size), radius: 0)
            let other = frame(0.56, 0.1, 0.36, 0.66)
            if let color = border.inactiveColor {
                var inactiveBorder = border
                inactiveBorder.color = color
                inactiveBorder.gradient = nil
                inactiveBorder.glow?.color = color
                context.drawBorder(inactiveBorder, frame: other, radius: 11)
            }
            context.drawWindow(other, radius: 11, artwork: .reader, ready: ready)
            if dimming.enabled {
                context.fill(
                    Path(roundedRect: other, cornerRadius: 11),
                    with: .color((dimming.direction == .dark ? Color.black : .white).opacity(dimming.strength))
                )
            }
            let focused = frame(0.07, 0.14, 0.45, 0.72)
            context.drawBorder(border, frame: focused, radius: 11)
            context.drawWindow(focused, radius: 11, artwork: .editor, ready: ready)
            let floating = frame(0.6, 0.6, 0.33, 0.27)
            var floatingBorder = border
            if let color = border.floatingColor {
                floatingBorder.color = color
                floatingBorder.gradient = nil
                floatingBorder.glow?.color = color
            }
            context.drawBorder(floatingBorder, frame: floating, radius: 11)
            context.drawWindow(floating, radius: 11, artwork: .landscape, ready: ready)
        }
        .accessibilityHidden(true)
    }
}
