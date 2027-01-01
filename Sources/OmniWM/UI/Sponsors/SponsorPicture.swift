// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorPicture: View {
    let model: SponsorsModel
    let scale: CGFloat
    let animation: Animation?
    @Environment(\.colorScheme) private var colorScheme

    private var palette: SponsorPalette {
        .matching(colorScheme)
    }

    var body: some View {
        let rings = model.rings
        ZStack {
            model.art.image("sponsors-postmark-\(palette.suffix)")
            SponsorOrnament(rings: rings, palette: palette, scale: scale)
            faces(rings)
            SponsorLetterView(
                letter: model.letter, person: model.chosen.map { model.people[$0] }, art: model.art, palette: palette,
                scale: scale * rings.letterScale
            )
            .id(model.chosen)
            .transition(.opacity)
            .position(point(SponsorRings.center))
        }
        .frame(width: SponsorRings.size.width * scale, height: SponsorRings.size.height * scale)
        .animation(animation, value: model.chosen)
    }

    private func point(_ place: CGPoint) -> CGPoint {
        CGPoint(x: place.x * scale, y: place.y * scale)
    }

    private func faces(_ rings: SponsorRings) -> some View {
        ZStack {
            ForEach(model.people) { person in
                let seat = rings.seats[person.id]
                let isChosen = model.chosen == person.id
                Button { model.choose(person.id) } label: {
                    face(person, rings: rings, isChosen: isChosen)
                }
                .buttonStyle(SponsorButtonStyle())
                .help(person.title)
                .overlay { if isChosen, rings.radii.count == 1 { heart(toward: seat.inward, from: rings.chosenFace) } }
                .position(point(seat.center))
                .zIndex(isChosen ? 1 : 0)
            }
        }
    }

    private func face(_ person: SponsorsModel.Person, rings: SponsorRings, isChosen: Bool) -> some View {
        let size = (isChosen ? rings.chosenFace : rings.face) * scale
        let edge = max(rings.face * 0.03, 0.4) * scale
        return SponsorFace(person: person, size: size)
            .overlay { Circle().fill(palette.veil).opacity(model.chosen == nil || isChosen ? 0 : 1) }
            .padding(edge)
            .overlay {
                Circle().strokeBorder(
                    palette.faceEdge.opacity(isChosen ? 0 : model.chosen == nil ? 1 : 0.55),
                    lineWidth: edge
                )
            }
            .background { Circle().fill(palette.backing) }
            .overlay {
                Circle().strokeBorder(palette.chosenEdge, lineWidth: size * 0.075).padding(-size * 0.04)
                    .opacity(isChosen ? 1 : 0)
            }
            .shadow(color: palette.shade, radius: rings.face * 0.055 * scale, y: rings.face * 0.05 * scale)
            .background {
                RadialGradient(colors: SponsorPalette.glow, center: .center, startRadius: 0, endRadius: size * 1.33)
                    .frame(width: size * 2.7, height: size * 2.7)
                    .opacity(isChosen ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .contentShape(.circle)
    }

    private func heart(toward inward: CGVector, from face: CGFloat) -> some View {
        let distance = (face / 2 + 11) * scale
        return Image(systemName: "heart.fill")
            .font(.system(size: 11 * scale))
            .foregroundStyle(palette.chosenEdge)
            .frame(width: 21.5 * scale, height: 21.5 * scale)
            .background(palette.chosenOutline, in: .circle)
            .overlay { Circle().strokeBorder(palette.chosenEdge, lineWidth: 1.2 * scale) }
            .offset(x: inward.dx * distance, y: inward.dy * distance)
            .transition(.opacity)
    }
}
