// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct CommunityDraftBar: View {
    static let thickness: CGFloat = 48

    let store: CommunityStore
    let picture: CommunityBarPicture?
    let isLoading: Bool

    var body: some View {
        GeometryReader { proxy in
            let isVertical = picture?.isVertical == true
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(nsColor: Self.sky), Color(nsColor: Self.haze)],
                    startPoint: isVertical ? .top : .leading, endPoint: isVertical ? .bottom : .trailing
                )
                if let picture {
                    let scale = min(
                        1,
                        isVertical
                            ? proxy.size.height / picture.size.height : proxy.size.width / picture.size.width
                    )
                    Image(decorative: picture.image, scale: 1).resizable().interpolation(.high)
                        .frame(width: picture.size.width * scale, height: picture.size.height * scale)
                        .frame(
                            width: isVertical ? proxy.size.width : nil, height: isVertical ? nil : proxy.size.height
                        )
                        .transition(.opacity)
                        .id(ObjectIdentifier(picture.image))
                }
            }
            .overlay { if isLoading { ProgressView().controlSize(.small) } }
        }
        .clipShape(.rect(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08)) }
        .animation(.snappy(duration: 0.25), value: picture)
    }

    private static let sky = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.15, green: 0.30, blue: 0.50, alpha: 1)
            : NSColor(srgbRed: 0.55, green: 0.78, blue: 0.95, alpha: 1)
    }

    private static let haze = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.24, green: 0.26, blue: 0.52, alpha: 1)
            : NSColor(srgbRed: 0.72, green: 0.87, blue: 0.97, alpha: 1)
    }
}
