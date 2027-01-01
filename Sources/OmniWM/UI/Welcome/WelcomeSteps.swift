// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum WelcomePart: String, CaseIterable {
    case choose = "Choose"
    case permission = "Permission"
    case extras = "Extras"
    case practice = "Practice"
    case tour = "Tour"
}

struct WelcomeSteps: View {
    let current: WelcomePart
    var parts = WelcomePart.allCases

    var body: some View {
        HStack(spacing: 7) {
            ForEach(parts, id: \.self) { part in
                if part != parts.first {
                    Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                }
                Text(part.rawValue)
                    .fontWeight(part == current ? .bold : .regular)
                    .foregroundStyle(part == current ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            }
        }
        .font(.system(size: 12))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \((parts.firstIndex(of: current) ?? 0) + 1) of \(parts.count): \(current.rawValue)")
    }
}
