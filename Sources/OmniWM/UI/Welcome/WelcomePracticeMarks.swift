// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

private let mark = SettingsTint.orange.color

struct WelcomeWindowMark: View {
    let monitor: Monitor
    let frame: CGRect
    let title: String
    let icon: String
    var isTarget = false

    var body: some View {
        let frame = monitor.flipped(frame)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(mark, style: StrokeStyle(lineWidth: 4, dash: isTarget ? [14, 10] : []))
                .background(mark.opacity(isTarget ? 0.16 : 0), in: .rect(cornerRadius: 18))
                .shadow(color: mark.opacity(0.6), radius: 10)
                .frame(width: frame.width + 8, height: frame.height + 8)
                .offset(x: frame.minX - 4, y: frame.minY - 4)
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(mark, in: .capsule)
                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                .fixedSize()
                .frame(width: frame.width)
                .offset(x: frame.minX, y: isTarget ? frame.midY - 19 : frame.minY + 56)
        }
    }
}

struct WelcomeFocusMark: View {
    let model: WelcomePracticeModel

    var body: some View {
        GeometryReader { _ in
            if model.reached == nil, let neighbor = model.neighbor {
                WelcomeWindowMark(
                    monitor: model.monitor, frame: neighbor.spot.frame, title: "Switch here", icon: "cursorarrow.click"
                )
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

struct WelcomeMoveMark: View {
    let model: WelcomePracticeModel

    var body: some View {
        GeometryReader { _ in
            if let move = model.move {
                WelcomeWindowMark(
                    monitor: model.monitor, frame: move.target, title: "Drop it here",
                    icon: "square.and.arrow.down", isTarget: true
                )
                if !model.isHeld {
                    WelcomeWindowMark(
                        monitor: model.monitor, frame: move.window.frame, title: "Drag it from the top edge",
                        icon: "arrow.up"
                    )
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }
}

private struct WelcomeGrip: View {
    var isUpright = false

    var body: some View {
        Image(systemName: isUpright ? "arrow.up.and.down" : "arrow.left.and.right")
            .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(Color(white: 0.12), in: .circle)
            .overlay { Circle().strokeBorder(mark, lineWidth: 2.5) }
            .contentShape(.rect(cornerRadius: 19).inset(by: -14))
            .onHover { inside in
                let cursor: NSCursor = inside ? isUpright ? .resizeUpDown : .resizeLeftRight : .arrow
                cursor.set()
            }
    }
}

struct WelcomeGapHandle: View {
    private static let depth: CGFloat = 104

    let model: WelcomePracticeModel

    static func frame(around gap: WelcomePracticeModel.Gap) -> CGRect {
        gap.isBetweenRows
            ? CGRect(x: gap.frame.minX, y: gap.frame.midY - depth / 2, width: gap.frame.width, height: depth)
            : CGRect(x: gap.frame.midX - depth / 2, y: gap.frame.minY, width: depth, height: gap.frame.height)
    }

    var body: some View {
        let isBetweenRows = model.gapPlace?.isBetweenRows == true
        let size = model.gapPlace?.frame.size ?? .zero
        ZStack {
            Rectangle().fill(mark.opacity(0.7))
                .frame(
                    width: isBetweenRows ? nil : max(2, size.width),
                    height: isBetweenRows ? max(2, size.height) : nil
                )
                .contentShape(.rect.inset(by: -14))
            WelcomeGrip(isUpright: isBetweenRows)
            VStack(spacing: 0) {
                Text("Gap").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                Text("\(Int(model.gap.rounded()))").font(.system(size: 26, weight: .bold)).monospacedDigit()
                    .foregroundStyle(mark)
            }
            .frame(width: 84, height: 60)
            .background(Color(white: 0.1).opacity(0.94), in: .rect(cornerRadius: 16))
            .offset(x: isBetweenRows ? -84 : 0, y: isBetweenRows ? 0 : -68)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in model.dragGap(to: NSEvent.mouseLocation) }
                .onEnded { _ in model.endGapDrag() }
        )
        .environment(\.colorScheme, .dark)
        .accessibilityElement()
        .accessibilityLabel("Gap between windows")
        .accessibilityValue("\(Int(model.gap.rounded())) points")
    }
}

struct WelcomeWidthFrame: View {
    private static let shares: [(title: String, percent: Int)] = [("Half", 50), ("Two thirds", 67), ("Fill", 100)]

    let model: WelcomePracticeModel
    @State private var dragStart: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            let area = model.monitor.flipped(model.display.area)
            let reach = proxy.size.width - 24
            let width = area.width * CGFloat(model.widthPercent) / 100
            let frame = CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: area.height)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.45)
                    .mask {
                        Rectangle().overlay(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 16).frame(width: frame.width, height: frame.height)
                                .offset(x: frame.minX, y: frame.minY).blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
                RoundedRectangle(cornerRadius: 16).strokeBorder(mark, lineWidth: 4)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                handle(at: max(24, frame.minX), center: area.midX, height: frame.midY)
                handle(at: min(reach, frame.maxX), center: area.midX, height: frame.midY)
                plate.position(x: area.midX, y: area.midY - 40)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .coordinateSpace(.named("width"))
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private func handle(at edge: CGFloat, center: CGFloat, height: CGFloat) -> some View {
        WelcomeGrip()
            .position(x: edge, y: height)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("width"))
                    .onChanged { model.setWidth(from: center, to: edgeStart(edge, $0)) }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityHidden(true)
    }

    private func edgeStart(_ edge: CGFloat, _ drag: DragGesture.Value) -> CGFloat {
        let start = dragStart ?? edge
        dragStart = start
        return start + drag.translation.width
    }

    private var plate: some View {
        VStack(spacing: 10) {
            Text(model.display.isOneOfSeveral ? "One window on \(model.monitor.name)" : "One window")
                .font(.system(size: 13, weight: .semibold))
            Text("\(model.widthPercent) %").font(.system(size: 40, weight: .bold)).monospacedDigit()
                .foregroundStyle(mark)
            HStack(spacing: 8) {
                ForEach(Self.shares, id: \.percent) { share in
                    Button(share.title) { model.widthPercent = share.percent }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }
        .padding(18)
        .background(Color(white: 0.1).opacity(0.92), in: .rect(cornerRadius: 22))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .fixedSize()
    }
}

extension Monitor {
    func flipped(_ frame: CGRect) -> CGRect {
        CGRect(
            x: frame.minX - self.frame.minX, y: self.frame.maxY - frame.maxY, width: frame.width, height: frame.height
        )
    }
}
