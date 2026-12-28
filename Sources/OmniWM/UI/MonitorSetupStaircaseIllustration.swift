// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MonitorSetupStaircaseIllustration: View {
    let displayCount: Int
    let animationsEnabled: Bool

    @State private var arranged = false

    var body: some View {
        GeometryReader { proxy in
            let transition = MonitorSetupStaircaseGeometry.transition(
                displayCount: displayCount, in: proxy.size, padding: 0
            )
            let rects = !animationsEnabled || arranged ? transition.staircase : transition.sideBySide

            ZStack(alignment: .topLeading) {
                ForEach(rects.indices, id: \.self) { index in
                    MonitorSetupExampleDisplay(index: index, count: rects.count)
                        .frame(width: rects[index].width, height: rects[index].height)
                        .position(x: rects[index].midX, y: rects[index].midY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
        .task {
            guard animationsEnabled else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 1.0)) { arranged = true }
        }
    }
}

private struct MonitorSetupExampleDisplay: View {
    let index: Int
    let count: Int

    private var color: Color {
        let colors: [Color] = [.accentColor, .indigo, .mint, .orange, .pink, .cyan]
        return colors[index % colors.count]
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.75), color.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(.white.opacity(0.35))
            Text(index == 0 ? "Widest" : "\(index + 1)")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
        }
        .overlay(alignment: .top) {
            Capsule()
                .fill(.white.opacity(0.6))
                .frame(width: max(10, 30 - CGFloat(index) * 3), height: 2)
                .padding(.top, 4)
        }
    }
}
