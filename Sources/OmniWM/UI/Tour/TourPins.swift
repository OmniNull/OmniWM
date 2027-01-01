// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourPins: View {
    struct Pin: Hashable {
        let block: SettingsBlock
        var size: SettingsPin.Size
    }

    struct Content: Equatable {
        var pins: [Pin]
        var shelf: [Pin]
        var isEditing = false
        var isClose = false

        mutating func resize(_ block: SettingsBlock, to size: SettingsPin.Size) {
            pins = pins.map { $0.block == block ? Pin(block: block, size: size) : $0 }
        }
    }

    static let page = CGSize(width: 1_104, height: 784)
    static let toolbar: CGFloat = 52
    private static let margin: CGFloat = 24
    private static let top: CGFloat = 118
    private static let shelf: CGFloat = 256
    private static let shelfTop: CGFloat = 50
    private static let board = page.width - 2 * margin

    private static func places(of pins: [Pin]) -> [CGRect] {
        SettingsGrid.slots(spans: pins.map(\.size.span), columns: SettingsGrid.columnCount(in: board)).map {
            SettingsGrid.frame(of: $0, in: board, rowHeight: SettingsPinnedView.rowHeight)
        }
    }

    private static func frame(of block: SettingsBlock, in content: Content) -> CGRect {
        if let index = content.pins.firstIndex(where: { $0.block == block }) {
            return places(of: content.pins)[index].offsetBy(dx: margin, dy: top)
        }
        guard let index = content.shelf.firstIndex(where: { $0.block == block }) else { return .zero }
        return places(of: content.shelf)[index]
            .offsetBy(dx: margin, dy: page.height - (content.isEditing ? shelf : 0) + shelfTop)
    }

    private static func view(of content: Content) -> (scale: CGFloat, origin: CGPoint) {
        guard content.isClose, let pin = content.pins.first(where: { $0.size == .large }) else {
            return (0.5, CGPoint(x: (TourScene.size.width - page.width / 2) / 2, y: TourScene.menuBar + 10))
        }
        let scale: CGFloat = 0.8, frame = frame(of: pin.block, in: content)
        return (scale, CGPoint(
            x: TourScene.size.width / 2 - frame.midX * scale, y: TourScene.menuBar + 12 - frame.minY * scale
        ))
    }

    private static func onDesk(_ x: CGFloat, _ y: CGFloat, in content: Content) -> CGPoint {
        let (scale, origin) = view(of: content)
        return CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
    }

    static func edit(in content: Content) -> CGPoint {
        onDesk(page.width - 84, 84, in: content)
    }

    static func done(in content: Content) -> CGPoint {
        onDesk(page.width - 44, toolbar / 2, in: content)
    }

    static func minus(of block: SettingsBlock, in content: Content) -> CGPoint {
        let frame = frame(of: block, in: content)
        return onDesk(frame.minX + 3, frame.minY + 3, in: content)
    }

    static func plus(of block: SettingsBlock, in content: Content) -> CGPoint {
        let frame = frame(of: block, in: content)
        return onDesk(frame.maxX - 3, frame.minY + 3, in: content)
    }

    static func corner(of block: SettingsBlock, in content: Content) -> CGPoint {
        let frame = frame(of: block, in: content)
        return onDesk(frame.maxX - 6, frame.maxY - 6, in: content)
    }

    let content: Content

    var body: some View {
        let (scale, origin) = Self.view(of: content)
        ZStack(alignment: .topLeading) {
            bar
            heading
            shelf
            ForEach((content.pins + content.shelf), id: \.block) { pin in
                let isPinned = content.pins.contains(pin)
                TourPinBlock(pin: pin)
                    .overlay { if isPinned { corner(isQuiet: !content.isEditing && pin.size != .large) } }
                    .overlay(alignment: isPinned ? .topLeading : .topTrailing) {
                        if content.isEditing { badge(isPinned ? "minus" : "plus", isPlus: !isPinned) }
                    }
                    .geometryGroup()
                    .placed(at: Self.frame(of: pin.block, in: content))
                    .zIndex(pin.block == .border ? 1 : 0)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .frame(width: Self.page.width, height: Self.page.height, alignment: .topLeading)
        .background(Color(red: 0.11, green: 0.11, blue: 0.13))
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.2), lineWidth: 2) }
        .geometryGroup()
        .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: 0, height: 0, alignment: .topLeading)
        .offset(x: origin.x, y: origin.y)
    }

    private var bar: some View {
        ZStack {
            HStack(spacing: 9) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 14, height: 14) }
                Text("OmniWM Settings").font(.system(size: 15, weight: .semibold)).opacity(0.5).padding(.leading, 20)
                Spacer(minLength: 0)
                if content.isEditing {
                    Text("Done").font(.system(size: 14, weight: .semibold)).frame(width: 68, height: 34)
                        .background(.blue, in: .capsule)
                } else {
                    Label("Find a setting", systemImage: "magnifyingglass").font(.system(size: 14)).opacity(0.55)
                        .padding(.leading, 14).frame(width: 230, height: 34, alignment: .leading)
                        .background(.white.opacity(0.08), in: .capsule)
                }
            }
            .padding(.leading, 18).padding(.trailing, 10)
            if content.isEditing {
                Text("Edit Pins").font(.system(size: 15, weight: .semibold))
            } else {
                HStack(spacing: 2) {
                    Label("Pinned", systemImage: "pin.fill").frame(width: 96, height: 32)
                        .background(.white.opacity(0.17), in: .capsule)
                    Label("All Settings", systemImage: "square.grid.2x2").opacity(0.6).frame(width: 126)
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(2)
                .background(.white.opacity(0.08), in: .capsule)
            }
        }
        .frame(width: Self.page.width, height: Self.toolbar)
        .background(.white.opacity(0.04))
    }

    private var heading: some View {
        HStack {
            Text("My controls").font(.system(size: 27, weight: .bold))
            Spacer(minLength: 0)
            if content.isEditing {
                Text("Drag to arrange, pull the corner to resize").font(.system(size: 14)).opacity(0.6)
            } else {
                Label("Edit Pins", systemImage: "slider.horizontal.3").font(.system(size: 14))
                    .settingsHeaderButton()
            }
        }
        .placed(at: CGRect(x: Self.margin, y: Self.toolbar + 14, width: Self.board, height: 34))
    }

    private var shelf: some View {
        Text("Add a Pin").font(.system(size: 17, weight: .bold))
            .frame(width: Self.board, height: Self.shelf - 32, alignment: .topLeading)
            .padding(.horizontal, Self.margin).padding(.vertical, 16)
            .background(Color(red: 0.15, green: 0.15, blue: 0.19))
            .clipShape(.rect(topLeadingRadius: 24, topTrailingRadius: 24))
            .overlay {
                UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24).strokeBorder(.white.opacity(0.12))
            }
            .offset(y: Self.page.height - (content.isEditing ? Self.shelf : 0))
    }

    private func badge(_ icon: String, isPlus: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(isPlus ? .white : .black)
            .frame(width: 27, height: 27)
            .background(isPlus ? Color.blue : .white.opacity(0.86), in: .circle)
            .offset(x: isPlus ? SettingsPinBadge.overlap : -SettingsPinBadge.overlap, y: -SettingsPinBadge.overlap)
            .id(isPlus)
            .transition(.scale.combined(with: .opacity))
    }

    private func corner(isQuiet: Bool) -> some View {
        let side = 2 * SettingsPanel.cornerRadius + 4
        return Circle().trim(from: 0.01, to: 0.24)
            .stroke(.white.opacity(isQuiet ? 0.25 : 0.88), style: .init(lineWidth: 5, lineCap: .round))
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .offset(x: 2, y: 2)
    }
}
