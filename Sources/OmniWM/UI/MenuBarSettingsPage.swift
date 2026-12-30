// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MenuBarSettingsPage: View {
    private static let menu = SettingsGroup(
        title: "What’s in the menu", icon: "filemenu.and.selection", tint: .purple,
        keys: [.menuControls, .menuControlHelp, .menuItems], otherAnchors: ["Status Menu"]
    )
    private static let icons = SettingsGroup(
        title: "Icons of other apps", icon: "ellipsis.rectangle", tint: .orange,
        otherAnchors: [
            "Hidden Bar", "Enable Hidden Bar", "Open Full Disk Access Settings", "Apps to Hide", "Hidden Icons Bar",
            "Rehide Delay"
        ],
        isTrailing: true
    )

    static let groups = [
        SettingsGroup(
            title: "Menu bar item", icon: "menubar.arrow.up.rectangle", tint: .blue,
            keys: [
                .statusItem, .statusShows, .statusAllDisplays, .statusBadges, .statusNumber, .statusAppName,
                .statusLayout,
                .statusIcon
            ]
        ),
        menu, icons
    ]

    let settings: SettingsStore
    let controller: WMController
    let navigation: SettingsNavigationModel

    var body: some View {
        SettingsGroupList(
            groups: Self.groups,
            context: SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo),
            navigation: navigation,
            extra: { group in
                if group == Self.menu {
                    SettingsStatusMenuEntries(settings: settings, undo: navigation.undo)
                } else if group == Self.icons {
                    SettingsHiddenIcons(settings: settings, controller: controller)
                }
            },
            after: { _ in EmptyView() }
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

struct SettingsStatusMenuEntries: View {
    let settings: SettingsStore
    let undo: SettingsUndo

    var body: some View {
        if settings.statusMenu.showControls {
            SettingsCaption(
                "Switches in the menu. The menu’s Edit Tiles decides which ones you see first. Taking one out here doesn’t change what it controls."
            )
            SettingsFlow(spacing: 6, alignment: .leading) {
                ForEach(StatusMenuControl.allCases) { control in
                    SettingsToggleChip(title: control.label, icon: control.icon, isOn: visibilityBinding(for: control))
                        .settingsField(.statusMenuHiddenControls, row: control.rawValue)
                }
            }
        }
        if settings.statusMenu.showMenuItems {
            SettingsCaption("Entries in the menu. Quit is always there.")
            SettingsFlow(spacing: 6, alignment: .leading) {
                ForEach(StatusMenuItem.allCases) { item in
                    SettingsToggleChip(title: item.title, icon: item.icon, isOn: menuItemVisibilityBinding(for: item))
                        .settingsField(.statusMenuHiddenMenuItems, row: item.rawValue)
                }
            }
        }
    }

    func visibilityBinding(for control: StatusMenuControl) -> Binding<Bool> {
        visibility(
            control.label, read: { [settings] in !settings.statusMenu.hiddenControls.contains(control.rawValue) },
            write: { [settings] in settings.statusMenu.setControl(control.rawValue, isVisible: $0) }
        )
    }

    func menuItemVisibilityBinding(for item: StatusMenuItem) -> Binding<Bool> {
        visibility(
            item.title, read: { [settings] in !settings.statusMenu.hiddenMenuItems.contains(item.rawValue) },
            write: { [settings] in settings.statusMenu.setMenuItem(item, isVisible: $0) }
        )
    }

    private func visibility(
        _ name: String, read: @escaping @MainActor () -> Bool, write: @escaping @MainActor (Bool) -> Void
    ) -> Binding<Bool> {
        Binding(get: { read() }, set: { next in
            guard read() != next else { return }
            undo.perform(name, capture: { .capture(read, restore: write) }, { write(next) })
        })
    }
}

struct SettingsToggleChip: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .frame(width: 16)
                Text(title).lineLimit(1).foregroundStyle(isOn ? .primary : .tertiary)
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(isOn ? AnyShapeStyle(.tint.opacity(0.2)) : AnyShapeStyle(.clear), in: .capsule)
            .overlay {
                Capsule().strokeBorder(isOn ? AnyShapeStyle(.tint.opacity(0.5)) : AnyShapeStyle(.primary.opacity(0.15)))
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
