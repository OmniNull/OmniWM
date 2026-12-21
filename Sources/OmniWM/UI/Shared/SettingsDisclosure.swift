// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsDisclosure<Accessory: View, Content: View>: View {
    private let title: Text
    private let accessibilityLabel: Text
    private let externalExpansion: Binding<Bool>?
    private let accessory: Accessory
    private let content: () -> Content

    @State private var localExpansion = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: Text,
        accessibilityLabel: Text? = nil,
        isExpanded: Binding<Bool>? = nil,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel ?? title
        externalExpansion = isExpanded
        self.content = content
        self.accessory = accessory()
    }

    private var expansion: Binding<Bool> {
        externalExpansion ?? $localExpansion
    }

    var body: some View {
        HStack(spacing: 12) {
            toggle
            accessory
        }
        if expansion.wrappedValue {
            content()
                .transition(.opacity)
        }
    }

    private var toggle: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                expansion.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                chevron
                title
                Spacer(minLength: 0)
            }
            .padding(Self.hitOutset)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
        }
        .buttonStyle(.plain)
        .padding(-Self.hitOutset)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(expansion.wrappedValue ? Text("Expanded") : Text("Collapsed"))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(isHovered ? .primary : .secondary)
            .rotationEffect(.degrees(expansion.wrappedValue ? 90 : 0))
            .frame(width: 18, height: 18)
            .background(
                Color.primary.opacity(isHovered ? 0.14 : 0.07),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .accessibilityHidden(true)
    }

    private static var hitOutset: CGFloat {
        8
    }
}

extension SettingsDisclosure where Accessory == EmptyView {
    init(
        _ title: LocalizedStringKey,
        isExpanded: Binding<Bool>? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(title: Text(title), isExpanded: isExpanded, content: content, accessory: { EmptyView() })
    }
}
