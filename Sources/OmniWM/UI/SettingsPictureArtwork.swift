// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

@MainActor
@Observable
final class SettingsPictureLibrary {
    private static var pending: SettingsPictureLibrary? = SettingsPictureLibrary()
    private var drawing: Task<Void, Never>?

    static var preparation: Task<Void, Never>? {
        pending?.drawing
    }

    private init() {
        drawing = Task {
            await SettingsPictureArtwork.prepare()
            Self.pending = nil
            drawing = nil
        }
    }
}

struct SettingsPictureArtwork {
    static let dusk = SettingsPictureArtwork(width: 840, height: 420) { $0.harbor(night: false) }
    static let moonlight = SettingsPictureArtwork(width: 420, height: 210) { context in
        context.scaleBy(x: 0.5, y: 0.5)
        context.harbor(night: true)
    }

    static let wallpaper = SettingsPictureArtwork(width: 480, height: 300) { $0.waves() }
    static let nightEditor = SettingsPictureArtwork(width: 416, height: 640) { $0.editor(dark: true) }
    static let dayEditor = SettingsPictureArtwork(width: 416, height: 640) { $0.editor(dark: false) }
    static let reader = SettingsPictureArtwork(width: 320, height: 512) { $0.article(wide: false) }
    static let wideReader = SettingsPictureArtwork(width: 464, height: 216) { $0.article(wide: true) }

    @concurrent
    fileprivate static func prepare() async {
        _ = dusk
        _ = wallpaper
        _ = nightEditor
        _ = dayEditor
        _ = reader
        _ = wideReader
    }

    private let bitmap: CGImage?
    private let image: Image?
    private let aspect: CGFloat

    private init(width: Int, height: Int, paint: (CGContext) -> Void) {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        if let context {
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            paint(context)
        }
        bitmap = context?.makeImage()
        image = bitmap.map { Image(decorative: $0, scale: 2) }
        aspect = CGFloat(width) / CGFloat(height)
    }

    func draw(in context: GraphicsContext, frame: CGRect, anchor: UnitPoint = .center) {
        guard !frame.isEmpty, let image else { return }
        let width = max(frame.width, frame.height * aspect)
        let height = width / aspect
        context.draw(image, in: CGRect(
            x: frame.minX - (width - frame.width) * anchor.x, y: frame.minY - (height - frame.height) * anchor.y,
            width: width, height: height
        ))
    }

    fileprivate func printPhoto(in context: CGContext, frame: CGRect) {
        guard let bitmap else { return }
        context.saveGState()
        context.clip(to: frame)
        let width = frame.height * aspect
        context.translateBy(x: frame.midX - width / 2, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: frame.height))
        context.restoreGState()
    }
}

enum SettingsPictureBackdrop {
    case dusk, wallpaper
}

extension GraphicsContext {
    mutating func drawBackdrop(
        _ artwork: SettingsPictureBackdrop?, in frame: CGRect, radius: CGFloat, anchor: UnitPoint = .center
    ) {
        clip(to: Path(roundedRect: frame, cornerRadius: radius))
        switch artwork {
        case .dusk: SettingsPictureArtwork.dusk.draw(in: self, frame: frame, anchor: anchor)
        case .wallpaper: SettingsPictureArtwork.wallpaper.draw(in: self, frame: frame, anchor: anchor)
        case nil:
            fill(Path(frame), with: .color(.indigo))
        }
    }
}

private func ink(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: alpha
    )
}

extension CGContext {
    fileprivate func gradient(_ colors: [Int], from: CGPoint, to: CGPoint) {
        let stops = colors.map { ink($0) }
        guard let blend = CGGradient(colorsSpace: nil, colors: stops as CFArray, locations: nil) else { return }
        drawLinearGradient(blend, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    fileprivate func harbor(night: Bool) {
        let light = night ? 0xd4f6ff : 0xffdf93
        let sky = night ? [0x101947, 0x28559d, 0x89c7db] : [0x514b92, 0xea8690, 0xffcb83]
        gradient(sky, from: .zero, to: CGPoint(x: 0, y: 244))
        let sun = CGPoint(x: night ? 370 : 518, y: night ? 124 : 158)
        let glow = [ink(light), ink(light, alpha: 0.48), ink(light, alpha: 0)]
        if let halo = CGGradient(colorsSpace: nil, colors: glow as CFArray, locations: nil) {
            drawRadialGradient(halo, startCenter: sun, startRadius: 15, endCenter: sun, endRadius: 205, options: [])
        }
        setFillColor(ink(night ? 0xf0fdff : 0xffedbc))
        fillEllipse(in: CGRect(x: sun.x - 40, y: sun.y - 40, width: 80, height: 80))
        let peaks = night ? [0x6592b8, 0x436a9e, 0x375689, 0x233e70] : [0xe49786, 0xcc747b, 0xa96078, 0x6b4d75]
        for (plane, color) in peaks.enumerated() {
            ridge(plane: plane, color: color)
        }
        saveGState()
        clip(to: CGRect(x: 0, y: 244, width: 840, height: 176))
        let sea = night ? [0x4677a8, 0x1e3c70, 0x121c3b] : [0xe88b83, 0x714a76, 0x222348]
        gradient(sea, from: CGPoint(x: 0, y: 244), to: CGPoint(x: 0, y: 420))
        if let shine = CGGradient(colorsSpace: nil, colors: glow as CFArray, locations: nil) {
            drawRadialGradient(
                shine,
                startCenter: CGPoint(x: sun.x, y: 230),
                startRadius: 0,
                endCenter: CGPoint(x: sun.x, y: 230),
                endRadius: 190,
                options: []
            )
        }
        setFillColor(ink(light, alpha: 0.45))
        for index in 0 ..< 144 {
            let row = CGFloat(index)
            let x = sun.x + sin(row * 13) * (24 + row * 0.46) + cos(row * 5) * 42
            addRect(CGRect(x: x, y: 244 + row, width: 5 + CGFloat(index % 17), height: 1.5))
        }
        fillPath()
        restoreGState()
        let pines = night ? [0x192e51, 0x122345, 0x0b1835] : [0x3a3960, 0x26284b, 0x171832]
        headland(width: 322, base: 254, color: pines[0])
        saveGState()
        translateBy(x: 840, y: 0)
        scaleBy(x: -1, y: 1)
        headland(width: 287, base: 267, color: pines[0])
        headland(width: 201, base: 319, color: pines[1])
        restoreGState()
        headland(width: 231, base: 302, color: pines[1])
        headland(width: 142, base: 386, color: pines[2])
        ferry()
    }

    fileprivate func ridge(plane: Int, color: Int) {
        move(to: CGPoint(x: 0, y: 246))
        for column in stride(from: 0, through: 840, by: 3) {
            let x = CGFloat(column)
            let phase = x + CGFloat(plane) * 293
            let height = abs(x - 440) * 0.23 + 59 - CGFloat(plane) * 18
            let profile = 23 * sin(phase * 0.022) + 9 * sin(phase * 0.068) + 4 * cos(phase * 0.23)
            addLine(to: CGPoint(x: x, y: 244 - height - profile - 3 * sin(phase)))
        }
        addLine(to: CGPoint(x: 840, y: 246))
        setFillColor(ink(color, alpha: 0.8))
        fillPath()
    }

    fileprivate func headland(width: CGFloat, base: CGFloat, color: Int) {
        move(to: CGPoint(x: 0, y: base))
        for index in stride(from: 0, through: Int(width), by: 3) {
            let x = CGFloat(index)
            let scale = 1 - x / width
            let y = base - scale * (152 + 24 * cos(x * 0.05) + 8 * sin(x * 0.16))
            let tip = y - scale * (25 + 20 * sin(3.5 * x))
            addLine(to: CGPoint(x: x, y: y))
            addLine(to: CGPoint(x: x + 1, y: tip))
            addLine(to: CGPoint(x: x + 4, y: y))
        }
        addLine(to: CGPoint(x: width, y: base))
        setFillColor(ink(color))
        fillPath()
    }

    fileprivate func ferry() {
        setFillColor(ink(0xffdfa2, alpha: 0.76))
        fill(CGRect(x: 196, y: 304, width: 198, height: 2))
        fill(CGRect(x: 279, y: 309, width: 126, height: 1))
        setFillColor(ink(0x080f22))
        move(to: CGPoint(x: 316, y: 287))
        addLine(to: CGPoint(x: 468, y: 283))
        addLine(to: CGPoint(x: 454, y: 301))
        addLine(to: CGPoint(x: 329, y: 301))
        fillPath()
        fill(CGRect(x: 334, y: 271, width: 116, height: 17))
        fill(CGRect(x: 408, y: 265, width: 24, height: 6))
        fill(CGRect(x: 412, y: 251, width: 2, height: 15))
        fill(CGRect(x: 380, y: 262, width: 12, height: 10))
        fill(CGRect(x: 362, y: 256, width: 2, height: 16))
        setFillColor(ink(0xffe095))
        for x in stride(from: 339, through: 444, by: 7) {
            fill(CGRect(x: x, y: 274, width: 4, height: 3))
            fill(CGRect(x: x, y: 280, width: 4, height: 3))
        }
        setFillColor(ink(0x111832, alpha: 0.56))
        for row in 0 ..< 9 {
            fill(CGRect(x: 332 + row * 3, y: 303 + row * 3, width: 112 - row * 9, height: 1))
        }
    }

    fileprivate func waves() {
        gradient([0x1b1f5c, 0x9b73cd, 0xff9b95], from: .zero, to: CGPoint(x: 215, y: 180))
        saveGState()
        move(to: .zero)
        addCurve(to: CGPoint(x: 480, y: 55), control1: CGPoint(x: 175, y: 105), control2: CGPoint(x: 34, y: 392))
        addLine(to: CGPoint(x: 480, y: 300))
        addLine(to: CGPoint(x: 0, y: 300))
        clip()
        gradient([0x9690ff, 0x333b97, 0x161c4b], from: .zero, to: CGPoint(x: 26, y: 213))
        restoreGState()
        move(to: CGPoint(x: 0, y: 255))
        addCurve(to: CGPoint(x: 480, y: 20), control1: CGPoint(x: 141, y: 384), control2: CGPoint(x: 421, y: 149))
        addLine(to: CGPoint(x: 480, y: 300))
        addLine(to: CGPoint(x: 0, y: 300))
        clip()
        gradient([0x8beaeb, 0x3675bc, 0x171752], from: CGPoint(x: 440, y: 119), to: CGPoint(x: 402, y: 330))
    }
}

extension CGContext {
    fileprivate func stripe(_ frame: CGRect, color: Int) {
        setFillColor(ink(color))
        let radius = frame.height / 2
        addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        fillPath()
    }

    fileprivate func trafficLights() {
        for (index, color) in [0xff6963, 0xffbd45, 0x41cb6c].enumerated() {
            setFillColor(ink(color))
            fillEllipse(in: CGRect(x: 14 + index * 16, y: 11, width: 10, height: 10))
        }
    }

    fileprivate func editor(dark: Bool) {
        setFillColor(ink(dark ? 0x1c1d27 : 0xf9f9ff))
        fill(CGRect(x: 0, y: 0, width: 416, height: 640))
        setFillColor(ink(dark ? 0x252733 : 0xececf3))
        fill(CGRect(x: 0, y: 32, width: 86, height: 608))
        setFillColor(ink(dark ? 0x30313c : 0xe0e2ec))
        fill(CGRect(x: 0, y: 0, width: 416, height: 32))
        trafficLights()
        stripe(CGRect(x: 150, y: 12, width: 116, height: 8), color: dark ? 0x51515c : 0xbabcca)
        let tokens = dark ? [0xff517e, 0x51ccfa, 0xffcb75, 0x7fdfc7, 0xd2b2ff, 0xe4e4f2]
            : [0xbc2e73, 0x0e61aa, 0xad581f, 0x077e6b, 0x7438ac, 0x3c3d57]
        for row in 0 ..< 29 {
            let y = 49 + row * 20
            if row < 9 {
                stripe(CGRect(x: 14, y: y, width: 44 + row % 3 * 7, height: 7), color: dark ? 0x71717e : 0xabb0c3)
            }
            guard row % 7 != 6 else { continue }
            var x = 102 + min(row % 7, 5 - row % 7) * 24
            for token in 0 ..< (row % 4 == 3 ? 2 : 3) {
                let length = 32 + (row * 3 + token) % 5 * 13
                stripe(CGRect(x: x, y: y, width: length, height: 7), color: tokens[(row + token * 2) % tokens.count])
                x += length + 11
            }
        }
    }

    fileprivate func article(wide: Bool) {
        setFillColor(ink(0xfff7e9))
        fill(CGRect(x: 0, y: 0, width: 464, height: 512))
        trafficLights()
        let heading = NSAttributedString(string: "The last ferry", attributes: [
            .font: CTFontCreateWithName("Georgia-Bold" as CFString, wide ? 23 : 29, nil),
            .foregroundColor: ink(0x2c2237)
        ])
        let left: CGFloat = wide ? 246 : 22
        saveGState()
        translateBy(x: left, y: 72)
        scaleBy(x: 1, y: -1)
        CTLineDraw(CTLineCreateWithAttributedString(heading), self)
        restoreGState()
        let photo = wide ? CGRect(x: 16, y: 38, width: 210, height: 127)
            : CGRect(x: 22, y: 94, width: 276, height: 171)
        SettingsPictureArtwork.moonlight.printPhoto(in: self, frame: photo)
        for line in 0 ..< (wide ? 5 : 12) {
            let width: CGFloat = wide ? 198 : 276
            let y: CGFloat = (wide ? 94 : 287) + CGFloat(line) * 16
            let length = width - [0, 16, 8, 71][line % 4]
            stripe(CGRect(x: left, y: y, width: length, height: 7), color: 0xb6a5a2)
        }
    }
}
