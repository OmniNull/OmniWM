// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation
import SwiftUI

enum StatusMenuKeyboardPolicy {
    private static let shortcutModifiers: EventModifiers = [.command, .control, .option, .shift]

    static func acceptsModifiers(_ modifiers: EventModifiers, allowingShift: Bool = false) -> Bool {
        modifiers.isDisjoint(with: shortcutModifiers.subtracting(allowingShift ? .shift : []))
    }
}

enum StatusMenuFocusNavigation {
    static func entryFocus(on page: StatusMenuPage, order: [StatusMenuFocusItem]) -> StatusMenuFocusItem? {
        page == .root ? .menu : order.first
    }

    static func focus(
        _ item: StatusMenuFocusItem?,
        keptIn order: [StatusMenuFocusItem],
        on page: StatusMenuPage
    ) -> StatusMenuFocusItem? {
        guard let item else { return entryFocus(on: page, order: order) }
        return item == .menu || order.contains(item) ? item : .menu
    }

    static func step(
        from item: StatusMenuFocusItem?,
        in order: [StatusMenuFocusItem],
        backwards: Bool
    ) -> StatusMenuFocusItem? {
        guard let item, let index = order.firstIndex(of: item) else { return backwards ? order.last : order.first }
        return order[(index + (backwards ? -1 : 1) + order.count) % order.count]
    }

    static func move(
        from item: StatusMenuFocusItem?,
        in order: [StatusMenuFocusItem],
        backwards: Bool
    ) -> StatusMenuFocusItem? {
        let next = step(from: item, in: order, backwards: backwards)
        return next == item ? nil : next
    }

    static func focus(
        afterPointerLeaves item: StatusMenuFocusItem,
        focused: StatusMenuFocusItem?,
        keyboardOwnsSelection: Bool
    ) -> StatusMenuFocusItem? {
        !keyboardOwnsSelection && focused == item ? .menu : focused
    }
}

enum StatusMenuPage: CaseIterable, Hashable, Sendable {
    case root
    case advanced
    case diagnostics
    case help

    var title: String {
        switch self {
        case .root: "OmniWM"
        case .advanced: "Advanced"
        case .diagnostics: "Diagnostics"
        case .help: "Help & Links"
        }
    }

    var icon: String {
        switch self {
        case .root: "menubar.rectangle"
        case .advanced: "slider.horizontal.3"
        case .diagnostics: "stethoscope"
        case .help: "questionmark.circle"
        }
    }

    var menuItem: StatusMenuItem? {
        switch self {
        case .root: nil
        case .advanced: .advanced
        case .diagnostics: .diagnostics
        case .help: .helpLinks
        }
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

enum StatusMenuFocusItem: Hashable, Sendable {
    case menu
    case action(String)
    case control(StatusMenuControl)
}

struct StatusMenuControlHoverAction: Sendable {
    let handler: @MainActor (Bool) -> Void

    @MainActor
    func callAsFunction(_ hovered: Bool) {
        handler(hovered)
    }
}

struct StatusMenuKeyboardUseAction: Sendable {
    let handler: @MainActor () -> Void

    @MainActor
    func callAsFunction() {
        handler()
    }
}

struct StatusMenuHoverFocusAction: Sendable {
    let handler: @MainActor (StatusMenuFocusItem, Bool) -> Void

    @MainActor
    func callAsFunction(_ item: StatusMenuFocusItem, hovered: Bool) {
        handler(item, hovered)
    }

    @MainActor
    func resumePointerFocus(
        _ phase: HoverPhase, over item: StatusMenuFocusItem, isEnabled: Bool, keyboardOwnsSelection: Bool,
        onHover: (Bool) -> Void
    ) {
        guard case .active = phase, isEnabled, keyboardOwnsSelection else { return }
        onHover(true)
        handler(item, true)
    }
}

extension EnvironmentValues {
    @Entry var statusMenuFocus: FocusState<StatusMenuFocusItem?>.Binding?
    @Entry var statusMenuFocusHoveredItem = StatusMenuHoverFocusAction(handler: { _, _ in })
    @Entry var statusMenuControlHover = StatusMenuControlHoverAction(handler: { _ in })
    @Entry var statusMenuShowsFocusRing = false
    @Entry var statusMenuKeyboardUse = StatusMenuKeyboardUseAction(handler: {})
}

struct StatusMenuFocusOrder: PreferenceKey {
    static let defaultValue: [StatusMenuFocusItem] = []

    static func reduce(value: inout [StatusMenuFocusItem], nextValue: () -> [StatusMenuFocusItem]) {
        value.append(contentsOf: nextValue())
    }
}

struct StatusMenuFocusModifier: ViewModifier {
    let item: StatusMenuFocusItem
    let onHover: (Bool) -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.statusMenuFocus) private var focus
    @Environment(\.statusMenuFocusHoveredItem) private var focusHoveredItem
    @Environment(\.statusMenuShowsFocusRing) private var showsFocusRing

    func body(content: Content) -> some View {
        Group {
            if let focus {
                content.focused(focus, equals: item)
            } else {
                content
            }
        }
        .preference(key: StatusMenuFocusOrder.self, value: isEnabled ? [item] : [])
        .onHover { hovered in
            onHover(hovered)
            if isEnabled {
                focusHoveredItem(item, hovered: hovered)
            }
        }
        .onContinuousHover { phase in
            focusHoveredItem.resumePointerFocus(
                phase, over: item, isEnabled: isEnabled, keyboardOwnsSelection: showsFocusRing, onHover: onHover
            )
        }
    }
}

struct StatusMenuPanelView: View {
    private static let backTab = SwiftUI.KeyEquivalent("\u{19}")

    let model: StatusMenuModel
    let page: StatusMenuPage
    let presentation: StatusMenuPresentation
    let onOpenSubmenu: (StatusMenuPage, Bool) -> Void
    let onHoverSubmenu: (StatusMenuPage?, Bool) -> Void
    let onSubmenuRowFrame: (StatusMenuPage, CGRect) -> Void
    let onSubmenuEnter: () -> Void
    let onFocusHoveredPanel: () -> Void
    let onFocusMove: () -> Void
    let onCloseSubmenu: () -> Void
    let onContentSizeChange: (CGSize) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.statusMenuDismiss) private var dismissMenu
    @FocusState private var focusedItem: StatusMenuFocusItem?
    @State private var focusOrder: [StatusMenuFocusItem] = []

    var body: some View {
        VStack(spacing: 0) {
            if page == .root {
                StatusMenuPrimaryView(model: model)
                if model.hasVisiblePageRows {
                    ForEach(
                        StatusMenuPage.allCases.filter { page in
                            guard page != .root, let item = page.menuItem else { return false }
                            return model.isMenuItemVisible(item)
                        },
                        id: \.self
                    ) { destination in
                        MenuActionRow(
                            icon: destination.icon,
                            label: destination.title,
                            showChevron: true,
                            dismissesMenu: false,
                            isExpanded: presentation.expandedPage == destination,
                            isBranchHighlighted: presentation.showsBranchHighlight(destination)
                        ) {
                            onOpenSubmenu(destination, true)
                        }
                        .environment(\.statusMenuControlHover, StatusMenuControlHoverAction { hovered in
                            onHoverSubmenu(destination, hovered)
                        })
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .named(StatusMenuPage.root))
                        } action: { frame in
                            onSubmenuRowFrame(destination, frame)
                        }
                    }
                    MenuDivider()
                }
                StatusMenuFooterView(model: model)
            } else {
                pageContent
            }
        }
        .padding(.bottom, statusMenuVerticalInset)
        .padding(.horizontal, statusMenuScrollGutter)
        .frame(width: statusMenuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .coordinateSpace(.named(StatusMenuPage.root))
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.regular, in: shape).clipShape(shape)
            }
            if reduceTransparency || colorSchemeContrast == .increased {
                shape.strokeBorder(
                    Color.primary.opacity(colorSchemeContrast == .increased ? 0.45 : 0.16),
                    lineWidth: colorSchemeContrast == .increased ? 1 : 0.5
                )
            }
        }
        .background {
            Color.clear
                .focusable()
                .focusEffectDisabled()
                .focused($focusedItem, equals: .menu)
                .accessibilityHidden(true)
        }
        .environment(\.statusMenuFocus, $focusedItem)
        .environment(\.statusMenuFocusHoveredItem, StatusMenuHoverFocusAction { item, hovered in
            if hovered {
                onFocusHoveredPanel()
                focusedItem = item
            } else if presentation.hasKeyboard(page) {
                let remaining = StatusMenuFocusNavigation.focus(
                    afterPointerLeaves: item,
                    focused: focusedItem,
                    keyboardOwnsSelection: presentation.showsFocusRing
                )
                if remaining != focusedItem { focusedItem = remaining }
            }
        })
        .environment(\.statusMenuShowsFocusRing, presentation.showsFocusRing)
        .environment(\.statusMenuKeyboardUse, StatusMenuKeyboardUseAction { [presentation] in
            presentation.noteKeyboardUse()
        })
        .environment(\.statusMenuControlHover, StatusMenuControlHoverAction { hovered in
            if page == .root {
                onHoverSubmenu(nil, hovered)
            }
        })
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            onContentSizeChange(size)
        }
        .onHover { hovered in
            if page != .root, hovered {
                onSubmenuEnter()
            }
        }
        .onPreferenceChange(StatusMenuFocusOrder.self) { items in
            focusOrder = items
            guard presentation.hasKeyboard(page) else { return }
            let kept = StatusMenuFocusNavigation.focus(focusedItem, keptIn: items, on: page)
            if kept != focusedItem { focusedItem = kept }
        }
        .onAppear {
            if presentation.hasKeyboard(page) {
                focusedItem = StatusMenuFocusNavigation.entryFocus(on: page, order: focusOrder)
            }
        }
        .onChange(of: presentation.focusGeneration) { _, _ in
            guard presentation.hasKeyboard(page) else { return }
            if page == .root, let destination = presentation.rootFocusRequest {
                focusedItem = .action(destination.title)
            } else if focusedItem == nil || focusedItem == .menu {
                focusedItem = focusOrder.first
            }
        }
        .onKeyPress(keys: [.return, .space]) { press in
            guard focusedItem == .menu, StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers) else {
                return .ignored
            }
            dismissMenu.dismiss()
            return .handled
        }
        .onKeyPress(keys: [.tab, Self.backTab, .upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            let isBackTab = press.key == Self.backTab || (press.key == .tab && press.modifiers.contains(.shift))
            guard StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers, allowingShift: isBackTab) else {
                return .ignored
            }
            presentation.noteKeyboardUse()
            if press.key == .leftArrow {
                guard page != .root else { return .ignored }
                onCloseSubmenu()
                return .handled
            }
            if press.key == .rightArrow {
                guard page == .root,
                      let destination = StatusMenuPage.allCases.first(where: {
                          $0 != .root && focusedItem == .action($0.title)
                      })
                else { return .ignored }
                onOpenSubmenu(destination, true)
                return .handled
            }
            guard !focusOrder.isEmpty else { return .ignored }
            let backwards = press.key == .upArrow || isBackTab
            if let next = StatusMenuFocusNavigation.move(from: focusedItem, in: focusOrder, backwards: backwards) {
                focusedItem = next
                onFocusMove()
            }
            return .handled
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .root: EmptyView()
        case .advanced: StatusMenuAdvancedView(model: model)
        case .diagnostics: StatusMenuDiagnosticsView(model: model)
        case .help: StatusMenuHelpLinksView(model: model)
        }
    }
}
