// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityDrift: NSViewRepresentable {
    enum Kind {
        case petals
        case rain
    }

    let kind: Kind
    let size: CGSize
    let pulse: Int

    func makeNSView(context _: Context) -> CommunityDriftView {
        CommunityDriftView(kind: kind)
    }

    func updateNSView(_ view: CommunityDriftView, context _: Context) {
        view.show(in: size, pulse: pulse)
    }
}

final class CommunityDriftView: NSView {
    private struct Flake {
        let layer: CALayer
        let from: CGPoint
        let to: CGPoint
        var turns: CGFloat = 0
        let duration: Double
        let progress: Double
    }

    private static let frameRate = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
    private static let settling = CAMediaTimingFunction(controlPoints: 0.25, 0.6, 0.4, 1)
    private static let fall = "fall"
    private static let widthStep: CGFloat = 26

    private let kind: CommunityDrift.Kind
    private var flakes: [Flake] = []
    private var room = CGSize.zero
    private var pulse = 0
    private var latest = 0

    init(kind: CommunityDrift.Kind) {
        self.kind = kind
        super.init(frame: .zero)
        let content = CALayer()
        content.isGeometryFlipped = true
        content.masksToBounds = true
        layer = content
        wantsLayer = true
    }

    required init?(coder _: NSCoder) {
        nil
    }

    override func hitTest(_: NSPoint) -> NSView? {
        nil
    }

    func show(in size: CGSize, pulse: Int) {
        let room = CGSize(width: (size.width / Self.widthStep).rounded(.up) * Self.widthStep, height: size.height)
        if room != self.room {
            self.room = room
            fill()
        }
        guard pulse != self.pulse else { return }
        self.pulse = pulse
        guard pulse != 0 else { return rest() }
        guard pulse != latest else { return }
        latest = pulse
        fall()
    }

    var fallingCount: Int {
        flakes.count { $0.layer.animation(forKey: Self.fall) != nil }
    }

    private func fill() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for flake in flakes { flake.layer.removeFromSuperlayer() }
        flakes = switch kind {
        case .petals: Self.petals(in: room)
        case .rain: Self.rain(in: room)
        }
        for flake in flakes {
            flake.layer.position = CGPoint(
                x: flake.from.x + (flake.to.x - flake.from.x) * flake.progress,
                y: flake.from.y + (flake.to.y - flake.from.y) * flake.progress
            )
            flake.layer.transform = CATransform3DMakeRotation(flake.turns * 2 * .pi * flake.progress, 0, 0, 1)
            layer?.addSublayer(flake.layer)
        }
        CATransaction.commit()
    }

    private func fall() {
        for flake in flakes where flake.layer.animation(forKey: Self.fall) == nil {
            let path = CABasicAnimation(keyPath: "position")
            path.fromValue = flake.from
            path.toValue = flake.to
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = flake.turns * 2 * .pi
            let parts = flake.turns == 0 ? [path] : [path, turn]
            for part in parts {
                part.duration = flake.duration
                part.timeOffset = flake.duration * flake.progress
                part.repeatCount = 2
            }
            let round = CAAnimationGroup()
            round.animations = parts
            round.duration = flake.duration
            round.timingFunction = Self.settling
            round.preferredFrameRateRange = Self.frameRate
            flake.layer.add(round, forKey: Self.fall)
        }
    }

    private func rest() {
        for flake in flakes { flake.layer.removeAnimation(forKey: Self.fall) }
    }
}

extension CommunityDriftView {
    private static let petal = CGSize(width: 8, height: 19)
    private static let glyph = CGSize(width: 13, height: 15)
    private static let glyphs = Array("0123456789+=<>*#7315")
    private static let columnKinds = 11
    private static let petalPicture = picture(CommunityPetal())
    private static let columnPictures = (0 ..< columnKinds)
        .map { picture(CommunityRainColumn(glyphs: letters(in: $0))) }

    private static func petals(in room: CGSize) -> [Flake] {
        (0 ..< 14).map { index in
            let x = CGFloat((index * 97 + 31) % 100) / 100 * room.width
            let layer = drop(petalPicture, size: petal)
            layer.opacity = 0.28 + Float(index % 4) * 0.12
            return Flake(
                layer: layer, from: CGPoint(x: x - 40, y: -24), to: CGPoint(x: x + 30, y: room.height + 24),
                turns: index.isMultiple(of: 2) ? 1 : -1, duration: 8 + Double(index % 5),
                progress: Double((index * 61 + 17) % 100) / 100
            )
        }
    }

    private static func rain(in room: CGSize) -> [Flake] {
        (0 ..< Int(room.width / glyph.width)).map { index in
            let kind = index * 7 % columnKinds
            let length = CGFloat(letters(in: kind).count) * glyph.height
            let x = (CGFloat(index) + 0.5) * glyph.width
            return Flake(
                layer: drop(columnPictures[kind], size: CGSize(width: glyph.width, height: length)),
                from: CGPoint(x: x, y: -length / 2), to: CGPoint(x: x, y: room.height + length / 2),
                duration: 5 + Double(index % 7) * 0.7, progress: Double((index * 53 + 29) % 100) / 100
            )
        }
    }

    private static func letters(in kind: Int) -> [Character] {
        (0 ..< 4 + kind * 31 % 8).map { glyphs[(kind * 17 + $0 * 5) % glyphs.count] }
    }

    private static func drop(_ picture: CGImage?, size: CGSize) -> CALayer {
        let layer = CALayer()
        layer.contents = picture
        layer.contentsGravity = .resize
        layer.bounds = CGRect(origin: .zero, size: size)
        return layer
    }

    private static func picture<Content: View>(_ content: Content) -> CGImage? {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        return renderer.cgImage
    }
}

private struct CommunityPetal: View {
    var body: some View {
        Ellipse().fill(Color(rgb: 0xED8CAE)).frame(width: 8, height: 19)
    }
}

private struct CommunityRainColumn: View {
    let glyphs: [Character]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(glyphs.indices, id: \.self) { row in
                Text(String(glyphs[row])).font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(rgb: 0x33FF73).opacity(0.12 + 0.62 * Double(row + 1) / Double(glyphs.count)))
                    .frame(width: 13, height: 15)
            }
        }
    }
}
