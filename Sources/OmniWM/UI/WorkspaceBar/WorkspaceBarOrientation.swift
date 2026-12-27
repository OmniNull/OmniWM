// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension WorkspaceBarPosition {
    var gradientStart: UnitPoint {
        switch self {
        case .overlappingMenuBar,
             .belowMenuBar: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    var gradientEnd: UnitPoint {
        UnitPoint(x: 1 - gradientStart.x, y: 1 - gradientStart.y)
    }
}

enum WorkspaceBarOrientation: Equatable {
    case horizontal, vertical

    var isVertical: Bool {
        self == .vertical
    }

    func coordinate(of point: CGPoint) -> CGFloat {
        isVertical ? -point.y : point.x
    }

    func range(of frame: CGRect) -> ClosedRange<CGFloat> {
        isVertical ? -frame.maxY ... -frame.minY : frame.minX ... frame.maxX
    }

    @MainActor
    func stack<Content: View>(spacing: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        return layout { content() }
    }
}
