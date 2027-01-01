// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorLetterView: View {
    let letter: SponsorLetter
    let person: SponsorsModel.Person?
    let art: SponsorArt
    let palette: SponsorPalette
    let scale: CGFloat

    private static let stampSize = CGSize(width: 208, height: 112)
    private static let stampAnchor = CGPoint(x: 152, y: 56)
    private static let stampTop: CGFloat = -185
    private static let stampTilt = Angle.radians(0.125)
    private static let stampPicture: CGFloat = 57
    private static let widest: CGFloat = 380
    private static let lineHeight: CGFloat = 23

    private var isPersonal: Bool {
        letter.thanks.count > 2
    }

    var body: some View {
        ZStack {
            stamp.offset(y: Self.stampTop * scale)
            line(letter.greeting, at: isPersonal ? -112 : -103, size: isPersonal ? 36 : 39) {
                $0.weight(.semibold)
            }
            .fontDesign(.serif)
            .tracking(-0.8 * scale)
            .foregroundStyle(palette.accent)
            ForEach(letter.thanks.indices, id: \.self) { index in
                line(
                    letter.thanks[index],
                    at: isPersonal ? -74 + CGFloat(index) * Self.lineHeight : -55 + CGFloat(index) * 25,
                    size: isPersonal ? 16 : 18.3
                ) { $0.weight(.medium) }
            }
            divider.offset(y: (isPersonal ? 18 : -2) * scale)
            ForEach(SponsorLetter.promise.indices, id: \.self) { index in
                line(SponsorLetter.promise[index], at: 44 + CGFloat(index) * 22, size: 16.3) { $0 }
            }
            Text("With love,").font(.custom("SnellRoundhand-Bold", fixedSize: 36 * scale))
                .foregroundStyle(palette.accent).offset(y: 136 * scale)
            line("The OmniWM team", at: 170, size: 16.2) { $0.weight(.semibold) }
        }
        .foregroundStyle(palette.ink)
        .allowsHitTesting(false)
    }

    private func line(_ text: String, at offset: CGFloat, size: CGFloat, font: (Font) -> Font) -> some View {
        Text(text)
            .font(font(.system(size: size * scale)))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(maxWidth: Self.widest * scale + (size < 20 ? 40 * scale : 0))
            .offset(y: offset * scale)
    }

    private var divider: some View {
        HStack(spacing: 7 * scale) {
            Rectangle().frame(width: 34 * scale, height: 0.8 * scale).opacity(0.46)
            Image(systemName: "heart.fill").font(.system(size: 12 * scale)).opacity(0.85)
            Rectangle().frame(width: 34 * scale, height: 0.8 * scale).opacity(0.46)
        }
        .foregroundStyle(palette.accent)
    }

    private var stamp: some View {
        let side = Self.stampPicture * scale
        return ZStack {
            Group {
                if let person {
                    SponsorFace(person: person, size: side).picture
                } else {
                    art.image("sponsors-stamp-friends")
                }
            }
            .frame(width: side, height: side)
            .clipped()
            .offset(y: -5 * scale)
            .rotationEffect(Self.stampTilt)
            art.image("sponsors-stamp-\(palette.suffix)")
                .frame(width: Self.stampSize.width * scale, height: Self.stampSize.height * scale)
                .offset(
                    x: (Self.stampSize.width / 2 - Self.stampAnchor.x) * scale,
                    y: (Self.stampSize.height / 2 - Self.stampAnchor.y) * scale
                )
        }
    }
}
