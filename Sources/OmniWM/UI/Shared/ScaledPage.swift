// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct ScaledPage<Page: View>: View {
    let natural: NSSize
    @ViewBuilder let page: Page

    var body: some View {
        GeometryReader { proxy in
            page.frame(width: natural.width, height: natural.height, alignment: .topLeading)
                .scaleEffect(min(1, proxy.size.width / natural.width), anchor: .topLeading)
        }
        .background(.background)
        .ignoresSafeArea()
    }
}

extension NSSize {
    func fitting(in area: CGRect) -> NSSize {
        let margin: CGFloat = 40
        let scale = min(1, (area.width - margin) / width, (area.height - margin) / height)
        return NSSize(width: width * scale, height: height * scale)
    }
}
