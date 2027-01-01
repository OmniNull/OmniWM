// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourSponsors: View {
    private static let scale: CGFloat = 0.5

    let chosen: Int?

    @State private var model = SponsorsModel()
    @State private var motion = MotionPolicy()

    var body: some View {
        let natural = SponsorsWindowController.contentSize
        let size = CGSize(width: natural.width * Self.scale, height: natural.height * Self.scale)
        SponsorsView(motionPolicy: motion, model: model, isSample: true)
            .frame(width: natural.width, height: natural.height)
            .scaleEffect(Self.scale, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipShape(.rect(cornerRadius: 12))
            .shadow(color: .black.opacity(0.5), radius: 18, y: 9)
            .offset(x: (TourScene.size.width - size.width) / 2, y: TourScene.menuBar + 8)
            .onChange(of: chosen, initial: true) { _, chosen in
                if let chosen, model.people.indices.contains(chosen) { model.choose(chosen) } else { model.clear() }
            }
    }
}
