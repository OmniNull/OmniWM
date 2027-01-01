// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourMenu: View {
    struct Content: Equatable {
        var tiles: [StatusMenuTile]
        var on: Set<StatusMenuTile>
        var shelf: [StatusMenuTile]
        var hasBar = true
        var isEditing = false
    }

    static let icon = CGPoint(x: TourScene.size.width - 15, y: TourScene.menuBar / 2)
    private static let columns = 3
    private static let origin = CGPoint(x: TourScene.size.width - width - 8, y: TourScene.menuBar + 5)
    private static let width: CGFloat = 332
    private static let padding: CGFloat = 12
    private static let spacing: CGFloat = 8
    private static let tile = CGSize(
        width: (width - 2 * padding - spacing * CGFloat(columns - 1)) / CGFloat(columns), height: 74
    )
    private static let shelf: CGFloat = 46
    private static let home: CGFloat = 50
    private static let button = CGSize(width: 70, height: 22)
    private static let chip = CGSize(width: 116, height: 24)

    private static func bottom(of content: Content) -> CGFloat {
        let rows = CGFloat((content.tiles.count + columns - 1) / columns)
        return padding + rows * (tile.height + spacing)
    }

    private static func place(_ index: Int) -> CGRect {
        CGRect(
            x: padding + CGFloat(index % columns) * (tile.width + spacing),
            y: padding + CGFloat(index / columns) * (tile.height + spacing), width: tile.width, height: tile.height
        )
    }

    private static func footer(of content: Content) -> CGFloat {
        bottom(of: content) + (content.isEditing ? shelf + spacing : 0) + home + spacing
    }

    private static func onDesk(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x, y: origin.y + point.y)
    }

    static func middle(of tile: StatusMenuTile, in content: Content) -> CGPoint {
        onDesk(place(content.tiles.firstIndex(of: tile) ?? 0).center)
    }

    static func minus(of tile: StatusMenuTile, in content: Content) -> CGPoint {
        let place = place(content.tiles.firstIndex(of: tile) ?? 0)
        return onDesk(CGPoint(x: place.maxX - 3, y: place.minY + 3))
    }

    static func plus(of tile: StatusMenuTile, in content: Content) -> CGPoint {
        let index = CGFloat(content.shelf.firstIndex(of: tile) ?? 0)
        return onDesk(CGPoint(
            x: padding + 4 + index * (chip.width + 6) + 16, y: bottom(of: content) + shelf - chip.height / 2
        ))
    }

    static func edit(in content: Content) -> CGPoint {
        onDesk(CGPoint(x: width - padding - button.width / 2, y: footer(of: content) + button.height / 2))
    }

    let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(content.tiles, id: \.self) { tile in
                let place = Self.place(content.tiles.firstIndex(of: tile) ?? 0)
                face(tile).frame(width: place.width).offset(x: place.minX, y: place.minY)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            if content.isEditing {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Drag tiles to arrange them. Click to add:").font(.system(size: 11)).opacity(0.65)
                    HStack(spacing: 6) {
                        ForEach(content.shelf, id: \.self) { tile in
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(.blue)
                                Text(tile.label).font(.system(size: 11, weight: .medium))
                            }
                            .frame(width: Self.chip.width, height: Self.chip.height)
                            .background(.white.opacity(0.1), in: .capsule)
                        }
                    }
                }
                .offset(x: Self.padding + 4, y: Self.bottom(of: content))
                .transition(.opacity)
            }
            HStack(spacing: Self.spacing) {
                home("Settings", "gearshape")
                if content.hasBar { home("Edit Bar", "slider.horizontal.below.rectangle") }
                home("Community", "storefront")
                home("More", "ellipsis")
            }
            .padding(.horizontal, Self.padding)
            .frame(width: Self.width)
            .offset(y: Self.footer(of: content) - Self.home - Self.spacing)
            HStack {
                Text("Quit").frame(width: 44, height: Self.button.height).background(.white.opacity(0.1), in: .capsule)
                Spacer(minLength: 0)
                Text(content.isEditing ? "Done" : "Edit Tiles")
                    .frame(width: Self.button.width, height: Self.button.height)
                    .background(content.isEditing ? Color.blue : .white.opacity(0.1), in: .capsule)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, Self.padding)
            .frame(width: Self.width)
            .offset(y: Self.footer(of: content))
        }
        .frame(
            width: Self.width, height: Self.footer(of: content) + Self.button.height + Self.padding,
            alignment: .topLeading
        )
        .tourPanel(cornerRadius: 24)
        .offset(x: Self.origin.x, y: Self.origin.y)
    }

    private func face(_ tile: StatusMenuTile) -> some View {
        let isOn = content.on.contains(tile)
        return StatusMenuTileFace(tile: tile, tint: tile.tint, isOn: isOn, accessory: {
            if !content.isEditing {
                Text(tile == .columnWidth ? "Width" : isOn ? "On" : "Off").opacity(isOn ? 0.9 : 0.6)
            }
        }, title: { StatusMenuTileTitle(text: tile.label) })
            .overlay(alignment: .topTrailing) {
                if content.isEditing {
                    Image(systemName: "minus.circle.fill").font(.system(size: 17)).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .gray).offset(x: 6, y: -6)
                }
            }
    }

    private func home(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(height: 18)
            Text(title).font(.system(size: 11, weight: .semibold))
        }
        .frame(maxWidth: .infinity).frame(height: Self.home)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
    }
}
