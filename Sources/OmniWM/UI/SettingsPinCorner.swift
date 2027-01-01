// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPinPull: Equatable {
    let pin: SettingsPin.ID
    let start: SettingsPin.Size
    let size: SettingsPin.Size
}

extension [SettingsPin] {
    func pulled(_ pull: SettingsPinPull?) -> Self {
        guard let pull, let index = firstIndex(where: { $0.id == pull.pin }) else { return self }
        var pins = self
        pins[index].size = pull.size
        return pins
    }
}

struct SettingsPinCorner: View {
    private struct Arc: Shape {
        func path(in rect: CGRect) -> Path {
            let radius = SettingsPanel.cornerRadius
            var path = Path()
            path.addArc(
                center: CGPoint(x: rect.maxX - radius, y: rect.maxY - radius), radius: radius + 2,
                startAngle: .degrees(4), endAngle: .degrees(86), clockwise: false
            )
            return path
        }
    }

    private struct Grip: Shape {
        func path(in rect: CGRect) -> Path {
            Arc().path(in: rect).strokedPath(StrokeStyle(lineWidth: SettingsPanel.cornerRadius, lineCap: .round))
        }
    }

    let pin: SettingsPin
    let pins: SettingsPins
    @Binding var board: CGFloat
    let rowHeight: CGFloat
    let space: String
    @Binding var pull: SettingsPinPull?
    var isQuiet = false
    @State private var isHovered = false
    @State private var room: CGSize?

    var body: some View {
        Arc()
            .stroke(
                .foreground.opacity(isQuiet && !isHovered && room == nil ? 0.2 : 0.88),
                style: StrokeStyle(lineWidth: 5, lineCap: .round)
            )
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .overlay(alignment: .topLeading) {
                if let room {
                    RoundedRectangle(cornerRadius: SettingsPanel.cornerRadius)
                        .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        .frame(width: room.width, height: room.height)
                        .overlay(alignment: .bottomTrailing) {
                            if let pull, pull.pin == pin.id {
                                Text(pull.size.title)
                                    .font(.callout.weight(.semibold))
                                    .fixedSize()
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(.regularMaterial, in: .capsule)
                                    .padding(12)
                            }
                        }
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                Color.clear
                    .contentShape(Grip())
                    .highPriorityGesture(pulling)
                    .onHover { isHovered = $0 }
                    .pointerStyle(.frameResize(position: .bottomTrailing))
                    .help("Pull to resize")
            }
    }

    private var pulling: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(space))
            .onChanged { value in
                let start = pull?.start ?? pin.size
                let size = size(of: start)
                let room = CGSize(
                    width: max(SettingsGrid.columnWidth(in: board) / 2, size.width + value.translation.width),
                    height: max(rowHeight / 2, size.height + value.translation.height)
                )
                self.room = room
                let nearest = pin.block.sizes.min { distance(from: room, to: $0) < distance(from: room, to: $1) }
                let next = SettingsPinPull(pin: pin.id, start: start, size: nearest ?? start)
                if next != pull { withAnimation(.snappy) { pull = next } }
            }
            .onEnded { _ in
                if let pull { pins.resize(pull.pin, to: pull.size) }
                room = nil
                withAnimation(.snappy) { pull = nil }
            }
    }

    private func size(of size: SettingsPin.Size) -> CGSize {
        SettingsGrid.size(of: size.span, in: board, rowHeight: rowHeight)
    }

    private func distance(from room: CGSize, to size: SettingsPin.Size) -> CGFloat {
        let other = self.size(of: size)
        return hypot(room.width - other.width, room.height - other.height)
    }
}
