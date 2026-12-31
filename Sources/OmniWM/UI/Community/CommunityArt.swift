// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityArt: View {
    let look: CommunityLook
    let size: CGSize
    let pulse: Int

    var body: some View {
        switch look.art {
        case .symbol:
            CommunitySymbol(name: look.symbol, pulse: pulse)
                .frame(width: size.width, height: size.height, alignment: .bottomTrailing).offset(x: -14, y: -13)
        case .petals: CommunityDrift(kind: .petals, size: size, pulse: pulse)
        case .rain: CommunityDrift(kind: .rain, size: size, pulse: pulse)
        }
    }
}

struct CommunitySymbol: View {
    let name: String
    let pulse: Int

    var body: some View {
        CommunityDrawnSymbol(name: name, isHidden: pulse != 0).id(pulse)
    }
}

private struct CommunityDrawnSymbol: View {
    let name: String
    @State var isHidden: Bool

    var body: some View {
        Image(systemName: name).font(.system(size: 52, weight: .semibold)).symbolRenderingMode(.hierarchical)
            .symbolEffect(.drawOn, isActive: isHidden)
            .frame(width: 92, height: 62, alignment: .bottomTrailing)
            .onAppear { isHidden = false }
    }
}

struct CommunityTile: View {
    let look: CommunityLook
    var side: CGFloat = 46

    var body: some View {
        Image(systemName: look.symbol).font(.system(size: side * 0.43, weight: .semibold)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(look.dark.gradient, in: .rect(cornerRadius: side * 0.28, style: .continuous))
    }
}
