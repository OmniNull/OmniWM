// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum TourPart: Int, CaseIterable, Identifiable {
    case find, together, columns, workspaces, switcher, terminal
    case menu, pins, widgets, community, sponsors

    static let groups = [
        ("Your windows", allCases.filter { $0.rawValue < menu.rawValue }),
        ("Make it yours", allCases.filter { $0.rawValue >= menu.rawValue })
    ]

    var id: Self {
        self
    }

    var icon: String {
        switch self {
        case .find: "magnifyingglass"
        case .together: "rectangle.split.1x2"
        case .columns: "rectangle.split.3x1"
        case .workspaces: "square.grid.2x2"
        case .switcher: "rectangle.on.rectangle"
        case .terminal: "terminal"
        case .menu: "menubar.rectangle"
        case .pins: "pin"
        case .widgets: "slider.horizontal.below.rectangle"
        case .community: "storefront"
        case .sponsors: "heart"
        }
    }
}

struct TourKeys: View {
    let shortcut: String
    var isPressed = false
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(shortcut.split(separator: "+").enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: size, weight: .semibold))
                    .foregroundStyle(isPressed ? AnyShapeStyle(.black) : AnyShapeStyle(.primary))
                    .padding(.horizontal, size * 0.7).frame(height: size * 2)
                    .background(
                        isPressed ? AnyShapeStyle(.cyan) : AnyShapeStyle(.primary.opacity(0.12)),
                        in: .rect(cornerRadius: size / 2)
                    )
                    .offset(y: isPressed ? 1 : 0)
            }
        }
        .fixedSize()
    }
}
