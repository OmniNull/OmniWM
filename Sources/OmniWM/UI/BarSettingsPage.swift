// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var desktop: ShellDesktopEditor
    @State private var selection: MonitorOverrideTarget.ID?

    init(settings: SettingsStore, controller: WMController, navigation: SettingsNavigationModel) {
        self.settings = settings
        self.controller = controller
        self.navigation = navigation
        _desktop = State(initialValue: controller.workspaceBarManager.desktopEditor(for: controller))
    }

    var body: some View {
        let choices = desktop.displayChoices
        let shared = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let context = shared.targeting(choices.count > 1 ? choices.first { $0.id == selection } : nil)
        SettingsPageFrame { width in
            VStack(spacing: 20) {
                BarStyleSummary(context: context, desktop: desktop, width: width)
                Divider()
                BarDisplays(context: context, desktop: desktop, choices: choices, selection: $selection, width: width)
                Spacer(minLength: 0)
            }
            .disabled(desktop.isSwitching)
        } list: {
            VStack(spacing: 14) {
                BarProblems(desktop: desktop)
                SettingsGroupList(
                    groups: Self.groups, context: context, navigation: navigation,
                    extra: { extra(for: $0, context: context) },
                    after: { _ in EmptyView() }
                )
                .environment(\.settingsSelectedDisplay, $selection)
                .disabled(desktop.isSwitching)
            }
        }
        .task(id: desktop.configuration.revision) { await desktop.follow() }
        .onAppear { desktop.pauseWhileSwitching(navigation.undo) }
        .onChange(of: navigation.route, initial: true) { _, route in open(route, choices: choices) }
        .onChange(of: choices.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in desktop.refreshMonitors() }
    }

    private func open(_ route: SettingsRoute, choices: [MonitorOverrideTarget]) {
        guard let item = route.itemID else { return }
        if let display = choices.first(where: { $0.isIdentified && $0.output.routeID == item }) {
            selection = display.id
        } else {
            controller.workspaceBarManager.editBar(page: .widget(item))
        }
    }

    @ViewBuilder private func extra(for group: SettingsGroup, context: SettingsControlContext) -> some View {
        switch group {
        case Self.look: BarColorRows(desktop: desktop, context: context)
        case Self.effect: BarEffectRows(desktop: desktop, context: context)
        case Self.room: BarPriorityRows(desktop: desktop, context: context)
        case Self.apps: BarAppRows(context: context)
        case Self.island:
            BarPartLink(title: "What’s in it, and how it looks") { navigation.selectTab("island") }
        case Self.drawers:
            SettingsCaption("Panels that slide out from the edge of the screen, with widgets of their own.")
            BarPartLink(title: "Edit the drawers") { navigation.selectTab("drawers") }
        case Self.calendars: ShellCalendarRows(desktop: desktop, context: context)
        default: EmptyView()
        }
    }
}

extension BarSettingsPage {
    static let look = SettingsGroup(
        title: "Look", icon: "paintbrush", tint: .orange,
        keys: [.barBackground, .barOpacity, .barItemBoxes, .barHighlights, .barOtherIcons, .barAccent, .barText],
        otherAnchors: ["Color Palette", "Wallpaper Colors"]
    )
    static let effect = SettingsGroup(
        title: "Moving background", icon: "wind", tint: .orange,
        otherAnchors: ["Enable Background Effect", "Frame Rate"], isFolded: true
    )
    static let room = SettingsGroup(
        title: "When widgets don’t fit", icon: "arrow.up.arrow.down", tint: .purple, otherAnchors: ["Priority"],
        isFolded: true
    )
    static let apps = SettingsGroup(
        title: "Apps on the bar", icon: "app", tint: .pink, otherAnchors: ["Excluded Apps", "Icon Overrides"],
        isFolded: true
    )
    static let island = SettingsGroup(
        title: "Island", icon: "capsule.fill", tint: .coral, keys: [.islandOn]
    )
    static let drawers = SettingsGroup(
        title: "Drawers", icon: "rectangle.righthalf.inset.filled", tint: .mint, otherAnchors: ["Drawer"]
    )
    static let calendars = SettingsGroup(
        title: "Calendars", icon: "calendar", tint: .coral, otherAnchors: ["Calendars"], isFolded: true
    )

    static let groups = [
        SettingsGroup(title: "Show the bar", icon: "menubar.rectangle", tint: .blue, toggle: .barOn),
        SettingsGroup(
            title: "Position and size", icon: "rectangle.topthird.inset.filled", tint: .mint,
            keys: [.barPosition, .barFullWidth, .barOverDock, .barThickness, .barReserve]
        ),
        SettingsGroup(
            title: "Level, shift and notch", icon: "square.3.layers.3d", tint: .mint,
            keys: [.barLevel, .barOffsetX, .barOffsetY, .barNotch, .barNotchZone, .barNotchFill], isFolded: true
        ),
        SettingsGroup(
            title: "Hiding", icon: "eye.slash", tint: .purple,
            keys: [.barAutoHide, .barEdge, .barShowDelay, .barHideDelay, .barHold, .barHoldDelay, .barFullScreen]
        ),
        room, look, effect,
        SettingsGroup(
            title: "Workspaces and windows", icon: "rectangle.split.3x1", tint: .pink,
            keys: [
                .barLabels, .barHideEmpty, .barFloating, .barGroupApps, .barPreviews, .barBadges, .barBadgeTime,
                .barStats
            ]
        ),
        apps, island, drawers, calendars
    ]
}

private struct BarStyleSummary: View {
    let context: SettingsControlContext
    let desktop: ShellDesktopEditor
    let width: CGFloat
    @Environment(\.settingsStacksRows) private var stacks

    var body: some View {
        let bars = context.controller.workspaceBarManager
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Menu {
                    ForEach(desktop.cards) { card in
                        Button { context.use(card.name, in: desktop) } label: {
                            if card.active { Label(card.title, systemImage: "checkmark") } else { Text(card.title) }
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text(desktop.configuration.styleTitle(desktop.styleInUse)).font(.title2.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                Spacer(minLength: 8)
                BarStyleMenu(context: context, desktop: desktop)
            }
            BarStylePicture(
                desktop: desktop, style: desktop.styleInUse, size: CGSize(width: width, height: width * 0.32)
            )
            .clipShape(.rect(cornerRadius: 12))
            let layout = stacks ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button { bars.editBar() } label: {
                    Label("Edit Bar…", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                }
                .buttonStyle(BarButtonStyle(isProminent: true, fills: true))
                Button { bars.editBar(page: .styles) } label: {
                    Label("Try a Style…", systemImage: "paintpalette").frame(maxWidth: .infinity)
                }
                .buttonStyle(BarButtonStyle(fills: true))
            }
            .disabled(!bars.canEditBar)
            Text(note(canEdit: bars.canEditBar)).font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
    }

    private func note(canEdit: Bool) -> String {
        guard canEdit else { return "Turn the bar on to edit it." }
        return switch desktop.monitors.count {
        case 1: "Or right-click the bar."
        case 2: "Both displays share the same widgets."
        default: "All displays share the same widgets."
        }
    }
}

private struct BarStyleMenu: View {
    let context: SettingsControlContext
    let desktop: ShellDesktopEditor
    @State private var isAsking = false

    var body: some View {
        Menu {
            Button("Community…") { context.controller.openCommunityWindow() }
            Button("Shell Folder") { ShellProfiles.openFolder(desktop.configuration.shellDirectory) }
            Divider()
            Button("Settings as the Style Wants…") { isAsking = true }
        } label: {
            Image(systemName: "ellipsis").settingsHeaderButton()
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .confirmationDialog(
            "Take back your bar settings for \(desktop.configuration.styleTitle(desktop.styleInUse))?",
            isPresented: $isAsking
        ) {
            Button("Take Them Back", role: .destructive) {
                Task {
                    await desktop.reset("workspaceBar", name: "Take Back Settings", undo: context.undo) {
                        desktop.barOverride
                    }
                }
            }
        } message: {
            Text("Your widgets, the values of single displays and what counts for all styles stay.")
        }
    }
}

private struct BarDisplays: View {
    let context: SettingsControlContext
    let desktop: ShellDesktopEditor
    let choices: [MonitorOverrideTarget]
    @Binding var selection: MonitorOverrideTarget.ID?
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let connected = choices.compactMap(\.monitor).prefix(3)
        let names = MonitorSettingsTabModel.displayLabels(for: Array(connected)).mapValues(\.numberedName)
        VStack(spacing: 14) {
            HStack(alignment: .bottom, spacing: 14) {
                ForEach(connected) { monitor in picture(monitor, name: names[monitor.id] ?? monitor.name) }
            }
            if choices.count > 1 {
                SettingsDisplayPicker(choices: choices, names: names, selection: $selection)
                Text(hint).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let target = context.target, desktop.hasOwnValues(on: target) || target.monitor == nil {
                    Button(target.monitor == nil ? "Forget this display" : "Match all displays") {
                        reset(target)
                    }
                    .font(.callout)
                    .settingsField(desktop.sharedValues(on: target).mark)
                }
            }
        }
    }

    private func reset(_ target: MonitorOverrideTarget) {
        let name = target.monitor == nil ? "Forget \(target.name)" : "Match All Displays"
        Task { await desktop.matchAllDisplays(target, name: name, undo: context.undo) }
        if target.monitor == nil { selection = nil }
    }

    private var hint: String {
        guard let target = context.target else { return "Choose a display to give it its own position, size or look." }
        guard target.monitor != nil else { return "\(target.name) isn’t connected." }
        return "You’re changing \(target.name)."
    }

    private func picture(_ monitor: Monitor, name: String) -> some View {
        let id = MonitorOverrideTarget.connected(monitor).id
        let isSelected = choices.count > 1 && (selection == nil || selection == id)
        let share = width / CGFloat(max(1, min(3, desktop.monitors.count))) - 24
        let fitting = CGSize(width: min(share, 260), height: 170)
        var scene = SettingsDisplayScene(
            monitor: monitor, layout: context.settings.workspaces.usualLayout, controller: context.controller,
            isDark: colorScheme == .dark
        )
        scene.bar = desktop.barFrame(on: monitor)
        return Button { if choices.count > 1 { selection = id } } label: {
            VStack(spacing: 8) {
                SettingsDisplayPicture(scene: scene, width: monitor.pictureWidth(fitting: fitting))
                Text(name).font(.callout).foregroundStyle(isSelected ? .primary : .secondary).lineLimit(1)
            }
            .padding(7)
            .background(.tint.opacity(isSelected ? 0.14 : 0), in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.tint, lineWidth: isSelected ? 2 : 0) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
