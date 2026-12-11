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
        highlightedBranch == page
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
    let handler: @MainActor (StatusMenuFocusItem) -> Void

    @MainActor
    func callAsFunction(_ item: StatusMenuFocusItem) {
        handler(item)
    }
}

extension EnvironmentValues {
    @Entry var statusMenuFocus: FocusState<StatusMenuFocusItem?>.Binding?
    @Entry var statusMenuFocusHoveredItem = StatusMenuHoverFocusAction(handler: { _ in })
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
            if hovered, isEnabled {
                focusHoveredItem(item)
            }
        }
    }
}

struct StatusMenuPanelView: View {
    let model: StatusMenuModel
    let page: StatusMenuPage
    let presentation: StatusMenuPresentation
    let onOpenSubmenu: (StatusMenuPage, Bool) -> Void
    let onHoverSubmenu: (StatusMenuPage?, Bool) -> Void
    let onSubmenuRowFrame: (StatusMenuPage, CGRect) -> Void
    let onSubmenuEnter: () -> Void
    let onFocusHoveredPanel: () -> Void
    let onCloseSubmenu: () -> Void
    let onContentSizeChange: (CGSize) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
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
        .coordinateSpace(name: StatusMenuPage.root)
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
        .environment(\.statusMenuFocus, $focusedItem)
        .environment(\.statusMenuFocusHoveredItem, StatusMenuHoverFocusAction { item in
            onFocusHoveredPanel()
            focusedItem = item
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
            if presentation.hasKeyboard(page), focusedItem.map({ !items.contains($0) }) ?? true {
                focusedItem = items.first
            }
        }
        .onAppear {
            if presentation.hasKeyboard(page) {
                focusedItem = focusOrder.first
            }
        }
        .onChange(of: presentation.focusGeneration) { _, _ in
            guard presentation.hasKeyboard(page) else { return }
            if page == .root, let destination = presentation.rootFocusRequest {
                focusedItem = .action(destination.title)
            } else if focusedItem == nil {
                focusedItem = focusOrder.first
            }
        }
        .onKeyPress(keys: [.tab, .upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers, allowingShift: press.key == .tab)
            else { return .ignored }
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
            let backwards = press.key == .upArrow
                || (press.key == .tab && press.modifiers.contains(.shift))
            let offset = backwards ? -1 : 1
            if let focusedItem, let index = focusOrder.firstIndex(of: focusedItem) {
                self.focusedItem = focusOrder[(index + offset + focusOrder.count) % focusOrder.count]
            } else {
                focusedItem = backwards ? focusOrder.last : focusOrder.first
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
