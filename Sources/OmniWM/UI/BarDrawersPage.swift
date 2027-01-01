// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarDrawersPage: View {
    let controller: WMController
    let navigation: SettingsNavigationModel
    @State private var desktop: ShellDesktopEditor
    @State private var selection: String?
    @State private var isAdding = false
    @State private var plan = NewDrawer()

    init(controller: WMController, navigation: SettingsNavigationModel) {
        self.controller = controller
        self.navigation = navigation
        _desktop = State(initialValue: controller.workspaceBarManager.desktopEditor(for: controller))
    }

    private var drawer: ShellDrawerConfig? {
        guard !isAdding else { return nil }
        return selection.flatMap(desktop.drawer) ?? desktop.drawers.first
    }

    var body: some View {
        let context = SettingsControlContext(
            settings: desktop.settings, controller: controller, undo: navigation.undo
        )
        BarPartPage(
            title: "Drawers", text: "Panels that slide out from the edge of the screen, with widgets of their own.",
            groups: groups, desktop: desktop, context: context, navigation: navigation,
            picture: { DrawerPicture(desktop: desktop, drawer: drawer ?? plan.drawer, width: $0) { choice } },
            rows: { rows(for: $0, context: context) },
            footer: { group in if group == Self.look, let drawer { end(of: drawer, context: context) } }
        )
        .onChange(of: navigation.route.itemID, initial: true) { _, id in if let id { show(id) } }
    }

    private var groups: [SettingsGroup] {
        guard desktop.snapshot != nil else { return [] }
        guard let drawer else { return [Self.new] }
        return ShellDrawerName.editable(drawer.id) ? Self.groups : [Self.locked]
    }

    @ViewBuilder private func rows(for group: SettingsGroup, context: SettingsControlContext) -> some View {
        if let drawer {
            switch group {
            case Self.locked: SettingsCaption("Its name has a period in it, so it can only be changed in shell.luau.")
            case Self.edge:
                let field = desktop.drawerField("edge", of: drawer.id) { $0.edge.rawValue }
                    .map(get: { $0.flatMap(ShellDrawerConfig.Edge.init) ?? .right }, set: { $0 = $1.rawValue })
                DrawerEdgePicker(field: field, context: context.withUndoName("Drawer Edge"))
            case Self.widgets: DrawerWidgetList(desktop: desktop, context: context, drawer: drawer).id(drawer.id)
            case Self.opening:
                DrawerOpeningRows(desktop: desktop, context: context, navigation: navigation, drawer: drawer)
            case Self.look:
                let field = desktop.drawerField("chrome", of: drawer.id, \.chrome).map(
                    get: { $0 != false },
                    set: { $0 = $1 }
                )
                let title = "Background behind the widgets"
                SettingsControlRow(title: title, field: field, context: context.withUndoName("Drawer Background")) {
                    SettingsSwitchControl(
                        title: title, field: field, context: context.withUndoName("Drawer Background")
                    )
                }
            default: EmptyView()
            }
        } else {
            NewDrawerRows(
                desktop: desktop, context: context, plan: $plan, cancel: desktop.drawers.isEmpty ? nil : { show(nil) },
                done: show
            )
        }
    }

    @ViewBuilder private var choice: some View {
        if !desktop.barEnabled, !desktop.islandEnabled {
            SettingsCaption("Turn on the bar or the island to use drawers.")
        }
        if !desktop.drawers.isEmpty {
            HStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(desktop.drawers, id: \.id) { item in
                            Button { show(item.id) } label: {
                                SettingsChip(
                                    title: ShellBarLayout.title(of: item.id),
                                    isSelected: item.id == drawer?.id
                                )
                            }
                        }
                    }
                    .fixedSize()
                    Menu {
                        ForEach(desktop.drawers, id: \.id) { item in
                            Button(ShellBarLayout.title(of: item.id)) { show(item.id) }
                        }
                    } label: {
                        SettingsMenuLabel(text: drawer.map { ShellBarLayout.title(of: $0.id) } ?? "Drawers")
                    }
                }
                Button {
                    plan = NewDrawer()
                    withAnimation(.snappy) { isAdding = true }
                } label: {
                    Image(systemName: "plus").fontWeight(.semibold).frame(width: 30, height: 26)
                        .foregroundStyle(isAdding ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .background(
                            isAdding ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)),
                            in: .rect(cornerRadius: 8)
                        )
                        .contentShape(.rect)
                }
                .help("Add a drawer")
            }
            .buttonStyle(.plain)
        }
    }

    private func end(of drawer: ShellDrawerConfig, context: SettingsControlContext) -> some View {
        let title = ShellBarLayout.title(of: drawer.id)
        return HStack {
            Spacer()
            if desktop.isStyleDrawer(drawer.id) {
                Button {
                    Task {
                        await desktop.editDrawers("Reset \(title)", undo: context.undo) { configuration, style in
                            try await configuration.reset(table: "drawer." + drawer.id, profile: style)
                        }
                    }
                } label: { Label("As the Style Wants", systemImage: "arrow.counterclockwise") }
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    Task {
                        await desktop.editDrawers("Delete \(title)", undo: context.undo) { configuration, style in
                            try await configuration.deleteDrawer(drawer.id, profile: style)
                        }
                    }
                } label: { Label("Delete \(title)", systemImage: "minus.circle") }
                    .foregroundStyle(SettingsTint.coral.color)
            }
        }
        .buttonStyle(.plain)
        .fontWeight(.medium)
        .padding(.horizontal, 6)
    }

    private func show(_ id: String?) {
        withAnimation(.snappy) {
            selection = id
            isAdding = false
        }
    }
}

extension BarDrawersPage {
    static var groups: [SettingsGroup] {
        [edge, widgets, opening, look]
    }

    static let edge = SettingsGroup(
        title: "Where it comes from", icon: "rectangle.righthalf.inset.filled", tint: .mint,
        otherAnchors: ["Drawer Edge"]
    )
    static let widgets = SettingsGroup(
        title: "What’s in it", icon: "square.grid.2x2", tint: .purple, otherAnchors: ["Drawer Widgets"]
    )
    static let opening = SettingsGroup(
        title: "How it opens", icon: "cursorarrow.rays", tint: .blue, otherAnchors: ["Drawer Opening"]
    )
    static let look = SettingsGroup(title: "Look", icon: "paintbrush", tint: .orange, otherAnchors: ["Drawer Look"])
    static let locked = SettingsGroup(title: "This drawer", icon: "lock", tint: .orange)
    static let new = SettingsGroup(title: "A new drawer", icon: "plus.rectangle.portrait", tint: .mint)
}

private struct DrawerPicture<Choice: View>: View {
    let desktop: ShellDesktopEditor
    let drawer: ShellDrawerConfig
    let width: CGFloat
    @ViewBuilder let choice: Choice

    var body: some View {
        VStack(spacing: 12) {
            if !drawer.widgets.isEmpty, let config = desktop.previewConfig(of: drawer) {
                BarPartPicture(
                    desktop: desktop, config: config, surface: .drawer(drawer.id), edge: drawer.edge,
                    size: CGSize(width: width, height: width * 0.6)
                )
                .id(drawer.id)
            }
            choice
        }
        .frame(maxWidth: .infinity)
    }
}

struct DrawerEdgePicker: View {
    let field: SettingsField<ShellDrawerConfig.Edge>
    let context: SettingsControlContext

    var body: some View {
        SettingsPictureChoicesControl(field: field, context: context, choices: ShellDrawerConfig.Edge.allCases.map {
            SettingsChoice(value: $0, label: $0.rawValue.capitalized)
        }) { edge, isSelected in
            let ink: AnyShapeStyle = isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)
            let isLevel = edge == .top || edge == .bottom
            RoundedRectangle(cornerRadius: 5).strokeBorder(ink.opacity(0.6), lineWidth: 1.5)
                .overlay(alignment: edge.alignment) {
                    RoundedRectangle(cornerRadius: 2.5).fill(ink)
                        .frame(width: isLevel ? 26 : 11, height: isLevel ? 9 : 22).padding(3)
                }
                .frame(width: 54, height: 34)
        }
    }
}
