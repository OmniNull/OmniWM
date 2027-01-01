// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct WelcomePointer: View {
    struct Place {
        let frame: CGRect
        let pointsUp: Bool
        let tip: CGFloat
    }

    static let size = CGSize(width: 268, height: 84)
    private static let arrow = CGSize(width: 26, height: 12)
    private static let inset: CGFloat = 30

    let pointsUp: Bool
    let tip: CGFloat

    static func place(beside button: CGRect, in display: CGRect) -> Place {
        let pointsUp = button.midY > display.midY
        let x = (button.midX - size.width / 2).clamped(to: display.minX + 8 ... display.maxX - size.width - 8)
        let y = pointsUp ? button.minY - size.height - 6 : button.maxY + 6
        let tip = (button.midX - x).clamped(to: inset ... size.width - inset)
        return Place(frame: CGRect(origin: CGPoint(x: x, y: y), size: size), pointsUp: pointsUp, tip: tip)
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(pointsUp ? "OmniWM lives up here" : "OmniWM lives down here")
                .font(.system(size: 14, weight: .bold))
            Text("Click it for switches, Settings and more.").font(.system(size: 12)).opacity(0.9)
        }
        .foregroundStyle(.white)
        .padding(pointsUp ? .top : .bottom, Self.arrow.height)
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            shape.fill(Color(nsColor: .systemBlue)).shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        }
    }

    private var shape: Path {
        let bounds = CGRect(origin: .zero, size: Self.size)
        let plate = pointsUp ? bounds.divided(atDistance: Self.arrow.height, from: .minYEdge).remainder
            : bounds.divided(atDistance: Self.arrow.height, from: .maxYEdge).remainder
        let arrow = Path { path in
            path.move(to: CGPoint(x: tip - Self.arrow.width / 2, y: plate.midY))
            path.addLine(to: CGPoint(x: tip - Self.arrow.width / 2, y: pointsUp ? plate.minY : plate.maxY))
            path.addLine(to: CGPoint(x: tip, y: pointsUp ? bounds.minY : bounds.maxY))
            path.addLine(to: CGPoint(x: tip + Self.arrow.width / 2, y: pointsUp ? plate.minY : plate.maxY))
            path.addLine(to: CGPoint(x: tip + Self.arrow.width / 2, y: plate.midY))
            path.closeSubpath()
        }
        return Path(roundedRect: plate, cornerRadius: 18).union(arrow)
    }
}
