// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPlacesFrame<Top: View, Card: View, List: View>: View {
    @ViewBuilder let top: (CGFloat) -> Top
    @ViewBuilder let card: Card
    @ViewBuilder let list: List

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 14) {
                top(min(SettingsPlacesMetrics.pictureHeights.upperBound, max(
                    SettingsPlacesMetrics.pictureHeights.lowerBound,
                    geometry.size.height * SettingsPlacesMetrics.pictureShare
                )))
                HStack(alignment: .top, spacing: 18) {
                    ScrollView { card.padding(.bottom, 8) }
                        .scrollIndicators(.never)
                        .scrollEdgeEffectStyle(.soft, for: .all)
                        .frame(maxWidth: SettingsPlacesMetrics.cardWidth)
                    list
                }
                .frame(minHeight: geometry.size.height / 3)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

private enum SettingsPlacesMetrics {
    static let cardWidth: CGFloat = 470
    static let pictureHeights: ClosedRange<CGFloat> = 60 ... 130
    static let pictureShare: CGFloat = 0.19
}

extension MonitorRanking {
    static func roleNames(ranking: [OutputId], monitors: [Monitor]) -> [Monitor.ID: String] {
        let names = ["Main display", "Second display", "Third display"]
        return Dictionary(
            uniqueKeysWithValues: zip(roleOrder(ranking: ranking, sortedMonitors: monitors).map(\.id), names)
        )
    }
}
