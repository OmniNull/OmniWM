// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct MenuDivider: View {
    var body: some View {
        Divider()
            .padding(.horizontal, 8)
            .frame(height: 9)
    }
}

struct MenuInfoRow: View {
    let icon: String
    let label: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                .frame(width: 16)
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
    }
}

enum StatusMenuRowCue {
    case none
    case highlight
    case focusRing

    init(
        showsFocusRing: Bool,
        isFocused: @autoclosure () -> Bool,
        isHovered: @autoclosure () -> Bool,
        isBranchHighlighted: Bool = false,
        ringsFocus: Bool = false
    ) {
        if showsFocusRing, isFocused() {
            self = ringsFocus ? .focusRing : .highlight
        } else if isBranchHighlighted || (!showsFocusRing && isHovered()) {
            self = .highlight
        } else {
            self = .none
        }
    }
}

struct MenuActionRow: View {
    let icon: String
    let label: String
    var isExternal = false
    let action: @MainActor () -> Void

    @Environment(\.statusMenuDismiss) private var dismissMenu
    @Environment(\.statusMenuFocus) private var focus
    @Environment(\.statusMenuShowsFocusRing) private var showsFocusRing
    @Environment(\.statusMenuKeyboardUse) private var noteKeyboardUse
    @Environment(\.statusMenuControlHover) private var controlHover
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var isFocused: Bool {
        focus?.wrappedValue == .action(label)
    }

    var body: some View {
        let cue = StatusMenuRowCue(
            showsFocusRing: showsFocusRing,
            isFocused: isFocused,
            isHovered: isEnabled && isHovered
        )
        let highlighted = cue == .highlight
        Button {
            activate()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(highlighted ? .white : Color(nsColor: .secondaryLabelColor))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(highlighted ? .white : Color(nsColor: .labelColor))
                Spacer(minLength: 0)
                if isExternal {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(trailingColor(highlighted: highlighted))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focusEffectDisabled()
        .modifier(StatusMenuFocusModifier(item: .action(label)) { hovered in
            isHovered = hovered
            controlHover(hovered)
        })
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(highlighted ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
        .onKeyPress(keys: [.return, .space]) { press in
            guard isEnabled, StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers) else { return .ignored }
            noteKeyboardUse()
            activate()
            return .handled
        }
    }

    private func activate() {
        dismissMenu(then: action)
    }

    private func trailingColor(highlighted: Bool) -> Color {
        highlighted ? .white : Color(nsColor: .tertiaryLabelColor)
    }
}

struct MenuToggleRow: View {
    let icon: String
    let label: String
    @Binding var isOn: Bool

    @Environment(MotionPolicy.self) private var motionPolicy
    @Environment(\.statusMenuFocus) private var focus
    @Environment(\.statusMenuShowsFocusRing) private var showsFocusRing
    @Environment(\.statusMenuKeyboardUse) private var noteKeyboardUse
    @Environment(\.statusMenuControlHover) private var controlHover
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var isFocused: Bool {
        focus?.wrappedValue == .action(label)
    }

    var body: some View {
        let cue = StatusMenuRowCue(
            showsFocusRing: showsFocusRing,
            isFocused: isFocused,
            isHovered: isEnabled && isHovered
        )
        let highlighted = cue == .highlight
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(highlighted ? .white : Color(nsColor: .secondaryLabelColor))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(highlighted ? .white : Color(nsColor: .labelColor))
                Spacer(minLength: 0)
                switchTrack(highlighted: highlighted)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focusEffectDisabled()
        .modifier(StatusMenuFocusModifier(item: .action(label)) { hovered in
            isHovered = hovered
            controlHover(hovered)
        })
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(highlighted ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
        .onKeyPress(keys: [.return, .space]) { press in
            guard isEnabled, StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers) else { return .ignored }
            noteKeyboardUse()
            isOn.toggle()
            return .handled
        }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
    }

    private func switchTrack(highlighted: Bool) -> some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(
                    isOn
                        ? Color(nsColor: .systemGreen).opacity(highlighted ? 1.0 : 0.95)
                        : Color.primary.opacity(highlighted ? 0.30 : 0.22)
                )
            Circle()
                .fill(.white)
                .shadow(color: .black.opacity(0.18), radius: 1.8, y: 0.6)
                .padding(2)
        }
        .frame(width: 42, height: 22)
        .animation(motionPolicy.animationsEnabled ? .easeOut(duration: 0.14) : nil, value: isOn)
    }
}
