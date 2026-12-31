// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SponsorsView: View {
    static let smallestBook: CGFloat = 558

    @Bindable var motionPolicy: MotionPolicy
    let model: SponsorsModel
    @Environment(\.colorScheme) private var colorScheme

    private var animation: Animation? {
        motionPolicy.animationsEnabled ? .easeOut(duration: 0.2) : nil
    }

    var body: some View {
        GeometryReader { area in
            let ideal = area.size.height * SponsorRings.size.width / SponsorRings.size.height
            let width = min(ideal, max(area.size.width - Self.smallestBook, 0))
            HStack(spacing: 0) {
                SponsorPicture(model: model, scale: width / SponsorRings.size.width, animation: animation)
                    .frame(width: width, height: area.size.height, alignment: .bottom)
                    .background(SponsorPalette.matching(colorScheme).top)
                    .overlay(alignment: .topLeading) { title }
                    .clipped()
                Divider()
                SponsorGuestBook(model: model, animation: animation)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .task { await model.refresh() }
    }

    private var title: some View {
        Text("Omni Sponsors")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(SponsorPalette.matching(colorScheme).title)
            .padding(.leading, 84)
            .frame(height: 32)
            .allowsHitTesting(false)
    }
}
