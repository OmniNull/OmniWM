// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BorderSettingsTab: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController

    var body: some View {
        Form {
            Section("Window Borders") {
                Toggle("Enable Borders", isOn: Bindable(settings.borders).enabled)
                    .id("Enable Borders")
                    .settingsField(.bordersEnabled)
                    .onChange(of: settings.borders.enabled) { _, _ in
                        controller.borderSettingsChanged()
                    }

                if settings.borders.enabled {
                    SettingsSliderRow(
                        field: .init(.bordersWidth),
                        label: "Border Width",
                        value: Bindable(settings.borders).width,
                        range: 1 ... 12,
                        step: 0.5,
                        valueText: "\(settings.borders.width.formatted(.number.precision(.fractionLength(1)))) px",
                        valueWidth: 56
                    )
                    .id("Border Width")
                    .onChange(of: settings.borders.width) { _, _ in
                        controller.borderSettingsChanged()
                    }

                    BorderPlacementRows(borders: settings.borders) {
                        controller.borderSettingsChanged()
                    }

                    desktopThemeCaption

                    ColorPicker("Border Color", selection: colorBinding, supportsOpacity: true)
                        .id("Border Color")
                        .settingsField(.bordersColor)
                        .disabled(controller.desktopBorderGradient != nil)
                    BorderColorOverrideRow(
                        title: "Dark Mode Border Color",
                        color: darkColorBinding,
                        initialColor: controller.desktopBorderGradient?.start ?? settings.borders.color,
                        inheritance: "Inherits Border Color"
                    )
                    .settingsField(.bordersDarkColor)
                    .disabled(controller.desktopBorderGradient != nil)
                    BorderColorOverrideRow(
                        title: "Floating Window Border Color",
                        color: floatingColorBinding(\.floatingColor),
                        initialColor: settings.borders.color,
                        inheritance: floatingInheritance(isDark: false)
                    )
                    .settingsField(.bordersFloatingColor)
                    BorderColorOverrideRow(
                        title: "Dark Mode Floating Window Border Color",
                        color: floatingColorBinding(\.floatingDarkColor),
                        initialColor: settings.borders.floatingColor
                            ?? settings.borders.darkColor ?? settings.borders.color,
                        inheritance: floatingInheritance(isDark: true)
                    )
                    .settingsField(.bordersFloatingDarkColor)

                    Toggle("Gradient Border", isOn: gradientEnabledBinding)
                        .id("Gradient Border")
                        .settingsField(.bordersGradientEnabled)
                        .disabled(controller.desktopBorderGradient != nil)
                    if controller.desktopBorderGradient != nil || settings.borders.gradient?.enabled == true {
                        Picker("Gradient Direction", selection: gradientDirectionBinding) {
                            ForEach(BorderGradientDirection.allCases, id: \.self) { direction in
                                Text(direction.label).tag(direction)
                            }
                        }
                        .id("Gradient Direction")
                        .settingsField(.bordersGradientDirection)
                        ColorPicker("Gradient Start", selection: gradientStartBinding, supportsOpacity: true)
                            .id("Gradient Start")
                            .settingsField(.bordersGradientStart)
                            .disabled(controller.desktopBorderGradient != nil)
                        ColorPicker("Gradient End", selection: gradientEndBinding, supportsOpacity: true)
                            .id("Gradient End")
                            .settingsField(.bordersGradientEnd)
                            .disabled(controller.desktopBorderGradient != nil)
                        BorderColorOverrideRow(
                            title: "Dark Mode Gradient Start",
                            color: gradientDarkColorBinding(\.start),
                            initialColor: settings.borders.gradient?.start ?? BorderGradient.default.start,
                            inheritance: "Inherits Gradient Start"
                        )
                        .settingsField(.bordersGradientDarkStart)
                        .disabled(controller.desktopBorderGradient != nil)
                        BorderColorOverrideRow(
                            title: "Dark Mode Gradient End",
                            color: gradientDarkColorBinding(\.end),
                            initialColor: settings.borders.gradient?.end ?? BorderGradient.default.end,
                            inheritance: "Inherits Gradient End"
                        )
                        .settingsField(.bordersGradientDarkEnd)
                        .disabled(controller.desktopBorderGradient != nil)
                    }

                    Toggle("Glow", isOn: glowEnabledBinding)
                        .id("Glow")
                        .settingsField(.bordersGlowEnabled)
                    if settings.borders.glow?.enabled == true {
                        SettingsSliderRow(
                            field: .init(.bordersGlowRadius),
                            label: "Glow Radius",
                            value: glowRadiusBinding,
                            range: 0 ... 32,
                            step: 1,
                            valueText: "\((settings.borders.glow?.radius ?? 0).formatted(.number.precision(.fractionLength(0)))) pt",
                            valueWidth: 56
                        )
                        .id("Glow Radius")
                        SettingsSliderRow(
                            field: .init(.bordersGlowOpacity),
                            label: "Glow Opacity",
                            value: glowOpacityBinding,
                            range: 0 ... 1,
                            step: 0.05,
                            valueText: (settings.borders.glow?.opacity ?? 0)
                                .formatted(.percent.precision(.fractionLength(0))),
                            valueWidth: 56
                        )
                        .id("Glow Opacity")
                        BorderColorOverrideRow(
                            title: "Glow Color",
                            color: glowColorBinding(\.color),
                            initialColor: settings.borders.color,
                            inheritance: glowInheritance(isDark: false)
                        )
                        .settingsField(.bordersGlowColor)
                        BorderColorOverrideRow(
                            title: "Dark Mode Glow Color",
                            color: glowColorBinding(\.darkColor),
                            initialColor: settings.borders.glow?.color
                                ?? settings.borders.darkColor ?? settings.borders.color,
                            inheritance: glowInheritance(isDark: true)
                        )
                        .settingsField(.bordersGlowDarkColor)
                    }
                }

                WorkspaceBorderFadeRows(
                    workspaces: settings.workspaces,
                    animationsEnabled: controller.motionPolicy.animationsEnabled
                )
                .disabled(!settings.borders.enabled)
            }
            .id("Window Borders")

            InactiveWindowDimmingSection(borders: settings.borders, controller: controller)

            Section("About") {
                Text("Borders are displayed around the currently focused window.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(
                    "Gradient and glow are visual effects. Glow does not change layout gaps or window size."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                Text(
                    "Dark Mode colors follow the selected app appearance. Unset dark colors fall back to the light values."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .id("About")
        }
        .formStyle(.grouped)
    }

    private var gradientDirectionBinding: Binding<BorderGradientDirection> {
        Binding(
            get: { [settings] in settings.borders.gradient?.direction ?? .topLeftToBottomRight },
            set: { [settings, controller] direction in
                var gradient = settings.borders.gradient ?? .default
                gradient.direction = direction
                settings.borders.gradient = gradient
                controller.borderSettingsChanged()
            }
        )
    }

    private var gradientStartBinding: Binding<Color> {
        Binding(
            get: { [settings, controller] in
                swiftUIColor(
                    (controller.desktopBorderGradient ?? settings.borders.gradient)?.start ?? BorderGradient
                        .default.start
                )
            },
            set: { [settings, controller] newColor in
                guard let converted = SettingsColor(color: newColor) else { return }
                var gradient = settings.borders.gradient ?? .default
                gradient.start = converted
                settings.borders.gradient = gradient
                controller.borderSettingsChanged()
            }
        )
    }

    private var gradientEndBinding: Binding<Color> {
        Binding(
            get: { [settings, controller] in
                swiftUIColor(
                    (controller.desktopBorderGradient ?? settings.borders.gradient)?.end ?? BorderGradient
                        .default.end
                )
            },
            set: { [settings, controller] newColor in
                guard let converted = SettingsColor(color: newColor) else { return }
                var gradient = settings.borders.gradient ?? .default
                gradient.end = converted
                settings.borders.gradient = gradient
                controller.borderSettingsChanged()
            }
        )
    }

    private func gradientDarkColorBinding(
        _ keyPath: WritableKeyPath<BorderGradientColors, SettingsColor?>
    ) -> Binding<SettingsColor?> {
        Binding(
            get: { [settings, controller] in
                (controller.desktopBorderGradient ?? settings.borders.gradient)?.dark?[keyPath: keyPath]
            },
            set: { [settings, controller] color in
                settings.borders.setDarkGradientColor(color, at: keyPath)
                controller.borderSettingsChanged()
            }
        )
    }

    private var glowEnabledBinding: Binding<Bool> {
        Binding(
            get: { [settings] in settings.borders.glow?.enabled == true },
            set: { [settings, controller] enabled in
                var glow = settings.borders.glow ?? .default
                glow.enabled = enabled
                settings.borders.glow = glow
                controller.borderSettingsChanged()
            }
        )
    }

    private var glowRadiusBinding: Binding<Double> {
        Binding(
            get: { [settings] in settings.borders.glow?.radius ?? BorderGlow.default.radius },
            set: { [settings, controller] radius in
                var glow = settings.borders.glow ?? .default
                glow.radius = radius
                settings.borders.glow = glow
                controller.borderSettingsChanged()
            }
        )
    }

    private var glowOpacityBinding: Binding<Double> {
        Binding(
            get: { [settings] in settings.borders.glow?.opacity ?? BorderGlow.default.opacity },
            set: { [settings, controller] opacity in
                var glow = settings.borders.glow ?? .default
                glow.opacity = opacity
                settings.borders.glow = glow
                controller.borderSettingsChanged()
            }
        )
    }

    private func glowColorBinding(
        _ keyPath: WritableKeyPath<BorderGlow, SettingsColor?>
    ) -> Binding<SettingsColor?> {
        Binding(
            get: { [settings] in settings.borders.glow?[keyPath: keyPath] },
            set: { [settings, controller] color in
                var glow = settings.borders.glow ?? .default
                glow[keyPath: keyPath] = color
                settings.borders.glow = glow
                controller.borderSettingsChanged()
            }
        )
    }

    private func glowInheritance(isDark: Bool) -> String {
        if isDark, settings.borders.glow?.color != nil {
            return "Inherits Glow Color"
        }
        return borderInheritance(isDark: isDark)
    }

    private func borderInheritance(isDark: Bool) -> String {
        if settings.borders.gradient?.enabled == true {
            return isDark ? "Inherits Dark Border Gradient" :
                "Inherits Border Gradient"
        }
        return isDark ? "Inherits Dark Border Color" : "Inherits Border Color"
    }
}

extension BorderSettingsTab {
    private func floatingColorBinding(
        _ keyPath: ReferenceWritableKeyPath<BorderSettings, SettingsColor?>
    ) -> Binding<SettingsColor?> {
        Binding(
            get: { [settings] in settings.borders[keyPath: keyPath] },
            set: { [settings, controller] color in
                settings.borders[keyPath: keyPath] = color
                controller.borderSettingsChanged()
            }
        )
    }

    private func floatingInheritance(isDark: Bool) -> String {
        if isDark, settings.borders.floatingColor != nil {
            return "Inherits Floating Window Border Color"
        }
        return borderInheritance(isDark: isDark)
    }
}

extension BorderGradientDirection {
    fileprivate var label: String {
        switch self {
        case .topLeftToBottomRight:
            return "Top Left \u{2192} Bottom Right"
        case .topRightToBottomLeft:
            return "Top Right \u{2192} Bottom Left"
        }
    }
}

private struct BorderColorOverrideRow: View {
    let title: String
    @Binding var color: SettingsColor?
    let initialColor: SettingsColor
    let inheritance: String

    var body: some View {
        HStack {
            Text(title)
                .id(title)
            Spacer()
            if color != nil {
                ColorPicker(title, selection: colorBinding, supportsOpacity: true)
                    .labelsHidden()
                Button("Reset") { color = nil }
                    .id("Reset")
                    .accessibilityLabel("Reset \(title)")
            } else {
                Text(inheritance)
                    .foregroundStyle(.secondary)
                Button("Customize") { color = initialColor }
                    .id("Customize")
                    .accessibilityLabel("Customize \(title)")
            }
        }
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: {
                let value = color ?? initialColor
                return Color(red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
            },
            set: { newColor in
                guard let converted = SettingsColor(color: newColor) else { return }
                color = converted
            }
        )
    }
}

private struct BorderPlacementRows: View {
    @Bindable var borders: BorderSettings
    let onChange: () -> Void

    var body: some View {
        Toggle("Draw Border Above Windows", isOn: $borders.aboveWindows)
            .id("Draw Border Above Windows")
            .settingsField(.bordersAboveWindows)
            .onChange(of: borders.aboveWindows) { _, _ in onChange() }
        SettingsCaption(
            "When off, the window’s shadow can dim the border. "
                + "This keeps the border from triggering Webex’s floating mini window."
        )
        SettingsCaption(
            "When on, the settled border draws above the focused window’s shadow. "
                + "Webex may switch to its floating mini window while the meeting is focused."
        )
    }
}

private struct WorkspaceBorderFadeRows: View {
    @Bindable var workspaces: WorkspaceSettings
    let animationsEnabled: Bool

    var body: some View {
        Toggle("Fade In Focus Border", isOn: $workspaces.focusBorderFadeIn)
            .id("Fade In Focus Border")
            .disabled(!animationsEnabled)
            .settingsField(.generalFocusBorderFadeIn)
        SettingsCaption(
            "After an animated workspace switch or swipe, the focused window’s border fades in. Requires borders and animations."
        )
        if workspaces.focusBorderFadeIn {
            SettingsSliderRow(
                field: .init(.generalFocusBorderFadeInDuration),
                label: "Fade Duration",
                value: $workspaces.focusBorderFadeInDuration,
                range: FocusBorderFadeDuration.range,
                step: 0.01,
                valueText: "\(workspaces.focusBorderFadeInDuration.formatted(.number.precision(.fractionLength(2))))s",
                resetAction: { workspaces.focusBorderFadeInDuration = FocusBorderFadeDuration.defaultValue }
            )
            .id("Fade Duration")
            .disabled(!animationsEnabled)
        }
    }
}

extension BorderSettingsTab {
    private func swiftUIColor(_ color: SettingsColor) -> Color {
        Color(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { [settings, controller] in
                swiftUIColor(controller.desktopBorderGradient?.start ?? settings.borders.color)
            },
            set: { [settings, controller] newColor in
                guard let converted = SettingsColor(color: newColor) else { return }
                settings.borders.color = converted
                controller.borderSettingsChanged()
            }
        )
    }

    private var darkColorBinding: Binding<SettingsColor?> {
        Binding(
            get: { [settings, controller] in
                if let gradient = controller.desktopBorderGradient { return gradient.dark?.start ?? gradient.start }
                return settings.borders.darkColor
            },
            set: { [settings, controller] color in
                settings.borders.darkColor = color
                controller.borderSettingsChanged()
            }
        )
    }

    private var gradientEnabledBinding: Binding<Bool> {
        Binding(
            get: { [settings, controller] in
                (controller.desktopBorderGradient ?? settings.borders.gradient)?.enabled == true
            },
            set: { [settings, controller] enabled in
                var gradient = settings.borders.gradient ?? .default
                gradient.enabled = enabled
                settings.borders.gradient = gradient
                controller.borderSettingsChanged()
            }
        )
    }

    @ViewBuilder
    private var desktopThemeCaption: some View {
        if let name = controller.desktopBorderThemeName {
            SettingsCaption("Border colors follow \(ShellStyleText.paletteTitle(name)).")
        }
    }
}
