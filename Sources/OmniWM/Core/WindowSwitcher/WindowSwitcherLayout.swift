// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct WindowSwitcherLayout: Equatable {
    enum Arrangement: Equatable {
        case grid(usualColumns: Int)
        case list
        case strip
    }

    struct Shape: Equatable {
        let tile: CGSize
        let picture: CGSize
        let spacing: CGSize
        let margin: CGFloat
        let header: CGFloat
        let footer: CGFloat
        let smallestWidth: CGFloat
        let arrangement: Arrangement
    }

    static let screenMargin: CGFloat = 32
    static let tileInset: CGFloat = 7
    static let stripMargin: CGFloat = 16

    let count: Int
    let shape: Shape
    let tile: CGSize
    let columns: Int
    let size: CGSize
    let viewport: CGRect
    let content: CGSize

    static func shape(of look: WindowSwitcherLook, hasPictures: Bool) -> Shape {
        switch look {
        case .picture:
            let picture = hasPictures ? CGSize(width: 212, height: 129) : CGSize(width: 200, height: 73)
            return Shape(
                tile: CGSize(width: picture.width + 2 * tileInset, height: picture.height + tileInset + 53),
                picture: picture, spacing: CGSize(width: 4, height: 9), margin: 21, header: 97, footer: 77,
                smallestWidth: 640, arrangement: .grid(usualColumns: 5)
            )
        case .name:
            return Shape(
                tile: hasPictures ? CGSize(width: 640, height: 55) : CGSize(width: 540, height: 47),
                picture: CGSize(width: 72, height: 44), spacing: CGSize(width: 0, height: 2), margin: 11, header: 12,
                footer: 75, smallestWidth: 0, arrangement: .list
            )
        case .place:
            return Shape(
                tile: CGSize(width: 96, height: 104), picture: .zero, spacing: .zero, margin: 10, header: 10,
                footer: 10, smallestWidth: 320, arrangement: .strip
            )
        }
    }

    init(look: WindowSwitcherLook, count: Int, screen: CGSize, hasPictures: Bool, showsFooter: Bool) {
        self.count = count
        let shape = Self.shape(of: look, hasPictures: hasPictures)
        self.shape = shape
        let available = CGSize(
            width: screen.width - 2 * Self.screenMargin,
            height: screen.height - 2 * Self.screenMargin
        )
        let chrome = shape.header + (showsFooter ? shape.footer : shape.margin)
        tile = shape.arrangement == .list
            ? CGSize(width: min(shape.tile.width, available.width - 2 * shape.margin), height: shape.tile.height)
            : shape.tile
        let columns = Self.columns(for: count, in: available, chrome: chrome, shape: shape)
        self.columns = columns
        let rows = CGFloat(max(1, (count + columns - 1) / columns))
        content = CGSize(
            width: CGFloat(columns) * (tile.width + shape.spacing.width) - shape.spacing.width,
            height: rows * (tile.height + shape.spacing.height) - shape.spacing.height
        )
        let width = min(available.width, max(shape.smallestWidth, content.width + 2 * shape.margin)).rounded()
        let height = min(content.height, max(tile.height, available.height - chrome))
        size = CGSize(width: width, height: (height + chrome).rounded())
        let shownWidth = min(content.width, shape.arrangement == .strip ? width - 2 * shape.margin : width)
        viewport = CGRect(
            x: ((width - shownWidth) / 2).rounded(), y: shape.header, width: shownWidth, height: height
        )
    }

    private static func columns(for count: Int, in available: CGSize, chrome: CGFloat, shape: Shape) -> Int {
        switch shape.arrangement {
        case .list: return 1
        case .strip: return max(1, count)
        case let .grid(usualColumns):
            let widest = max(1, Int(
                (available.width - 2 * shape.margin + shape.spacing.width)
                    / (shape.tile.width + shape.spacing.width)
            ))
            let most = min(widest, max(1, count))
            let height = available.height - chrome + shape.spacing.height
            let rows = max(1, Int(height / (shape.tile.height + shape.spacing.height)))
            return min(most, max(usualColumns, (count + rows - 1) / rows))
        }
    }

    func origin(on screen: CGRect) -> CGPoint {
        CGPoint(
            x: (screen.midX - size.width / 2).rounded(),
            y: shape.arrangement == .strip
                ? screen.minY + Self.stripMargin : (screen.midY - size.height / 2).rounded()
        )
    }

    func frame(at index: Int) -> CGRect {
        CGRect(
            x: CGFloat(index % columns) * (tile.width + shape.spacing.width),
            y: CGFloat(index / columns) * (tile.height + shape.spacing.height),
            width: tile.width, height: tile.height
        )
    }

    func index(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.y >= 0 else { return nil }
        let column = Int(point.x / (tile.width + shape.spacing.width))
        let index = Int(point.y / (tile.height + shape.spacing.height)) * columns + column
        return column < columns && index < count && frame(at: index).contains(point) ? index : nil
    }
}
