// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourSponsors: View {
    struct Content: Equatable {
        var chosen: Int?
        var isClose = false
    }

    private static let natural = SponsorsWindowController.contentSize
    private static let scale: CGFloat = 0.47
    private static let origin = CGPoint(
        x: (TourScene.size.width - natural.width * scale) / 2, y: TourScene.menuBar + 8
    )
    private static let closeOrigin = CGPoint(
        x: 0,
        y: TourScene.size.height / 2 + 24 - SponsorRings.center.y
    )

    static let firstName = CGPoint(
        x: origin.x + (SponsorRings.size.width + SponsorGuestBook.firstRow.midX) * scale,
        y: origin.y + SponsorGuestBook.firstRow.midY * scale
    )

    let content: Content

    @State private var model = SponsorsModel()
    @State private var motion = MotionPolicy()

    var body: some View {
        let origin = content.isClose ? Self.closeOrigin : Self.origin
        SponsorsView(motionPolicy: motion, model: model, isSample: true)
            .frame(width: Self.natural.width, height: Self.natural.height)
            .clipShape(.rect(cornerRadius: 24))
            .shadow(color: .black.opacity(0.5), radius: 36, y: 18)
            .scaleEffect(content.isClose ? 1 : Self.scale, anchor: .topLeading)
            .frame(width: 0, height: 0, alignment: .topLeading)
            .offset(x: origin.x, y: origin.y)
            .onChange(of: content.chosen, initial: true) { _, chosen in
                if let chosen, model.people.indices.contains(chosen) { model.choose(chosen) } else { model.clear() }
            }
    }
}
