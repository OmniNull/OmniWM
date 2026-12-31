// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMCatalog
import SwiftUI

struct CommunityBoard: View {
    static let spacing: CGFloat = 12
    static let rowHeight: CGFloat = 146
    private static let narrowestColumn: CGFloat = 150

    struct Block: Identifiable {
        let listing: CommunityListing
        let frame: CGRect

        var id: CommunityListing.ID {
            listing.id
        }
    }

    struct Plan {
        let blocks: [Block]
        let size: CGSize

        @MainActor
        init(_ listings: [CommunityListing], in width: CGFloat) {
            let slots = CommunityBoard.slots(for: listings, in: width)
            blocks = zip(listings, slots).map { Block(listing: $0, frame: CommunityBoard.frame(of: $1, in: width)) }
            size = CGSize(width: width, height: CommunityBoard.height(of: slots))
        }
    }

    let store: CommunityStore
    let plan: Plan
    let visible: ClosedRange<CGFloat>

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(width: plan.size.width, height: plan.size.height)
            ForEach(shown) { block in
                CommunityBlock(store: store, listing: block.listing, size: block.frame.size)
                    .frame(width: block.frame.width, height: block.frame.height)
                    .offset(x: block.frame.minX, y: block.frame.minY)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
        }
    }

    private var shown: [Block] {
        plan.blocks.filter { $0.frame.maxY > visible.lowerBound && $0.frame.minY < visible.upperBound }
    }

    static func columnCount(in width: CGFloat) -> Int {
        max(3, Int((width + spacing) / (narrowestColumn + spacing)))
    }

    static func slots(for listings: [CommunityListing], in width: CGFloat) -> [SettingsGrid.Slot] {
        SettingsGrid.slots(spans: listings.map(span), columns: columnCount(in: width), step: 1)
    }

    static func span(of listing: CommunityListing) -> SettingsGrid.Span {
        switch listing.blockPicture?.size {
        case .small: return .init(columns: 1, rows: 1)
        case .medium: return .init(columns: 2, rows: 1)
        case .large: return .init(columns: 2, rows: 2)
        case nil: break
        }
        guard listing.kind == .style else { return .init(columns: 1, rows: 1) }
        guard !listing.isAtTheSide else { return .init(columns: 1, rows: 2) }
        return .init(columns: CommunityLook.own(listing)?.isWide == true ? 3 : 2, rows: 1)
    }

    static func frame(of slot: SettingsGrid.Slot, in width: CGFloat) -> CGRect {
        let columns = CGFloat(columnCount(in: width))
        let column = (width - spacing * (columns - 1)) / columns
        return CGRect(
            x: CGFloat(slot.column) * (column + spacing), y: CGFloat(slot.row) * (rowHeight + spacing),
            width: length(slot.span.columns, of: column), height: length(slot.span.rows, of: rowHeight)
        )
    }

    static func height(of slots: [SettingsGrid.Slot]) -> CGFloat {
        length(slots.map(\.rows.upperBound).max() ?? 0, of: rowHeight)
    }

    private static func length(_ count: Int, of each: CGFloat) -> CGFloat {
        max(0, CGFloat(count) * (each + spacing) - spacing)
    }
}

extension CommunityListing {
    var isAtTheSide: Bool {
        kind == .style && tags.contains("vertical")
    }
}
