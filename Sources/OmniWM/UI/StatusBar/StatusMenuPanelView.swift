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

struct StatusMenuFocusStop: Equatable, Sendable {
    let item: StatusMenuFocusItem
    var row: Int?
}

enum StatusMenuFocusNavigation {
    enum Direction {
        case up, down, left, right, next, previous

        var isBackwards: Bool {
            switch self {
            case .up,
                 .left,
                 .previous: true
            case .down,
                 .right,
                 .next: false
            }
        }
    }

    static let buttonsRow = -1
    static let footerRow = -2
    static let shelfRows = 1000

    static func entryFocus(on page: StatusMenuPage, order: [StatusMenuFocusStop]) -> StatusMenuFocusItem? {
        page == .root ? .menu : order.first?.item
    }

    static func focus(
        _ item: StatusMenuFocusItem?, keptIn order: [StatusMenuFocusStop], on page: StatusMenuPage
    ) -> StatusMenuFocusItem? {
        guard let item else { return entryFocus(on: page, order: order) }
        return item == .menu || order.contains { $0.item == item } ? item : .menu
    }

    static func move(
        _ direction: Direction, from item: StatusMenuFocusItem?, in order: [StatusMenuFocusStop]
    ) -> StatusMenuFocusItem? {
        guard let index = order.firstIndex(where: { $0.item == item }) else {
            if direction == .left || direction == .right { return nil }
            return direction.isBackwards ? order.last?.item : order.first?.item
        }
        let step = direction.isBackwards ? -1 : 1
        let next: Int? = switch direction {
        case .next,
             .previous: (index + step + order.count) % order.count
        case .left,
             .right: beside(index, step: step, in: order)
        case .up,
             .down: across(index, step: step, in: order)
        }
        return next.flatMap { $0 == index ? nil : order[$0].item }
    }

    private static func beside(_ index: Int, step: Int, in order: [StatusMenuFocusStop]) -> Int? {
        let other = index + step
        guard let row = order[index].row, order.indices.contains(other), order[other].row == row else { return nil }
        return other
    }

    private static func across(_ index: Int, step: Int, in order: [StatusMenuFocusStop]) -> Int {
        let from = row(around: index, in: order)
        let next = ((step > 0 ? from.upperBound : from.lowerBound - 1) + order.count) % order.count
        let target = row(around: next, in: order)
        let share = from.count > 1 ? Double(index - from.lowerBound) / Double(from.count - 1) : 0
        return target.lowerBound + Int((share * Double(target.count - 1)).rounded())
    }

    private static func row(around index: Int, in order: [StatusMenuFocusStop]) -> Range<Int> {
        guard let row = order[index].row else { return index ..< index + 1 }
        var start = index, end = index + 1
        while start > 0, order[start - 1].row == row { start -= 1 }
        while end < order.count, order[end].row == row { end += 1 }
        return start ..< end
    }

    static func focus(
        afterPointerLeaves item: StatusMenuFocusItem, focused: StatusMenuFocusItem?, keyboardOwnsSelection: Bool
    ) -> StatusMenuFocusItem? {
        !keyboardOwnsSelection && focused == item ? .menu : focused
    }
}

enum StatusMenuFocusItem: Hashable, Sendable {
    case menu
    case action(String)
    case control(StatusMenuControl)
}

struct StatusMenuControlHoverAction: Sendable {
    static let ignored = Self { _ in }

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
    @Entry var statusMenuControlHover = StatusMenuControlHoverAction.ignored
    @Entry var statusMenuShowsFocusRing = false
    @Entry var statusMenuKeyboardUse = StatusMenuKeyboardUseAction(handler: {})
}

struct StatusMenuFocusOrder: PreferenceKey {
    static let defaultValue: [StatusMenuFocusStop] = []

    static func reduce(value: inout [StatusMenuFocusStop], nextValue: () -> [StatusMenuFocusStop]) {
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
    @Environment(\.statusMenuFocusRow) private var row

    func body(content: Content) -> some View {
        Group {
            if let focus {
                content.focused(focus, equals: item)
            } else {
                content
            }
        }
        .preference(key: StatusMenuFocusOrder.self, value: isEnabled ? [.init(item: item, row: row)] : [])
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
    let branch: StatusMenuBranchActions
    let onSubmenuEnter: () -> Void
    let onFocusHoveredPanel: () -> Void
    let onFocusMove: () -> Void
    let onCloseSubmenu: () -> Void
    let onContentSizeChange: (CGSize) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.statusMenuDismiss) private var dismissMenu
    @FocusState private var focusedItem: StatusMenuFocusItem?
    @State private var focusOrder: [StatusMenuFocusStop] = []

    var body: some View {
        content
            .padding(.horizontal, page == .root ? 12 : statusMenuScrollGutter)
            .frame(width: page.width)
            .fixedSize(horizontal: false, vertical: true)
            .coordinateSpace(.named(StatusMenuPage.root))
            .background {
                let shape = RoundedRectangle(cornerRadius: page.cornerRadius, style: .continuous)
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
            .environment(\.statusMenuBranch, branch)
            .environment(\.statusMenuControlHover, StatusMenuControlHoverAction { hovered in
                if page == .root { branch.hover(nil, hovered) }
            })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                onContentSizeChange(size)
            }
            .onHover { hovered in
                if page.takesKeyboard, hovered { onSubmenuEnter() }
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
                if page == .root, presentation.rootFocusRequest != nil {
                    focusedItem = .action("More")
                } else if focusedItem == nil || focusedItem == .menu {
                    focusedItem = focusOrder.first?.item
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
                if press.key == .leftArrow, page != .root {
                    onCloseSubmenu()
                    return .handled
                }
                if press.key == .rightArrow, page == .root, focusedItem == .action("More") {
                    branch.open(.more, true)
                    return .handled
                }
                guard !focusOrder.isEmpty else { return .ignored }
                let direction: StatusMenuFocusNavigation.Direction = switch press.key {
                case .upArrow: .up
                case .downArrow: .down
                case .leftArrow: .left
                case .rightArrow: .right
                default: isBackTab ? .previous : .next
                }
                if let next = StatusMenuFocusNavigation.move(direction, from: focusedItem, in: focusOrder) {
                    focusedItem = next
                    onFocusMove()
                }
                return .handled
            }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .root: StatusMenuHomeView(model: model, presentation: presentation)
        case .more: StatusMenuMoreView(sections: model.moreSections)
        case let .explanation(tile): StatusMenuExplanationView(tile: tile)
        }
    }
}
