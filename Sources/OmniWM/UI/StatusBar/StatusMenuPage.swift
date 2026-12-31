// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation
import SwiftUI

enum StatusMenuPage: Hashable, Sendable {
    case root
    case more
    case explanation(StatusMenuTile)

    var width: CGFloat {
        self == .root ? 332 : 268
    }

    var cornerRadius: CGFloat {
        self == .root ? 24 : 16
    }

    var takesKeyboard: Bool {
        self == .more
    }
}

@MainActor
@Observable
final class StatusMenuPresentation {
    var expandedPage: StatusMenuPage?
    var highlightedBranch: StatusMenuPage?
    var rootFocusRequest: StatusMenuPage?
    var focusGeneration = 0
    private(set) var keyboardInSubmenu = false
    private(set) var showsFocusRing = false

    func showsBranchHighlight(_ page: StatusMenuPage) -> Bool {
        highlightedBranch == page && (!showsFocusRing || keyboardInSubmenu)
    }

    func hasKeyboard(_ page: StatusMenuPage) -> Bool {
        keyboardInSubmenu == (page != .root)
    }

    func moveKeyboard(to page: StatusMenuPage) {
        if _keyboardInSubmenu != (page != .root) { keyboardInSubmenu = page != .root }
    }

    func noteKeyboardUse() {
        if !_showsFocusRing { showsFocusRing = true }
    }

    func notePointerUse() {
        if _showsFocusRing { showsFocusRing = false }
    }
}

struct StatusMenuBranchActions: Sendable {
    var open: @MainActor (_ page: StatusMenuPage, _ enterKeyboard: Bool) -> Void = { _, _ in }
    var hover: @MainActor (_ page: StatusMenuPage?, _ isHovered: Bool) -> Void = { _, _ in }
    var place: @MainActor (_ page: StatusMenuPage, _ frame: CGRect) -> Void = { _, _ in }
}

extension EnvironmentValues {
    @Entry var statusMenuBranch = StatusMenuBranchActions()
    @Entry var statusMenuFocusRow: Int?
}

struct StatusMenuBranch: ViewModifier {
    let page: StatusMenuPage?

    @Environment(\.statusMenuBranch) private var branch

    func body(content: Content) -> some View {
        content
            .environment(\.statusMenuControlHover, StatusMenuControlHoverAction { branch.hover(page, $0) })
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .named(StatusMenuPage.root))
            } action: { frame in
                if let page { branch.place(page, frame) }
            }
    }
}
