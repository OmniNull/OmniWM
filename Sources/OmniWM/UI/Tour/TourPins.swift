// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourPins: View {
    enum Pin: String {
        case border = "Focus border"
        case gap = "Window gap"
        case movement = "Movement"
        case columns = "Visible columns"
        case loop = "Loop navigation"

        fileprivate var icon: String {
            switch self {
            case .border: "rectangle"
            case .gap: "arrow.left.and.right.square"
            case .movement: "waveform"
            case .columns: "rectangle.split.3x1"
            case .loop: "arrow.triangle.2.circlepath"
            }
        }

        fileprivate var tint: SettingsTint {
            switch self {
            case .border: .pink
            case .gap: .mint
            case .movement,
                 .loop: .purple
            case .columns: .blue
            }
        }
    }

    struct Content: Equatable {
        var pins: [Pin]
        var shelf: [Pin]
        var wide: Pin?
    }

    private static let frame = CGRect(x: 116, y: 28, width: 520, height: 394)
    private static let cell = CGSize(width: 236, height: 92)
    private static let gap: CGFloat = 16
    private static let top: CGFloat = 44
    private static let shelf: CGFloat = top + 2 * (cell.height + gap)

    private static func place(of pin: Pin, in content: Content) -> CGRect {
        if let index = content.shelf.firstIndex(of: pin) {
            return CGRect(
                origin: CGPoint(x: gap + CGFloat(index) * (cell.width + gap), y: shelf + 34), size: cell
            )
        }
        var slot = 0
        for other in content.pins {
            let span = other == content.wide ? 2 : 1
            if slot % 2 + span > 2 { slot += 1 }
            if other == pin {
                return CGRect(
                    x: gap + CGFloat(slot % 2) * (cell.width + gap),
                    y: top + CGFloat(slot / 2) * (cell.height + gap),
                    width: CGFloat(span) * (cell.width + gap) - gap, height: cell.height
                )
            }
            slot += span
        }
        return .zero
    }

    private static func onDesk(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: frame.minX + x, y: frame.minY + y)
    }

    static func plus(of pin: Pin, in content: Content) -> CGPoint {
        let place = place(of: pin, in: content)
        return onDesk(place.maxX - 4, place.minY + 3)
    }

    static func minus(of pin: Pin, in content: Content) -> CGPoint {
        let place = place(of: pin, in: content)
        return onDesk(place.minX + 3, place.minY + 3)
    }

    static func corner(of pin: Pin, in content: Content) -> CGPoint {
        let place = place(of: pin, in: content)
        return onDesk(place.maxX - 5, place.maxY - 5)
    }

    let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text("Edit Pins").font(.system(size: 12, weight: .semibold)).frame(width: Self.frame.width, height: 30)
            HStack(spacing: 6) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 9, height: 9) }
            }
            .padding(11)
            UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18).fill(.white.opacity(0.05))
                .frame(width: Self.frame.width, height: Self.frame.height - Self.shelf)
                .offset(y: Self.shelf)
            Text("Add a Pin").font(.system(size: 13, weight: .bold)).offset(x: Self.gap, y: Self.shelf + 10)
            ForEach(content.pins + content.shelf, id: \.self) { pin in
                let place = Self.place(of: pin, in: content)
                block(pin).frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
                    .zIndex(pin == content.wide ? 1 : 0)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .frame(width: Self.frame.width, height: Self.frame.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: 14))
        .tourPanel(cornerRadius: 14)
        .offset(x: Self.frame.minX, y: Self.frame.minY)
    }

    private func block(_ pin: Pin) -> some View {
        let isPinned = content.pins.contains(pin)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: pin.icon).foregroundStyle(pin.tint.color)
                Text(pin.rawValue)
            }
            .font(.system(size: 12, weight: .semibold))
            value(pin)
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.2, green: 0.2, blue: 0.24), in: .rect(cornerRadius: 15))
        .clipShape(.rect(cornerRadius: 15))
        .geometryGroup()
        .overlay(alignment: isPinned ? .topLeading : .topTrailing) {
            Image(systemName: isPinned ? "minus.circle.fill" : "plus.circle.fill").font(.system(size: 16))
                .symbolRenderingMode(.palette).foregroundStyle(.white, isPinned ? Color.gray : .blue)
                .offset(x: isPinned ? -5 : 5, y: -5)
        }
        .overlay(alignment: .bottomTrailing) {
            if isPinned {
                Circle().trim(from: 0, to: 0.25).stroke(
                    .white.opacity(0.75),
                    style: .init(lineWidth: 3, lineCap: .round)
                )
                .frame(width: 30, height: 30).offset(x: 1, y: 1)
            }
        }
    }

    @ViewBuilder private func value(_ pin: Pin) -> some View {
        switch pin {
        case .border: border
        case .gap:
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("16").font(.system(size: 25, weight: .semibold, design: .rounded))
                Text("points").font(.system(size: 11)).opacity(0.6)
            }
        case .movement:
            HStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.linearGradient(colors: [.indigo, .pink, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 86, height: 28).overlay { Circle().fill(.white).frame(width: 9, height: 9) }
                Spacer(minLength: 0)
                Text("Balanced").font(.system(size: 12, weight: .medium))
            }
        case .columns:
            HStack(spacing: 4) {
                ForEach(1 ..< 5) { count in
                    Text("\(count)").font(.system(size: 11, weight: .semibold)).frame(width: 27, height: 23)
                        .background(count == 2 ? Color.blue : .white.opacity(0.1), in: .rect(cornerRadius: 6))
                }
            }
        case .loop:
            HStack {
                Text("Off").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Capsule().fill(.white.opacity(0.18)).frame(width: 34, height: 19)
                    .overlay(alignment: .leading) { Circle().fill(.white).padding(2) }
            }
        }
    }

    private var border: some View {
        HStack(spacing: 22) {
            HStack(spacing: 7) {
                ForEach([Color.tourAccent, .blue, .purple, .pink, .orange], id: \.self) { color in
                    Circle().fill(color).frame(width: 16, height: 16)
                        .overlay { Circle().inset(by: -3).stroke(.white, lineWidth: color == .tourAccent ? 2 : 0) }
                }
            }
            .padding(.leading, 3)
            if content.wide == .border {
                HStack(spacing: 10) {
                    Text("Width")
                    Capsule().fill(.white.opacity(0.2)).frame(width: 90, height: 4)
                        .overlay(alignment: .leading) { Capsule().fill(.blue).frame(width: 34) }
                    Text("One color").padding(.horizontal, 9).frame(height: 21)
                        .background(.blue, in: .rect(cornerRadius: 6))
                    Text("Gradient").padding(.horizontal, 9).frame(height: 21)
                        .background(.white.opacity(0.1), in: .rect(cornerRadius: 6))
                }
                .font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                .transition(.opacity)
            }
        }
        .frame(height: 24)
    }
}
