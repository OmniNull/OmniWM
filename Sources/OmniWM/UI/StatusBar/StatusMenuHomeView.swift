// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct StatusMenuNotice: Identifiable {
    let title: String
    let icon: String
    let button: String?
    let tint: SettingsTint
    let action: @MainActor () -> Void

    var id: String {
        title
    }

    var colors: [Color] {
        let end: SettingsTint = switch tint {
        case .orange: .coral
        case .coral: .pink
        default: .blue
        }
        return [tint.color, end.color]
    }
}

struct StatusMenuNoticeStrip: View {
    let notice: StatusMenuNotice

    @Environment(\.statusMenuDismiss) private var dismissMenu

    var body: some View {
        if let button = notice.button {
            StatusMenuPressable(
                item: .action(notice.title), cornerRadius: 16, press: { dismissMenu(then: notice.action) },
                content: { isHighlighted in
                    strip {
                        Text(button)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 11)
                            .frame(height: 24)
                            .background(.white.opacity(isHighlighted ? 0.3 : 0.16), in: .capsule)
                            .fixedSize()
                    }
                }
            )
        } else {
            strip { EmptyView() }
        }
    }

    private func strip(@ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: notice.icon).font(.system(size: 16, weight: .semibold)).frame(width: 24)
            Text(notice.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
            Spacer(minLength: 0)
            trailing()
        }
        .foregroundStyle(.white)
        .padding(.leading, 11)
        .padding(.trailing, 10)
        .frame(minHeight: 44)
        .background(
            .linearGradient(colors: notice.colors, startPoint: .leading, endPoint: .trailing),
            in: .rect(cornerRadius: 16)
        )
        .environment(\.colorScheme, .light)
        .contentShape(.rect(cornerRadius: 16))
    }
}

struct StatusMenuHomeView: View {
    let model: StatusMenuModel
    let presentation: StatusMenuPresentation

    @Environment(\.statusMenuDismiss) private var dismissMenu
    @State private var showsAll = false
    @State private var isEditing = false

    var body: some View {
        let switches = model.switches
        VStack(spacing: 9) {
            ForEach(model.notices) { StatusMenuNoticeStrip(notice: $0) }
            if !switches.isEmpty {
                StatusMenuTileGrid(model: model, switches: switches, showsAll: showsAll, isEditing: isEditing)
                if isEditing {
                    StatusMenuTileShelf(model: model, tiles: switches.others)
                } else if !switches.otherControls.isEmpty {
                    allSwitches
                }
            }
            Group {
                StatusMenuHomeButtons(model: model, presentation: presentation)
                footer(canEdit: !switches.isEmpty)
            }
            .environment(\.statusMenuControlHover, .ignored)
        }
        .padding(.vertical, 12)
    }

    private var allSwitches: some View {
        StatusMenuPressable(
            item: .action("All Switches"),
            cornerRadius: 7,
            press: { showsAll.toggle() },
            content: { isHighlighted in
                HStack(spacing: 6) {
                    Text(showsAll ? "Fewer Switches" : "All Switches").font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showsAll ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(isHighlighted ? .primary : .secondary)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .contentShape(.rect)
            }
        )
        .padding(.vertical, -2)
    }

    private func footer(canEdit: Bool) -> some View {
        HStack(spacing: 0) {
            StatusMenuSmallButton(title: "Quit", item: .action("Quit OmniWM")) { dismissMenu { model.quit() } }
            Spacer(minLength: 0)
            if canEdit {
                StatusMenuSmallButton(
                    title: isEditing ? "Done" : "Edit Tiles", item: .action("Edit Tiles"), isProminent: isEditing
                ) {
                    isEditing.toggle()
                    showsAll = false
                }
            }
        }
        .environment(\.statusMenuFocusRow, StatusMenuFocusNavigation.footerRow)
        .overlay {
            HStack(spacing: 5) {
                Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 14)).renderingMode(.template)
                Text("OmniWM \(Bundle.main.appVersion ?? "")").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 2)
    }
}

struct StatusMenuSmallButton: View {
    let title: String
    let item: StatusMenuFocusItem
    var isProminent = false
    let action: () -> Void

    var body: some View {
        StatusMenuPressable(
            item: item, cornerRadius: 11, press: action,
            content: { isHighlighted in
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isProminent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, 11)
                    .frame(height: 22)
                    .background(
                        isProminent
                            ? AnyShapeStyle(Color.accentColor.opacity(isHighlighted ? 0.85 : 1))
                            : AnyShapeStyle(.primary.opacity(isHighlighted ? 0.16 : 0.08)),
                        in: .capsule
                    )
                    .contentShape(.capsule)
            }
        )
    }
}

struct StatusMenuHomeButtons: View {
    let model: StatusMenuModel
    let presentation: StatusMenuPresentation

    @Environment(\.statusMenuDismiss) private var dismissMenu
    @Environment(\.statusMenuBranch) private var branch

    var body: some View {
        let actions = model.homeActions, hasMore = model.hasMore
        if hasMore || !actions.isEmpty {
            HStack(spacing: 8) {
                ForEach(actions) { action in
                    StatusMenuPressable(
                        item: .action(action.title), cornerRadius: 14, press: { dismissMenu(then: action.run) },
                        content: { face(action.title, icon: action.icon, badge: action.badge, isHighlighted: $0) }
                    )
                }
                if hasMore { more }
            }
            .environment(\.statusMenuFocusRow, StatusMenuFocusNavigation.buttonsRow)
        }
    }

    private var more: some View {
        StatusMenuPressable(
            item: .action("More"), cornerRadius: 14, isBranchHighlighted: presentation.showsBranchHighlight(.more),
            press: { branch.open(.more, true) },
            content: { face("More", icon: "ellipsis", isHighlighted: $0) }
        )
        .modifier(StatusMenuBranch(page: .more))
    }

    private func face(_ title: String, icon: String, badge: Int = 0, isHighlighted: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .frame(height: 18)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .background(.tint, in: .capsule)
                            .offset(x: 11, y: -4)
                    }
                }
            Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .background(.primary.opacity(isHighlighted ? 0.14 : 0.06), in: .rect(cornerRadius: 14))
        .contentShape(.rect(cornerRadius: 14))
    }
}
