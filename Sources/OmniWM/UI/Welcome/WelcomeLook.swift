// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum WelcomeLook: String, CaseIterable, Identifiable {
    case calm, airy, focus, sharp, neon

    struct Values {
        let gap: Double
        let width: Double
        let color: SettingsColor
        var darkColor: SettingsColor?
        var glow = false
        var dimming: Double?
    }

    var id: Self {
        self
    }

    var title: String {
        rawValue.capitalized
    }

    var values: Values {
        switch self {
        case .calm:
            Values(gap: 10, width: 2, color: .hex(0x8A90A0), darkColor: .hex(0x6E7484))
        case .airy:
            Values(gap: 28, width: 4, color: .hex(0x0A84FF), darkColor: .hex(0x3FD2FF))
        case .focus:
            Values(gap: 12, width: 3, color: .hex(0x1D1F27), darkColor: .hex(0xFFFFFF), dimming: 0.3)
        case .sharp:
            Values(gap: 2, width: 1, color: .hex(0xE8590C), darkColor: .hex(0xFF9F55))
        case .neon:
            Values(gap: 18, width: 4, color: .hex(0xE6007E), darkColor: .hex(0xFF4FB4), glow: true, dimming: 0.15)
        }
    }

    func apply(to settings: inout SettingsExport) {
        let values = values
        settings.borders.enabled = true
        settings.borders.width = values.width
        settings.borders.color = values.color
        settings.borders.darkColor = values.darkColor
        settings.borders.gradient = nil
        var glow = settings.borders.glow ?? .default
        glow.enabled = values.glow
        glow.color = nil
        glow.darkColor = nil
        settings.borders.glow = glow
        var dimming = settings.borders.inactiveWindowDimming ?? .default
        dimming.enabled = values.dimming != nil
        dimming.direction = .dark
        if let strength = values.dimming { dimming.strength = strength }
        settings.borders.inactiveWindowDimming = dimming
    }
}

extension SettingsColor {
    static func hex(_ value: UInt32) -> SettingsColor {
        SettingsColor(
            red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255,
            blue: Double(value & 255) / 255, alpha: 1
        )
    }
}
