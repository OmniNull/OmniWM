// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPinnable: ViewModifier {
    static let gutter: CGFloat = 26

    let block: SettingsBlock?
    let display: OutputId?
    @Environment(\.settingsPins) private var pins
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let isPinned = block.map { pins?.isPinned($0, on: display) == true } == true
        content
            .padding(.trailing, Self.gutter)
            .overlay(alignment: .topTrailing) {
                if let pins, let block {
                    Button { withAnimation(.snappy) { pins.toggle(block, on: display) } } label: {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 12))
                            .foregroundStyle(
                                isPinned ? AnyShapeStyle(.tint) : AnyShapeStyle(isHovered ? .secondary : .tertiary)
                            )
                            .frame(width: Self.gutter, height: 28, alignment: .trailing)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(isPinned ? "Unpin it" : "Pin it to the first tab")
                }
            }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
            .contextMenu {
                if let pins, let block {
                    Button(isPinned ? "Unpin" : "Pin") {
                        withAnimation(.snappy) { pins.toggle(block, on: display) }
                    }
                }
            }
    }
}
