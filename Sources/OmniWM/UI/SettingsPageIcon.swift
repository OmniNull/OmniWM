// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPageIcon: View, Equatable {
    let page: SettingsTopic.Page

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 68
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -2, y: -2)
            IconDrawing(context: context).draw(page)
        }
    }
}

private struct IconDrawing {
    let context: GraphicsContext

    func draw(_ page: SettingsTopic.Page) {
        let base = rounded(2, 2, 68, 68, 17)
        let colors = palette(page)
        if page == .movement {
            gradient(base, [colors.0, 0x8853EB, 0xFA736B, colors.1], diagonal: true)
        } else {
            gradient(base, [colors.0, colors.1])
        }
        context.fill(base, with: .radialGradient(
            Gradient(colors: [.white.opacity(0.29), .clear]),
            center: CGPoint(x: 15, y: -6), startRadius: 0, endRadius: 65
        ))
        outline(rounded(2.6, 2.6, 66.8, 66.8, 16.5), .white.opacity(0.3), 1.2)
        drawMark(page, tint: color(colors.1))
    }

    private func palette(_ page: SettingsTopic.Page) -> (Int, Int) {
        switch page {
        case .windows: (0x62CFFF, 0x1264EC)
        case .border: (0xFE87A6, 0xCD2262)
        case .movement: (0x523AB6, 0xFFB64E)
        case .workspaces: (0x67E5BF, 0x02969A)
        case .displays: (0x71D9EE, 0x277ED9)
        case .shortcuts: (0xECAB64, 0xE7752B)
        case .mouse: (0x8BC1FF, 0x4564E7)
        case .trackpad: (0xC4ADFF, 0x7457DD)
        case .rules: (0xFFBF63, 0xEF663C)
        case .colors: (0xFF829C, 0xDD4383)
        case .overview: (0x60CBFF, 0x1D65E6)
        case .switcher: (0xBA9AFF, 0x7745DC)
        case .palette: (0x58E8C6, 0x118A96)
        case .launcher: (0xFFBB5B, 0xED6731)
        case .terminal: (0xFF80A7, 0xD02A65)
        case .styles: (0xFFDA72, 0xF27A2C)
        case .menuBar: (0x91C3FF, 0x4472EB)
        case .general: (0xAEBAD2, 0x50586E)
        case .permissions: (0x74D6FC, 0x096BEC)
        case .troubleshooting: (0x85E6BC, 0x009480)
        }
    }

    private func drawMark(_ page: SettingsTopic.Page, tint: Color) {
        switch page {
        case .windows,
             .switcher: windows(tiles: page == .windows, tint: tint)
        case .border: border()
        case .movement: movement()
        case .workspaces: workspaces()
        case .displays: display()
        case .shortcuts:
            fill(rounded(10, 14, 52, 44, 9), .white.opacity(0.94))
            symbol("command", size: 29, tint: color(0x703B25))
        case .mouse:
            gradient(rounded(21, 11, 30, 50, 15), [0xFFFFFF, 0xE6EDF8, 0xC5D4ED])
            fill(rounded(34.5, 17, 3, 10, 1.5), color(0x687AB2))
        case .trackpad:
            gradient(rounded(11, 18, 50, 36, 5.5), [0xFFFFFF, 0xD4C9FF])
            symbol("hand.draw.fill", size: 19, tint: color(0x6644CA))
        case .rules: symbol("square.stack.3d.up", size: 33)
        case .colors: wheel()
        case .overview,
             .launcher:
            for index in 0 ..< 4 {
                let x = CGFloat(15 + index % 2 * 23)
                let y = CGFloat(15 + index / 2 * 23)
                fill(rounded(x, y, 19, 19, page == .overview ? 3.5 : 7), .white.opacity(index == 1 ? 0.6 : 0.96))
            }
        case .palette: symbol("magnifyingglass", size: 33)
        case .terminal: terminal()
        case .styles,
             .menuBar: bar(landscape: page == .styles, tint: tint)
        case .general: symbol("gearshape.fill", size: 37)
        case .permissions: symbol("hand.raised.fill", size: 33)
        case .troubleshooting: symbol("stethoscope", size: 33)
        }
    }

    private func windows(tiles: Bool, tint: Color) {
        let back = tiles ? rounded(12, 15, 46, 34, 6) : rounded(13, 18, 44, 32, 6)
        fill(back, .white.opacity(0.53))
        outline(back, .white.opacity(0.8), 1)
        let front = tiles ? rounded(20, 23, 42, 34, 6) : rounded(19, 26, 40, 29, 6)
        fill(front, .white)
        let bounds = front.boundingRect
        fill(rounded(bounds.minX + 2, bounds.minY + 8, bounds.width - 4, bounds.height - 10, 4), tint.opacity(0.82))
        dots(x: bounds.minX + 5, y: bounds.minY + 4.5, tint: tint)
        if tiles {
            fill(rounded(24, 33, 16, 20, 2.4), .white.opacity(0.9))
            fill(rounded(42, 33, 16, 20, 2.4), .white.opacity(0.66))
        } else {
            symbol("arrow.left.arrow.right", size: 15, x: 39, y: 43)
        }
    }

    private func border() {
        let frame = rounded(13, 17, 46, 38, 8)
        gradient(frame, [0x58244E, 0x261739])
        outline(frame, color(0x20EFED), 3.6)
        fill(rounded(16, 27, 40, 1, 0), .white.opacity(0.29))
        dots(x: 20, y: 22.5, tint: .white.opacity(0.87))
    }

    private func movement() {
        var curve = Path()
        curve.move(to: CGPoint(x: 2, y: 47))
        curve.addCurve(to: CGPoint(x: 53, y: 25), control1: CGPoint(x: 23, y: 47), control2: CGPoint(x: 27, y: 25))
        outline(curve, .white.opacity(0.88), 3)
        circle(53, 25, 7.4, .white)
    }

    private func workspaces() {
        for index in 0 ..< 3 {
            let offset = CGFloat(index) * 5
            let layer = rounded(10 + offset, 13 + offset, 42, 34, 6)
            fill(layer, .white.opacity(0.35 + Double(index) * 0.29))
            outline(layer, .white.opacity(0.57), 1)
        }
        context.draw(
            Text("1").font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(color(0x008883)),
            at: CGPoint(x: 41, y: 39.5)
        )
    }

    private func display() {
        fill(rounded(12, 14, 48, 35, 4), color(0x202334))
        var photo = context
        photo.drawBackdrop(.dusk, in: CGRect(x: 14, y: 16, width: 44, height: 30), radius: 3)
        gradient(rounded(31, 49, 10, 6, 0), [0xABB5C4, 0xFFFFFF])
        fill(rounded(24, 54, 24, 3, 1.25), .white.opacity(0.95))
    }

    private func wheel() {
        for index in 0 ..< 12 {
            let angle = CGFloat(index) * .pi / 6
            let x = 36 + cos(angle) * 14
            let y = 36 + sin(angle) * 14
            circle(x, y, 9.5, .black.opacity(0.15))
            circle(x, y, 9, Color(hue: Double(index) / 12, saturation: 0.72, brightness: 1))
        }
        circle(36, 36, 9, .white)
    }

    private func bar(landscape: Bool, tint: Color) {
        fill(rounded(11, 15, 50, 42, 6), .white.opacity(0.93))
        let inside = CGRect(x: 13, y: 25, width: 46, height: 30)
        if landscape {
            var photo = context
            photo.drawBackdrop(.dusk, in: inside, radius: 4)
        } else {
            fill(Path(roundedRect: inside, cornerRadius: 4), color(0x486DDA))
            fill(rounded(37, 20, 19, 22, 3.2), .white)
            for row in 0 ..< 3 {
                fill(rounded(41, 26 + CGFloat(row) * 5, 10, 1.2, 0.6), color(0x4965AE))
            }
        }
        dots(x: 17, y: 20, tint: tint)
        fill(rounded(45, 19, 10, 2, 1), tint)
    }

    private func terminal() {
        let window = rounded(10, 16, 52, 40, 6.5)
        fill(window, color(0x281B32))
        outline(window, .white.opacity(0.74), 1.1)
        var cursor = Path()
        cursor.move(to: CGPoint(x: 19, y: 27))
        cursor.addLine(to: CGPoint(x: 26, y: 34))
        cursor.addLine(to: CGPoint(x: 19, y: 41))
        outline(cursor, .white, 3)
        fill(rounded(32, 40.5, 11, 3, 1), .white)
    }

    private func symbol(_ name: String, size: CGFloat, tint: Color = .white, x: CGFloat = 36, y: CGFloat = 36) {
        let image = Text(Image(systemName: name)).font(.system(size: size, weight: .semibold)).foregroundStyle(tint)
        context.draw(image, at: CGPoint(x: x, y: y))
    }

    private func dots(x: CGFloat, y: CGFloat, tint: Color) {
        for index in 0 ..< 3 {
            circle(x + CGFloat(index) * 4, y, 1.1, tint)
        }
    }

    private func color(_ rgb: Int) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    private func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
    }

    private func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ tint: Color) {
        let frame = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
        fill(Path(ellipseIn: frame), tint)
    }

    private func gradient(_ path: Path, _ rgb: [Int], diagonal: Bool = false) {
        let rect = path.boundingRect
        context.fill(path, with: .linearGradient(
            Gradient(colors: rgb.map(color)), startPoint: rect.origin,
            endPoint: CGPoint(x: diagonal ? rect.maxX : rect.midX, y: rect.maxY)
        ))
    }

    private func fill(_ path: Path, _ tint: Color) {
        context.fill(path, with: .color(tint))
    }

    private func outline(_ path: Path, _ tint: Color, _ width: CGFloat) {
        context.stroke(path, with: .color(tint), lineWidth: width)
    }
}
