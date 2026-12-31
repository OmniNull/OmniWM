// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarEditGap: Equatable {
    static let slot = "omniwm/edit-gap"

    var name: String?
    var size: CGSize = .zero
    var place: BarPlace?
    let order: BarOrder
    var projected: [WorkspaceBarShellWidget]?
    var pictures: [String: NSImageView] = [:]

    func project(_ slots: inout [WorkspaceBarShellWidget], in lane: ShellLane) {
        guard let name else { return }
        if !ShellConfig.showsIndicators(name), let old = slots.firstIndex(where: { $0.id == name }) {
            slots.remove(at: old)
        }
        guard let place, place.lane == lane else { return }
        let after = order[lane].dropFirst(place.index)
        let index = slots.firstIndex { after.contains($0.id) } ?? slots.count
        slots.insert(WorkspaceBarShellWidget(
            id: Self.slot, size: size, lane: lane, priority: Int.min + 1
        ), at: index)
    }
}

struct BarEditGapView: View {
    let size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6)
        shape.fill(Color.blue.opacity(0.2))
            .overlay { shape.strokeBorder(.blue, style: StrokeStyle(lineWidth: 2, dash: [4, 2])) }
            .frame(idealWidth: size.width, idealHeight: size.height)
            .background {
                ShellWidgetSlot(
                    widget: WorkspaceBarShellWidget(id: BarEditGap.slot, size: size, lane: .leading),
                    view: nil, cuttable: true
                )
            }
            .clipped()
    }
}
