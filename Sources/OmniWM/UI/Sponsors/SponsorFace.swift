// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorFace: View {
    let person: SponsorsModel.Person
    let size: CGFloat

    var body: some View {
        picture
            .frame(width: size, height: size)
            .clipShape(.circle)
            .overlay { Circle().strokeBorder(.white.opacity(0.19), lineWidth: 0.8) }
    }

    @ViewBuilder var picture: some View {
        if let face = person.face {
            Image(decorative: face, scale: 1).resizable().interpolation(.high)
        } else if person.sponsor.isPrivate {
            LinearGradient(colors: [Color(rgb: 0x464851), Color(rgb: 0x262635)], startPoint: .top, endPoint: .bottom)
                .overlay {
                    Image(systemName: "lock.fill").font(.system(size: size * 0.38))
                        .foregroundStyle(.white.opacity(0.82))
                }
        } else {
            LinearGradient(colors: [Color(rgb: 0x657987), Color(rgb: 0x304853)], startPoint: .top, endPoint: .bottom)
                .overlay {
                    Text(person.initials)
                        .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.94))
                }
        }
    }
}
