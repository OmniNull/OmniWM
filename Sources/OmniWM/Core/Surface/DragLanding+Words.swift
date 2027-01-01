// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension DragLanding {
    static let putBack = "Let go to put it back"

    static func putBack(_ token: WindowToken, seenIn workspaceId: WorkspaceDescriptor.ID) -> DragLanding {
        DragLanding(token: token, workspaceId: workspaceId, place: .home, frame: .null)
    }

    func words(name: (WindowToken) -> String) -> String {
        switch refusal {
        case .stackIsFull: "Won’t fit in this stack. \(placeWords(name: name))"
        case .cannotSwap: "Can’t swap here. \(Self.putBack)"
        case nil: placeWords(name: name)
        }
    }

    private func placeWords(name: (WindowToken) -> String) -> String {
        switch place {
        case .home: Self.putBack
        case let .beside(window, .left): "Left of \(name(window))"
        case let .beside(window, .right): "Right of \(name(window))"
        case let .beside(window, .up): "Above \(name(window))"
        case let .beside(window, .down): "Below \(name(window))"
        case let .between(first, second): "Between \(name(first)) and \(name(second))"
        case let .swap(window): "Swaps with \(name(window))"
        case let .tab(window): "As a tab with \(name(window))"
        case .side(.left): "Along the left side"
        case .side(.right): "Along the right side"
        case .side(.up): "Along the top"
        case .side(.down): "Along the bottom"
        case .last(.horizontal): "New column at the end"
        case .last(.vertical): "New row at the end"
        case .workspace: "On this display"
        }
    }
}
