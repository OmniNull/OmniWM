// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct StatusMenuEntry: Identifiable {
    enum Kind {
        case action(@MainActor () -> Void)
        case toggle(Binding<Bool>)
        case note
    }

    let title: String
    let icon: String
    var isExternal = false
    var isEnabled = true
    let kind: Kind

    var id: String {
        title
    }
}

struct StatusMenuMoreView: View {
    let sections: [[StatusMenuEntry]]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, entries in
                if index > 0 { MenuDivider() }
                ForEach(entries) { row($0) }
            }
        }
        .padding(.vertical, statusMenuVerticalInset)
    }

    @ViewBuilder
    private func row(_ entry: StatusMenuEntry) -> some View {
        switch entry.kind {
        case let .action(action):
            MenuActionRow(
                icon: entry.icon, label: entry.title, isExternal: entry.isExternal, action: action
            )
            .disabled(!entry.isEnabled)
        case let .toggle(isOn): MenuToggleRow(icon: entry.icon, label: entry.title, isOn: isOn)
        case .note: MenuInfoRow(icon: entry.icon, label: entry.title)
        }
    }
}

struct StatusMenuExplanationView: View {
    let tile: StatusMenuTile

    @Environment(MotionPolicy.self) private var motionPolicy

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case let .control(control) = tile {
                StatusMenuControlPreviewView(
                    preview: control.preview, animationsEnabled: motionPolicy.animationsEnabled
                )
                .frame(width: 96, height: 96)
                .frame(maxWidth: .infinity)
            }
            Text(tile.name).font(.system(size: 13, weight: .semibold))
            Text(tile.explanation)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(tile)
    }
}

extension StatusMenuTile {
    var name: String {
        switch self {
        case let .control(control): control.name
        case .columnWidth: "Window Width"
        }
    }

    var explanation: String {
        switch self {
        case let .control(control): control.explanation
        case .columnWidth: "Makes the window you’re in narrower or wider, by the same step as your shortcuts."
        }
    }
}
