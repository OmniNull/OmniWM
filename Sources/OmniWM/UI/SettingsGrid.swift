// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsGrid: Layout {
    static let spacing: CGFloat = 16
    static let narrowestColumn: CGFloat = 226
    static let blockColumns = 2
    private static let idealWidth: CGFloat = 1000

    let rowHeight: CGFloat

    struct Span: Hashable {
        var columns = 1
        var rows = 1
    }

    fileprivate struct SpanKey: LayoutValueKey {
        static let defaultValue = Span()
    }

    struct Slot: Equatable {
        let row: Int
        let column: Int
        let span: Span

        var rows: Range<Int> {
            row ..< row + span.rows
        }
    }

    struct Cache {
        fileprivate var width: CGFloat?
        fileprivate var slots: [Slot] = []
    }

    func makeCache(subviews _: Subviews) -> Cache {
        Cache()
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let proposed = proposal.width ?? Self.idealWidth
        let width = proposed.isFinite ? proposed : Self.idealWidth
        let rows = slots(in: width, subviews: subviews, cache: &cache).map { $0.row + $0.span.rows }.max() ?? 0
        return CGSize(width: width, height: Self.length(of: rows, each: rowHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (subview, slot) in zip(subviews, slots(in: bounds.width, subviews: subviews, cache: &cache)) {
            let frame = Self.frame(of: slot, in: bounds.width, rowHeight: rowHeight)
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size)
            )
        }
    }

    func explicitAlignment(
        of _: HorizontalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews,
        cache _: inout Cache
    ) -> CGFloat? {
        nil
    }

    func explicitAlignment(
        of _: VerticalAlignment, in _: CGRect, proposal _: ProposedViewSize, subviews _: Subviews, cache _: inout Cache
    ) -> CGFloat? {
        nil
    }

    private func slots(in width: CGFloat, subviews: Subviews, cache: inout Cache) -> [Slot] {
        if cache.width != width {
            cache.slots = Self.slots(spans: subviews.map { $0[SpanKey.self] }, columns: Self.columnCount(in: width))
            cache.width = width
        }
        return cache.slots
    }

    static func columnCount(in width: CGFloat) -> Int {
        blockColumns * Int(min(4, max(2, (width + spacing) / (narrowestColumn + spacing))))
    }

    static func columnWidth(in width: CGFloat) -> CGFloat {
        let columns = CGFloat(columnCount(in: width))
        return max(0, (width - spacing * (columns - 1)) / columns)
    }

    static func slots(spans: [Span], columns: Int, step blockColumns: Int = blockColumns) -> [Slot] {
        var taken: [[Bool]] = []
        var firstOpen = 0
        return spans.map { span in
            let span = Span(columns: min(span.columns, columns), rows: span.rows)
            while firstOpen < taken.count, !taken[firstOpen].contains(false) { firstOpen += 1 }
            var row = firstOpen
            while true {
                while taken.count < row + span.rows { taken.append(Array(repeating: false, count: columns)) }
                let rows = row ..< row + span.rows
                let step = span.columns < blockColumns ? 1 : blockColumns
                let column = stride(from: 0, through: columns - span.columns, by: step).first { column in
                    rows.allSatisfy { !taken[$0][column ..< column + span.columns].contains(true) }
                }
                if let column {
                    for row in rows {
                        for column in column ..< column + span.columns { taken[row][column] = true }
                    }
                    return Slot(row: row, column: column, span: span)
                }
                row += 1
            }
        }
    }

    static func size(of span: Span, in width: CGFloat, rowHeight: CGFloat) -> CGSize {
        CGSize(
            width: length(of: min(span.columns, columnCount(in: width)), each: columnWidth(in: width)),
            height: length(of: span.rows, each: rowHeight)
        )
    }

    static func frame(of slot: Slot, in width: CGFloat, rowHeight: CGFloat) -> CGRect {
        CGRect(
            origin: CGPoint(
                x: CGFloat(slot.column) * (columnWidth(in: width) + spacing),
                y: CGFloat(slot.row) * (rowHeight + spacing)
            ),
            size: size(of: slot.span, in: width, rowHeight: rowHeight)
        )
    }

    private static func length(of count: Int, each: CGFloat) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * each + CGFloat(count - 1) * spacing
    }

    struct DropTargets {
        let width: CGFloat
        private let centers: [CGPoint]

        init(for item: Int, spans: [Span], in width: CGFloat, rowHeight: CGFloat) {
            self.width = width
            let columns = SettingsGrid.columnCount(in: width)
            var others = spans
            let span = others.remove(at: item)
            centers = (0 ... others.count).map { position in
                var order = others
                order.insert(span, at: position)
                let slot = SettingsGrid.slots(spans: order, columns: columns)[position]
                let frame = SettingsGrid.frame(of: slot, in: width, rowHeight: rowHeight)
                return CGPoint(x: frame.midX, y: frame.midY)
            }
        }

        func center(of position: Int) -> CGPoint {
            centers[position]
        }

        func position(at center: CGPoint, from current: Int, home: Int?) -> Int {
            func distance(_ position: Int) -> CGFloat {
                hypot(centers[position].x - center.x, centers[position].y - center.y)
            }
            let nearest = centers.indices.reduce(current) { distance($1) < distance($0) ? $1 : $0 }
            guard let home, centers[home] == centers[nearest] else { return nearest }
            return home
        }
    }
}

extension View {
    func settingsGridSpan(_ span: SettingsGrid.Span) -> some View {
        layoutValue(key: SettingsGrid.SpanKey.self, value: span)
    }
}
