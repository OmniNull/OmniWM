// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarIslandPage: View {
    let controller: WMController
    let navigation: SettingsNavigationModel
    @State private var desktop: ShellDesktopEditor

    init(controller: WMController, navigation: SettingsNavigationModel) {
        self.controller = controller
        self.navigation = navigation
        _desktop = State(initialValue: controller.workspaceBarManager.desktopEditor(for: controller))
    }

    var body: some View {
        let context = SettingsControlContext(
            settings: desktop.settings, controller: controller, undo: navigation.undo
        )
        BarPartPage(
            title: "Island", text: "A small surface at the top that opens up for media, calendar and more.",
            groups: groups, desktop: desktop, context: context, navigation: navigation,
            picture: { IslandPicture(desktop: desktop, width: $0) },
            rows: { rows(for: $0, context: context) },
            footer: { _ in EmptyView() }
        )
    }

    private var groups: [SettingsGroup] {
        let hasIsland = desktop.island != nil
        let options = desktop.islandRootOptions
        var groups = [Self.on, Self.content]
        if hasIsland { groups.append(Self.place) }
        if Self.lookKeys(in: desktop).contains(where: { options[$0] != nil }) { groups.append(Self.look) }
        if Self.clickKeys.contains(where: { options[$0] != nil }) { groups.append(Self.clicks) }
        if ShellDesktopEditor.islandMotionKeys.contains(where: { options[$0] != nil }) { groups.append(Self.movement) }
        if desktop.island?.sizing == .fixed { groups.append(Self.size) }
        return groups
    }

    @ViewBuilder private func rows(for group: SettingsGroup, context: SettingsControlContext) -> some View {
        switch group {
        case Self.content: IslandContentRows(desktop: desktop, context: context, navigation: navigation)
        case Self.place: IslandPlaceRows(desktop: desktop, context: context)
        case Self.look: IslandOptionRows(desktop: desktop, context: context, keys: Self.lookKeys(in: desktop))
        case Self.clicks: IslandOptionRows(desktop: desktop, context: context, keys: Self.clickKeys)
        case Self.movement:
            IslandOptionRows(desktop: desktop, context: context, keys: ShellDesktopEditor.islandMotionKeys)
        case Self.size: IslandSizeRows(desktop: desktop, context: context)
        default: EmptyView()
        }
    }

    private static func lookKeys(in desktop: ShellDesktopEditor) -> [String] {
        ShellDesktopEditor.islandAppearanceKeys + desktop.islandStyleOptionKeys.filter { $0 != "regions" }
    }

    private static let clickKeys = ShellDesktopEditor.islandActionKeys + ShellDesktopEditor.islandHoverKeys
}

extension BarIslandPage {
    static var groups: [SettingsGroup] {
        [on, content, place, look, clicks, movement, size]
    }

    static let on = SettingsGroup(title: "Show the island", icon: "capsule.fill", tint: .coral, toggle: .islandOn)
    static let content = SettingsGroup(
        title: "What’s in it", icon: "square.grid.2x2", tint: .purple, otherAnchors: ["Island Widgets"]
    )
    static let place = SettingsGroup(
        title: "Where it shows", icon: "display", tint: .mint, otherAnchors: ["Island Place"]
    )
    static let look = SettingsGroup(title: "Look", icon: "paintbrush", tint: .orange, otherAnchors: ["Island Look"])
    static let clicks = SettingsGroup(
        title: "Clicks, hover and swipes", icon: "cursorarrow.click", tint: .blue, otherAnchors: ["Island Clicks"],
        isFolded: true
    )
    static let movement = SettingsGroup(
        title: "Movement", icon: "water.waves", tint: .yellow, otherAnchors: ["Island Movement"], isFolded: true
    )
    static let size = SettingsGroup(
        title: "Room it can take", icon: "arrow.up.left.and.arrow.down.right", tint: .mint,
        otherAnchors: ["Island Size"], isFolded: true
    )
}

private struct IslandPicture: View {
    private static let closedWidth: CGFloat = 480

    let desktop: ShellDesktopEditor
    let width: CGFloat
    @State private var isOpen = false

    var body: some View {
        if let config = desktop.snapshot?.config, let island = config.island {
            VStack(spacing: 12) {
                BarPartPicture(
                    desktop: desktop, config: config, surface: .island(expanded: isOpen), edge: .top,
                    size: CGSize(width: width, height: width * 0.5),
                    zoom: isOpen ? nil : min(1, width / (island.sizing == .display ? 2 : 1) / Self.closedWidth)
                )
                Picker("Preview", selection: $isOpen) {
                    Text("Closed").tag(false)
                    Text("Open").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }
}

private struct IslandPlaceRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext

    var body: some View {
        let displays = desktop.islandPlace("displays", { $0.displays.rawValue }, fallback: "notch")
        let named = context.withUndoName("Island Displays")
        SettingsControlRow(title: "Show it on", field: displays, context: named) {
            SettingsChipsControl(field: displays, context: named, choices: [
                SettingsChoice(value: "all", label: "All displays"), SettingsChoice(
                    value: "main",
                    label: "Main display"
                ),
                SettingsChoice(value: "notch", label: "Displays with a notch")
            ])
        }
        let fullScreen = desktop.islandPlace("fullscreen", { $0.fullscreen.rawValue }, fallback: "hide")
            .map(get: { $0 == "show" }, set: { $0 = $1 ? "show" : "hide" })
        let title = "Show it in full screen"
        SettingsControlRow(title: title, field: fullScreen, context: context.withUndoName("Island in Full Screen")) {
            SettingsSwitchControl(
                title: title, field: fullScreen, context: context.withUndoName("Island in Full Screen")
            )
        }
    }
}

private struct IslandSizeRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext

    var body: some View {
        row("Widest", desktop.islandPlace("width", { Double($0.width) }, fallback: 0))
        row("Tallest", desktop.islandPlace("height", { Double($0.height) }, fallback: 0))
        SettingsCaption("The style draws inside this. It doesn’t change the notch.")
    }

    private func row(_ title: String, _ field: SettingsField<Double>) -> some View {
        let named = context.withUndoName("Island Size")
        return SettingsControlRow(title: title, field: field, context: named) {
            SettingsNumberField(
                title: title, field: field, context: named,
                range: SettingsNumberRange(range: 1 ... 8192, step: 1, unit: "pt"), digits: 4
            )
        }
    }
}

private struct IslandOptionRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let keys: [String]

    var body: some View {
        ForEach(keys, id: \.self) { key in
            if let option = desktop.islandRootOptions[key] {
                let field = desktop.islandOption(key, option), named = context.withUndoName(option.title)
                if ShellDesktopEditor.islandActionKeys.contains(key) {
                    action(option.title, field, named)
                } else {
                    ShellOptionRow(key: key, option: option, field: field, context: named)
                }
            }
        }
    }

    private func action(
        _ title: String, _ field: ShellDesktopEditor.OptionField, _ context: SettingsControlContext
    ) -> some View {
        let choice = field.map(
            get: { if case let .string(text)? = $0 { text } else { "none" } }, set: { $0 = .string($1) }
        )
        let widgets = desktop.islandComponents.filter(\.enabled).map {
            SettingsChoice(value: "component:" + $0.id, label: "Shows \(desktop.componentTitle($0.id))")
        }
        return SettingsControlRow(title: title, field: choice, context: context) {
            SettingsMenuControl(field: choice, context: context, choices: Self.actions + widgets).frame(width: 210)
        }
    }

    private static let actions = [
        SettingsChoice(value: "toggle", label: "Opens or closes it"), SettingsChoice(
            value: "expand",
            label: "Opens it"
        ),
        SettingsChoice(value: "collapse", label: "Closes it"), SettingsChoice(value: "next", label: "Next widget"),
        SettingsChoice(value: "previous", label: "Previous widget"),
        SettingsChoice(value: "settings", label: "Opens its settings"), SettingsChoice(value: "none", label: "Nothing")
    ]
}
