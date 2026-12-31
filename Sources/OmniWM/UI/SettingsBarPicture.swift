// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsBarScene: Equatable {
    let name: String
    let background: WorkspaceBarSnapshot.BackgroundStyle
    let opacity: Double
    let fullWidth: Bool
    let foreground: Color
    let accent: Color
    let isEnabled: Bool

    @MainActor
    static func from(controller: WMController, isDark: Bool) -> Self {
        let configuration = controller.workspaceBarManager.shellConfiguration
        let monitors = controller.workspaceManager.monitors
        let monitor = monitors.first(where: \.isMain) ?? monitors.first ?? ShellSettingsPreviewSamples
            .monitor(isMain: true)
        let bar = controller.settings.workspaceBar.resolved(for: monitor)
        let background = WorkspaceBarSnapshot(
            projection: .init(items: [], scratchpads: []), backgroundOpacity: bar.backgroundOpacity,
            transparentBackground: bar.transparentBackground, solidBlackBackground: bar.solidBlackBackground,
            barHeight: bar.height, barFill: bar.barFill, barBorder: bar.barBorder
        ).backgroundStyle
        let config = configuration.config
        return Self(
            name: configuration.styleTitle(config.profile), background: background,
            opacity: bar.backgroundOpacity, fullWidth: bar.fullWidth,
            foreground: bar.textColor?.swiftUIColor ?? (bar.solidBlackBackground ? .white :
                Color(nsColor: config.theme.resolvedColor(.foreground, dark: isDark))),
            accent: bar.accentColor?.swiftUIColor ?? Color(nsColor: config.theme.resolvedColor(.accent, dark: isDark)),
            isEnabled: bar.enabled
        )
    }
}

struct SettingsBarPicture: View, Equatable {
    let scene: SettingsBarScene

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        return Canvas { context, size in
            let unit = min(size.width / 440, size.height / 44)
            let bounds = CGRect(origin: .zero, size: size)
            let radius = min(14, size.height / 3)
            context.drawBackdrop(
                ready ? .dusk : nil,
                in: bounds,
                radius: radius,
                anchor: UnitPoint(x: 0.5, y: size.height < 76 * unit ? 0.42 : 0.66)
            )
            guard scene.isEnabled, unit > 0 else { return }
            let inset = scene.fullWidth ? 0 : 10 * unit
            context.translateBy(x: inset, y: min(size.height / 2, 22 * unit))
            context.scaleBy(x: unit, y: unit)
            let length = (size.width - inset * 2) / unit
            drawBackground(in: context, length: length)
            drawWidgets(in: context, length: length)
        }
        .accessibilityHidden(true)
    }

    private func drawBackground(in context: GraphicsContext, length: CGFloat) {
        let scheme = context.environment.colorScheme
        let radius: CGFloat = scene.fullWidth || scene.background == .solidBlack ? 0 : 13
        let shape = Path(roundedRect: CGRect(x: 0, y: -13, width: length, height: 26), cornerRadius: radius)
        let fill: Color = switch scene.background {
        case .transparent: .clear
        case .solidBlack: .black
        case .material: (scheme == .dark ? Color.black : .white).opacity(0.48 + 0.42 * scene.opacity)
        case let .palette(color, _): Color(nsColor: color.color(dark: scheme == .dark)).opacity(scene.opacity)
        }
        context.fill(shape, with: .color(fill))
        if let outline = scene.background.outline(contrast: .standard, colorScheme: scheme) {
            context.stroke(shape, with: .color(outline.color), lineWidth: outline.width)
        }
    }

    private func drawWidgets(in context: GraphicsContext, length: CGFloat) {
        let selection = Path(roundedRect: CGRect(x: 5, y: -9, width: 58, height: 18), cornerRadius: 9)
        context.fill(selection, with: .color(scene.accent.opacity(0.4)))
        let font = Font.system(size: 10, weight: .semibold)
        for number in 1 ... 4 {
            let x: CGFloat = number == 1 ? 16 : 76 + 22 * CGFloat(number - 2)
            context.draw(Text("\(number)").font(font).foregroundStyle(scene.foreground), at: CGPoint(x: x, y: 0))
        }
        func symbol(_ name: String, x: CGFloat, color: Color) {
            let icon = Text(Image(systemName: name)).font(font).foregroundStyle(color)
            context.draw(icon, at: CGPoint(x: x, y: 0))
        }
        symbol("paperplane.fill", x: 32, color: .cyan)
        symbol("message.fill", x: 48, color: .green)
        context.draw(
            Text("Tue 29 Dec    9:41").font(font).foregroundStyle(scene.foreground),
            at: CGPoint(x: length / 2, y: 0)
        )
        symbol("music.note", x: length - 108, color: scene.foreground)
        symbol("cloud.sun.fill", x: length - 84, color: scene.foreground)
        symbol("speaker.wave.2.fill", x: length - 60, color: scene.foreground)
        symbol("wifi", x: length - 37, color: scene.foreground)
        symbol("battery.75percent", x: length - 15, color: scene.foreground)
    }
}
