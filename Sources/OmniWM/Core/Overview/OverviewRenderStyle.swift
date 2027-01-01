// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics

final class OverviewRenderStyle: Equatable, Sendable {
    struct Block {
        let fill: [CGColor]
        let glow: CGColor
        let badge: CGColor
    }

    private struct Channels {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat

        init(_ hex: UInt32) {
            red = CGFloat(hex >> 16 & 255) / 255
            green = CGFloat(hex >> 8 & 255) / 255
            blue = CGFloat(hex & 255) / 255
        }

        func color(_ alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        }

        func mixed(_ share: CGFloat, over base: Channels) -> CGColor {
            CGColor(
                srgbRed: red * share + base.red * (1 - share),
                green: green * share + base.green * (1 - share),
                blue: blue * share + base.blue * (1 - share),
                alpha: 1
            )
        }
    }

    private static let deep: [UInt32] = [
        0x0759AE, 0x623AB6, 0x007D6F, 0xC14D22, 0xA32A68, 0x8C6A08, 0x0E6C8C, 0x43801F, 0x3B49B8
    ]
    private static let bright: [UInt32] = [
        0x62C8FF, 0xB199FF, 0x5CE7BF, 0xFFAB66, 0xFF92C2, 0xFFD45E, 0x72DCF5, 0xACE37F, 0xA3AEFF
    ]
    static let fillStops: [NSNumber] = [0, 0.55, 1]

    static let dark = OverviewRenderStyle(isDark: true)
    static let light = OverviewRenderStyle(isDark: false)

    let isDark: Bool
    let text: CGColor
    let secondaryText: CGColor
    let placeholderText: CGColor
    let badgeText: CGColor
    let emptyFill: CGColor
    let emptyBadge: CGColor
    let blockBorder: CGColor
    let activeBlockBorder: CGColor
    let newWorkspaceBorder: CGColor
    let displayPart: CGColor
    let bracket: CGColor
    let window: CGColor
    let windowBorder: CGColor
    let compactWindow: CGColor
    let takenBorder: CGColor
    let plate: CGColor
    let topBand: CGColor
    let bar: CGColor
    let barBorder: CGColor
    let closeButton: CGColor
    let closeButtonPointed: CGColor
    let closeButtonMark: CGColor
    let controlBackground: CGColor
    let controlText: CGColor
    let scrim: CGColor
    let pointedFill: CGColor
    let pointedBorder: CGColor
    private let blocks: [Block]

    private init(isDark: Bool) {
        self.isDark = isDark
        let base = Channels(isDark ? 0x23262F : 0xF7F8FB)
        let ink = Channels(isDark ? 0xFFFFFF : 0x15171D)
        text = ink.color(0.96)
        secondaryText = ink.color(0.7)
        placeholderText = ink.color(0.64)
        badgeText = Channels(0x101420).color()
        emptyFill = ink.color(isDark ? 0.05 : 0.04)
        emptyBadge = ink.color(0.16)
        blockBorder = ink.color(0.1)
        activeBlockBorder = ink.color(0.42)
        newWorkspaceBorder = ink.color(0.4)
        displayPart = ink.color(isDark ? 0.22 : 0.2)
        bracket = ink.color(isDark ? 0.7 : 0.6)
        window = Channels(isDark ? 0x22252D : 0xE4E6EC).color()
        windowBorder = ink.color(0.17)
        compactWindow = ink.color(isDark ? 0.1 : 0.06)
        takenBorder = ink.color(0.7)
        plate = Channels(isDark ? 0x0D0F15 : 0xFFFFFF).color(0.95)
        topBand = Channels(isDark ? 0x090B10 : 0xE9EBF1).color(0.86)
        bar = Channels(isDark ? 0x1B1D24 : 0xFFFFFF).color(0.88)
        barBorder = ink.color(0.2)
        closeButton = Channels(0xE5484D).color()
        closeButtonPointed = Channels(0xFF5F63).color()
        closeButtonMark = Channels(0xFFFFFF).color()
        controlBackground = Channels(0x0D0D0D).color(0.82)
        controlText = Channels(0xFFFFFF).color()
        scrim = Channels(isDark ? 0x0B0D12 : 0xE4E7EE).color(0.62)
        pointedFill = ink.color(0.1)
        pointedBorder = ink.color(0.5)
        let shares: [CGFloat] = isDark ? [0.5, 0.36, 0.26] : [0.34, 0.24, 0.17]
        blocks = zip(Self.deep, Self.bright).map { deep, bright in
            Block(
                fill: shares.map { Channels(deep).mixed($0, over: base) },
                glow: Channels(bright).color(isDark ? 0.22 : 0.3),
                badge: Channels(bright).color()
            )
        }
    }

    static func matching(isDark: Bool) -> OverviewRenderStyle {
        isDark ? dark : light
    }

    static func == (first: OverviewRenderStyle, second: OverviewRenderStyle) -> Bool {
        first === second
    }

    func block(tint: Int) -> Block {
        blocks[((tint % blocks.count) + blocks.count) % blocks.count]
    }

    static func ink(on color: CGColor) -> CGColor {
        let channels = color.converted(
            to: CGColorSpace(name: CGColorSpace.sRGB)!,
            intent: .defaultIntent,
            options: nil
        )?
            .components ?? []
        guard channels.count >= 3 else { return Channels(0x04201F).color() }
        let brightness = channels[0] * 0.299 + channels[1] * 0.587 + channels[2] * 0.114
        return Channels(brightness > 0.5 ? 0x04201F : 0xFFFFFF).color()
    }

    static let foundOpacity: Double = 0.24
    static let takenOpacity: Double = 0.42
}
