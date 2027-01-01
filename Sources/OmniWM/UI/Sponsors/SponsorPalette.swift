// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorPalette {
    let suffix: String
    let ink: Color
    let accent: Color
    let foil: Color
    let plate: Color
    let top: Color
    let title: Color
    let backing: Color
    let shade: Color
    let veil: Color
    let faceEdge: Color
    let chosenEdge: Color
    let chosenOutline: Color
    let rowFill: Color
    let rowEdge: Color
    let rowInk: Color
    let rowHandle: Color
    let heart: Color
    let ask: Color
    let askFill: Color
    let askEdge: Color

    static let glow = [Color(rgb: 0xFFBF5D).opacity(0.97), Color(rgb: 0xFFB134).opacity(0)]

    static func matching(_ scheme: ColorScheme) -> Self {
        scheme == .dark ? dark : light
    }

    static let dark = Self(
        suffix: "dark", ink: Color(rgb: 0xFFF4DE), accent: Color(rgb: 0xFFD291),
        foil: Color(rgb: 0xFFCC89), plate: Color(rgb: 0x49212A),
        top: Color(rgb: 0x270F1C), title: .white.opacity(0.94), backing: Color(rgb: 0x372F2E),
        shade: .black.opacity(0.38), veil: Color(rgb: 0x0B1926).opacity(0.445),
        faceEdge: Color(rgb: 0xFFE7C1).opacity(0.54), chosenEdge: Color(rgb: 0xFFDF99),
        chosenOutline: Color(rgb: 0x51230D), rowFill: Color(rgb: 0x543B2A), rowEdge: Color(rgb: 0xF4BC79).opacity(0.65),
        rowInk: Color(rgb: 0xFFDA96), rowHandle: Color(rgb: 0xFFE6C9), heart: Color(rgb: 0xFF9CAA),
        ask: .white.opacity(0.97), askFill: .white.opacity(0.093), askEdge: .white.opacity(0.18)
    )

    static let light = Self(
        suffix: "light", ink: Color(rgb: 0x42242A), accent: Color(rgb: 0x842938),
        foil: Color(rgb: 0x903830), plate: Color(rgb: 0xFFF4DE),
        top: Color(rgb: 0xFFF7E7), title: Color(rgb: 0x142E3A).opacity(0.94), backing: Color(rgb: 0xFFEFE1),
        shade: .black.opacity(0.16), veil: Color(rgb: 0xFFF4DF).opacity(0.285),
        faceEdge: Color(rgb: 0xFFF8ED).opacity(0.92), chosenEdge: Color(rgb: 0x9E3306),
        chosenOutline: Color(rgb: 0xFFEFCF), rowFill: Color(rgb: 0xFFEAD7), rowEdge: Color(rgb: 0xB35543).opacity(0.65),
        rowInk: Color(rgb: 0x842938), rowHandle: Color(rgb: 0x703B31), heart: Color(rgb: 0x922443),
        ask: Color(rgb: 0x922443), askFill: Color(rgb: 0x922443).opacity(0.08),
        askEdge: Color(rgb: 0x922443).opacity(0.28)
    )
}
