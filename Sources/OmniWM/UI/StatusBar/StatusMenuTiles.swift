// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct StatusMenuTileFace<Accessory: View, Title: View>: View {
    let tile: StatusMenuTile
    let tint: SettingsTint
    var isOn = false
    var isHighlighted = false
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Image(systemName: tile.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(tint.color))
                    .frame(height: 20)
                Spacer(minLength: 0)
                accessory
            }
            Spacer(minLength: 0)
            title
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 74)
        .background {
            let shape = RoundedRectangle(cornerRadius: 16)
            if isOn { shape.fill(tint.badge).brightness(isHighlighted ? 0.05 : 0) }
            else { shape.fill(.primary.opacity(isHighlighted ? 0.15 : 0.09)) }
        }
        .contentShape(.rect(cornerRadius: 16))
    }
}

struct StatusMenuTileTitle: View {
    let text: String

    var body: some View {
        Text(text).lineLimit(2).minimumScaleFactor(0.88).multilineTextAlignment(.leading)
    }
}

struct StatusMenuSwitchTile: View {
    let spec: ToggleTileSpec
    let explains: Bool

    @Environment(MotionPolicy.self) private var motionPolicy

    var body: some View {
        let tile = StatusMenuTile.control(spec.control), isOn = spec.isOn.wrappedValue
        StatusMenuPressable(
            item: .control(spec.control), cornerRadius: 16, press: { spec.isOn.wrappedValue.toggle() },
            content: { isHighlighted in
                StatusMenuTileFace(
                    tile: tile, tint: spec.control.tint, isOn: isOn, isHighlighted: isHighlighted,
                    accessory: {
                        Text(isOn ? "On" : "Off")
                            .foregroundStyle(isOn ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))
                    },
                    title: { StatusMenuTileTitle(text: tile.label) }
                )
            }
        )
        .accessibilityLabel(spec.control.name)
        .accessibilityHint(spec.control.explanation)
        .accessibilityValue(isOn ? "on" : "off")
        .accessibilityAddTraits(.isToggle)
        .disabled(spec.isHeldOn)
        .modifier(StatusMenuBranch(page: explains ? .explanation(tile) : nil))
        .animation(motionPolicy.animationsEnabled ? .easeOut(duration: 0.12) : nil, value: isOn)
    }
}

struct StatusMenuWidthTile: View {
    let explains: Bool
    let resize: (_ grows: Bool) -> Void

    @Environment(\.statusMenuBranch) private var branch

    var body: some View {
        let page = explains ? StatusMenuPage.explanation(.columnWidth) : nil
        StatusMenuTileFace(
            tile: .columnWidth, tint: .blue, accessory: { Text("Width").foregroundStyle(.secondary) },
            title: {
                HStack(spacing: 6) {
                    button("Narrower", icon: "minus", grows: false)
                    button("Wider", icon: "plus", grows: true)
                }
            }
        )
        .environment(\.statusMenuControlHover, .ignored)
        .onHover { branch.hover(page, $0) }
        .modifier(StatusMenuBranch(page: page))
    }

    private func button(_ name: String, icon: String, grows: Bool) -> some View {
        StatusMenuPressable(
            item: .action(name), cornerRadius: 9, press: { resize(grows) },
            content: { isHighlighted in
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .background(.primary.opacity(isHighlighted ? 0.22 : 0.12), in: .rect(cornerRadius: 9))
                    .contentShape(.rect(cornerRadius: 9))
            }
        )
    }
}

struct StatusMenuEditedTile: View {
    let tile: StatusMenuTile
    let isOn: Bool
    let remove: () -> Void

    var body: some View {
        StatusMenuTileFace(
            tile: tile, tint: tile.tint, isOn: isOn, accessory: { EmptyView() },
            title: { StatusMenuTileTitle(text: tile.label) }
        )
        .overlay(alignment: .topTrailing) {
            StatusMenuPressable(
                item: .action("Remove " + tile.label),
                cornerRadius: 11,
                press: remove,
                content: { isHighlighted in
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 17))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isHighlighted ? Color.red : Color.gray)
                        .contentShape(.circle)
                }
            )
            .offset(x: 6, y: -6)
        }
    }
}

struct StatusMenuTileGrid: View {
    static let columns = 3
    private static let grid = Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)

    let model: StatusMenuModel
    let switches: StatusMenuSwitches
    let showsAll: Bool
    let isEditing: Bool

    var body: some View {
        let explains = model.settings.statusMenu.showControlHelp && !isEditing
        LazyVGrid(columns: Self.grid, spacing: 8) {
            if isEditing {
                ForEach(switches.tiles, id: \.self) { tile in
                    StatusMenuEditedTile(tile: tile, isOn: switches.isOn(tile)) { model.removeTile(tile) }
                        .environment(\.statusMenuFocusRow, (switches.tiles.firstIndex(of: tile) ?? 0) / Self.columns)
                }
                .reorderable()
            } else {
                let tiles = showsAll ? switches.tiles + switches.otherControls : switches.tiles
                ForEach(Array(tiles.enumerated()), id: \.element) { index, tile in
                    face(tile, explains: explains).environment(\.statusMenuFocusRow, index / Self.columns)
                }
            }
        }
        .reorderContainer(for: StatusMenuTile.self, itemID: \.self) {
            model.arrangeTiles($0.applied(to: switches.tiles))
        }
    }

    @ViewBuilder
    private func face(_ tile: StatusMenuTile, explains: Bool) -> some View {
        switch tile {
        case let .control(control):
            if let spec = switches.specs[control] { StatusMenuSwitchTile(spec: spec, explains: explains) }
        case .columnWidth: StatusMenuWidthTile(explains: explains, resize: { model.resizeWindow(grows: $0) })
        }
    }
}

struct StatusMenuTileShelf: View {
    let model: StatusMenuModel
    let tiles: [StatusMenuTile]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(tiles.isEmpty ? "Drag tiles to arrange them." : "Drag tiles to arrange them. Click to add:")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            SettingsFlow(spacing: 6, alignment: .leading) {
                ForEach(tiles, id: \.self) { tile in StatusMenuAddButton(tile: tile) { model.addTile(tile) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

private struct StatusMenuAddButton: View {
    let tile: StatusMenuTile
    let add: () -> Void

    @State private var top: CGFloat = 0

    var body: some View {
        StatusMenuPressable(
            item: .action("Add " + tile.label), cornerRadius: 12, press: add,
            content: { isHighlighted in
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundStyle(.tint)
                    Text(tile.label).font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(.primary.opacity(isHighlighted ? 0.15 : 0.08), in: .capsule)
            }
        )
        .environment(\.statusMenuFocusRow, StatusMenuFocusNavigation.shelfRows + Int(top))
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(StatusMenuPage.root)).minY } action: { top = $0 }
    }
}

extension StatusMenuSwitches {
    @MainActor
    func isOn(_ tile: StatusMenuTile) -> Bool {
        if case let .control(control) = tile { specs[control]?.isOn.wrappedValue == true } else { false }
    }
}

extension StatusMenuTile {
    var tint: SettingsTint {
        if case let .control(control) = self { control.tint } else { .blue }
    }
}

extension StatusMenuControl {
    var tint: SettingsTint {
        switch self {
        case .workspaceBarEnabled,
             .focusCrossesMonitorAtEdge,
             .moveCrossesMonitorAtEdge: .blue
        case .bordersEnabled: .pink
        case .inactiveDimmingEnabled,
             .focusFollowsMouse,
             .hiddenBarEnabled: .purple
        case .preventSleepEnabled,
             .focusFollowsWindowToMonitor: .orange
        case .moveMouseToFocusedWindow,
             .mouseWarpEnabled: .mint
        }
    }
}
