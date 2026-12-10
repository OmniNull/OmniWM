// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct MenuHeader: View {
    private var appVersion: String {
        Bundle.main.appDisplayVersion ?? "0.3.1"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 28))
                .renderingMode(.template)
                .foregroundStyle(Color(nsColor: .labelColor))
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("OmniWM")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    Circle()
                        .fill(Color(nsColor: .systemGreen))
                        .frame(width: 6, height: 6)
                }
                Text("v\(appVersion)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
    }
}

struct MenuSectionLabel: View {
    let text: String

    var body: some View {
        HStack {
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 24, alignment: .bottom)
        .padding(.bottom, 2)
    }
}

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
        isBranchHighlighted: Bool = false
    ) {
        if showsFocusRing, isFocused() {
            self = .focusRing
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
    var showChevron = false
    var isExternal = false
    var isDestructive = false
    var dismissesMenu = true
    var isExpanded: Bool?
    var isBranchHighlighted = false
    var iconTint: Color?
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
            isHovered: isEnabled && isHovered,
            isBranchHighlighted: isBranchHighlighted
        )
        let highlighted = cue == .highlight
        Button {
            activate()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(iconColor(highlighted: highlighted))
                    .frame(width: 16)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(labelColor(highlighted: highlighted))
                Spacer(minLength: 0)
                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(trailingColor(highlighted: highlighted))
                }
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
                .fill(backgroundColor(highlighted: highlighted))
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
        .overlay {
            if cue == .focusRing {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
        }
        .onKeyPress(keys: [.return, .space]) { press in
            guard isEnabled, StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers) else { return .ignored }
            noteKeyboardUse()
            activate()
            return .handled
        }
        .accessibilityValue(
            isExpanded == true ? "Expanded" : "Collapsed",
            isEnabled: isExpanded != nil
        )
    }

    private func activate() {
        if dismissesMenu {
            dismissMenu(then: action)
        } else {
            action()
        }
    }

    private func backgroundColor(highlighted: Bool) -> Color {
        guard highlighted else { return .clear }
        return isDestructive
            ? Color(nsColor: .systemRed).opacity(0.14)
            : Color(nsColor: .selectedContentBackgroundColor)
    }

    private func iconColor(highlighted: Bool) -> Color {
        if isDestructive, highlighted { return Color(nsColor: .systemRed) }
        return highlighted ? .white : iconTint ?? Color(nsColor: .secondaryLabelColor)
    }

    private func labelColor(highlighted: Bool) -> Color {
        if isDestructive, highlighted { return Color(nsColor: .systemRed) }
        return highlighted ? .white : Color(nsColor: .labelColor)
    }

    private func trailingColor(highlighted: Bool) -> Color {
        highlighted && !isDestructive ? .white : Color(nsColor: .tertiaryLabelColor)
    }
}

struct MenuToggleTile: View {
    let control: StatusMenuControl
    @Binding var isOn: Bool
    var onHoverChanged: (StatusMenuControl, Bool) -> Void = { _, _ in }
    var onFocusChanged: (StatusMenuControl, Bool) -> Void = { _, _ in }

    @Environment(MotionPolicy.self) private var motionPolicy
    @Environment(\.statusMenuFocus) private var focus
    @Environment(\.statusMenuShowsFocusRing) private var showsFocusRing
    @Environment(\.statusMenuKeyboardUse) private var noteKeyboardUse
    @Environment(\.statusMenuControlHover) private var controlHover
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    private var isFocused: Bool {
        focus?.wrappedValue == .control(control)
    }

    var body: some View {
        let cue = StatusMenuRowCue(showsFocusRing: showsFocusRing, isFocused: isFocused, isHovered: isHovered)
        let highlighted = cue == .highlight
        Button {
            isOn.toggle()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: control.icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(iconColor(highlighted: highlighted))
                    .frame(height: 20)
                Text(control.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(labelColor)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable()
        .focusEffectDisabled()
        .modifier(StatusMenuFocusModifier(item: .control(control)) { hovered in
            isHovered = hovered
            controlHover(hovered)
            onHoverChanged(control, hovered)
        })
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(fillColor(highlighted: highlighted))
        }
        .overlay {
            if cue == .focusRing {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary, lineWidth: 2)
                    .padding(-3)
            }
        }
        .onKeyPress(keys: [.return, .space]) { press in
            guard isEnabled, StatusMenuKeyboardPolicy.acceptsModifiers(press.modifiers) else { return .ignored }
            noteKeyboardUse()
            isOn.toggle()
            return .handled
        }
        .onChange(of: isFocused) { _, focused in
            onFocusChanged(control, focused)
        }
        .animation(motionPolicy.animationsEnabled ? .easeOut(duration: 0.12) : nil, value: isOn)
        .accessibilityLabel(control.accessibilityName)
        .accessibilityHint(control.explanation)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
    }

    private func fillColor(highlighted: Bool) -> Color {
        isOn
            ? Color(nsColor: .controlAccentColor).opacity(highlighted ? 1.0 : 0.9)
            : Color.primary.opacity(highlighted ? 0.14 : 0.08)
    }

    private func iconColor(highlighted: Bool) -> Color {
        if isOn { return .white }
        return highlighted ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor)
    }

    private var labelColor: Color {
        isOn ? .white : Color(nsColor: .labelColor)
    }
}

struct StatusMenuControlHelpCard: View {
    let control: StatusMenuControl?

    @Environment(MotionPolicy.self) private var motionPolicy

    var body: some View {
        ZStack {
            if let control {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(control.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(nsColor: .labelColor))
                        Text(control.explanation)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    StatusMenuControlPreviewView(
                        preview: control.preview,
                        animationsEnabled: motionPolicy.animationsEnabled
                    )
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                }
                .id(control.id)
                .transition(.opacity)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    Text("Hover or focus a control to learn what it does.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
            }
        }
        .padding(10)
        .frame(height: 100)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        }
        .animation(motionPolicy.animationsEnabled ? .easeOut(duration: 0.12) : nil, value: control?.id)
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
        .overlay {
            if cue == .focusRing {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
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
