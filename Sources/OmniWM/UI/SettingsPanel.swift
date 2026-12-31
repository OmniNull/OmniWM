// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsPanel {
    static let padding: CGFloat = 18
    static let cornerRadius: CGFloat = 22
}

extension View {
    func settingsPanel(
        cornerRadius: CGFloat = SettingsPanel.cornerRadius,
        tint: SettingsTint? = nil,
        isHovered: Bool = false
    ) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: cornerRadius)
            ZStack {
                shape.fill(.primary.opacity(isHovered ? 0.088 : 0.055))
                if let tint {
                    shape.fill(LinearGradient(
                        colors: [tint.color.opacity(0.085), tint.color.opacity(0.008)], startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))
                }
                shape.strokeBorder(.primary.opacity(0.105), lineWidth: 1)
            }
        }
    }
}

extension SettingsTint {
    var color: Color {
        switch self {
        case .blue: Self.sky
        case .mint: Self.sea
        case .orange: Self.apricot
        case .yellow: Self.gold
        case .purple: Self.lilac
        case .pink: Self.rose
        case .coral: Self.salmon
        }
    }

    private static let sky = adaptive(light: 0x126ABA, dark: 0x82C9FF)
    private static let sea = adaptive(light: 0x007A6C, dark: 0x74E4CE)
    private static let apricot = adaptive(light: 0xAF5800, dark: 0xFFBE77)
    private static let gold = adaptive(light: 0x935D00, dark: 0xFFD580)
    private static let lilac = adaptive(light: 0x7646C6, dark: 0xCAAAFF)
    private static let rose = adaptive(light: 0xBB3469, dark: 0xFF91BD)
    private static let salmon = adaptive(light: 0xC83E32, dark: 0xFF9A91)

    private static func adaptive(light: Int, dark: Int) -> Color {
        func swatch(_ rgb: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1
            )
        }
        let day = swatch(light)
        let night = swatch(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
        })
    }

    var badge: LinearGradient {
        let base: Color = switch self {
        case .blue: Color(red: 0.15, green: 0.43, blue: 0.94)
        case .mint: Color(red: 0, green: 0.53, blue: 0.50)
        case .orange,
             .yellow: Color(red: 0.94, green: 0.46, blue: 0.10)
        case .purple: Color(red: 0.42, green: 0.21, blue: 0.90)
        case .pink,
             .coral: Color(red: 0.87, green: 0.23, blue: 0.42)
        }
        return LinearGradient(colors: [color, base], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
