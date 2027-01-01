// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourWidget: View {
    static let height: CGFloat = 28

    static func width(of name: String) -> CGFloat {
        switch name {
        case "workspaces": 130
        case "media": 106
        case "clock": 66
        case "volume": 64
        case "weather": 58
        default: height
        }
    }

    let name: String
    var unit: CGFloat = 1

    var body: some View {
        face.font(.system(size: 13 * unit, weight: .medium)).lineLimit(1).fixedSize()
            .frame(width: Self.width(of: name) * unit, height: Self.height * unit)
    }

    @ViewBuilder private var face: some View {
        switch name {
        case "apple-menu": Image(systemName: "apple.logo").font(.system(size: 16 * unit))
        case "workspaces": workspaces
        case "clock": Text(.now, format: .dateTime.hour().minute())
        case "media": labeled("play.fill", "Golden Hour")
        case "volume": labeled("speaker.wave.2.fill", "45%")
        case "weather": labeled("cloud.sun", "19°")
        default: Image(systemName: BarEditor.icons[name] ?? "")
        }
    }

    private func labeled(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 5 * unit) {
            Image(systemName: icon)
            Text(text)
        }
    }

    private var workspaces: some View {
        HStack(spacing: 12 * unit) {
            HStack(spacing: 6 * unit) {
                Text("1").foregroundStyle(Color.tourAccent)
                Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 16 * unit)
                TourAppIcon(window: .story, size: 17 * unit)
                TourAppIcon(window: .photo, size: 17 * unit)
            }
            .padding(.horizontal, 8 * unit)
            .frame(height: 24 * unit)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 7 * unit))
            .overlay { RoundedRectangle(cornerRadius: 7 * unit).strokeBorder(Color.tourAccent, lineWidth: 1.5) }
            Text("2").opacity(0.6)
            Text("3").opacity(0.6)
        }
    }
}
