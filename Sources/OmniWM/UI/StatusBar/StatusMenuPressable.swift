// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct StatusMenuPressable<Content: View>: View {
    let item: StatusMenuFocusItem
    let cornerRadius: CGFloat
    var isBranchHighlighted = false
    let press: () -> Void
    @ViewBuilder let content: (_ isHighlighted: Bool) -> Content

    @Environment(\.statusMenuFocus) private var focus
    @Environment(\.statusMenuShowsFocusRing) private var showsFocusRing
    @Environment(\.statusMenuKeyboardUse) private var noteKeyboardUse
    @Environment(\.statusMenuControlHover) private var controlHover
    @Environment(\.statusMenuBranch) private var branch
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var isFocused: Bool {
        focus?.wrappedValue == item
    }

    var body: some View {
        let cue = StatusMenuRowCue(
            showsFocusRing: showsFocusRing, isFocused: isFocused, isHovered: isEnabled && isHovered,
            isBranchHighlighted: isBranchHighlighted, ringsFocus: true
        )
        Button(action: press) { content(cue == .highlight) }
            .buttonStyle(.plain)
            .focusable()
            .focusEffectDisabled()
            .modifier(StatusMenuFocusModifier(item: item) { hovered in
                isHovered = hovered
                controlHover(hovered)
            })
            .overlay {
                if cue == .focusRing {
                    RoundedRectangle(cornerRadius: cornerRadius + 3, style: .continuous)
                        .strokeBorder(Color.primary, lineWidth: 2)
                        .padding(-3)
                }
            }
            .onKeyPress(keys: [.return, .space]) { pressed in
                guard isEnabled, StatusMenuKeyboardPolicy.acceptsModifiers(pressed.modifiers) else { return .ignored }
                noteKeyboardUse()
                press()
                return .handled
            }
            .onChange(of: isFocused && showsFocusRing) { _, isShown in
                if case .control = item { controlHover(isShown) }
                else if isShown { branch.hover(nil, true) }
            }
    }
}
