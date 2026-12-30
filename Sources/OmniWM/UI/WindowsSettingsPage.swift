// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WindowsSettingsPage: View {
    @Bindable var settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var selection: MonitorOverrideTarget.ID?
    @State private var showsOneWindow = false
    @State private var monitors = Monitor.current()
    @Environment(\.settingsPins) private var pins

    private var layout: LayoutType {
        switch navigation.route.tab {
        case "dwindle": .dwindle
        case "niri": .niri
        default: settings.workspaces.usualLayout
        }
    }

    var body: some View {
        let choices = MonitorOverrideTarget.layoutChoices(
            monitors: monitors, settings: settings, displays: pins?.pins.compactMap(\.display) ?? []
        )
        let shared = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let canDiffer = choices.count > 1 || choices.contains { shared.rows(of: $0) != SettingsDisplayRows() }
        let context = shared.targeting(canDiffer ? choices.first { $0.id == selection } : nil)
        SettingsPageFrame { width in
            SettingsDisplayPane(
                context: context, choices: choices, canDiffer: canDiffer, selection: $selection, layout: layout,
                showsOneWindow: showsOneWindow, width: width
            )
        } list: {
            WindowsSettingsList(
                context: context, layout: layout, monitors: monitors, navigation: navigation,
                showsOneWindow: $showsOneWindow
            )
            .environment(\.settingsSelectedDisplay, $selection)
        }
        .onChange(of: navigation.route, initial: true) { _, route in
            guard let display = route.itemID else { return }
            selection = choices.first { $0.isIdentified && $0.output.routeID == display }?.id
        }
        .onChange(of: choices.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.current()
        }
    }
}

private struct SettingsDisplayPane: View {
    let context: SettingsControlContext
    let choices: [MonitorOverrideTarget]
    let canDiffer: Bool
    @Binding var selection: MonitorOverrideTarget.ID?
    let layout: LayoutType
    let showsOneWindow: Bool
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    private static let largePicture = CGSize(width: 360, height: 300)
    private static let smallPicture = CGSize(width: 190, height: 150)

    var body: some View {
        let connected = choices.compactMap(\.monitor)
        let main = context.target?.monitor ?? connected.first(where: \.isMain) ?? connected.first
        let names = MonitorSettingsTabModel.displayLabels(for: connected).mapValues(\.numberedName)
        VStack(spacing: 22) {
            if let main {
                let fitting = CGSize(width: min(width, Self.largePicture.width), height: Self.largePicture.height)
                picture(main, name: names[main.id], width: main.pictureWidth(fitting: fitting), isLarge: true)
            }
            let others = connected.filter { $0.id != main?.id }.prefix(2)
            if !others.isEmpty {
                HStack(alignment: .bottom, spacing: 18) {
                    ForEach(others) { monitor in
                        let fitting = CGSize(
                            width: min(width / 2, Self.smallPicture.width), height: Self.smallPicture.height
                        )
                        picture(
                            monitor, name: names[monitor.id], width: monitor.pictureWidth(fitting: fitting),
                            isLarge: false
                        )
                    }
                }
            }
            if canDiffer { scope(names) }
        }
    }

    private func picture(_ monitor: Monitor, name: String?, width: CGFloat, isLarge: Bool) -> some View {
        let id = MonitorOverrideTarget.connected(monitor).id
        let isSelected = canDiffer && (context.target == nil || selection == id)
        let name = name ?? monitor.name
        return Button { if canDiffer { selection = id } } label: {
            VStack(spacing: 8) {
                SettingsDisplayPicture(
                    scene: SettingsDisplayScene(
                        monitor: monitor, layout: layout, showsOneWindow: showsOneWindow,
                        controller: context.controller, isDark: colorScheme == .dark
                    ),
                    width: width
                )
                Text(name)
                    .font(isLarge ? .headline : .callout)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .background(.tint.opacity(isSelected ? 0.16 : 0), in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.tint, lineWidth: isSelected ? 2 : 0) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(canDiffer ? "Change \(name)" : "")
    }

    private func scope(_ names: [Monitor.ID: String]) -> some View {
        VStack(spacing: 8) {
            SettingsDisplayPicker(choices: choices, names: names, selection: $selection)
            let name = context.target.map { target in target.monitor.flatMap { names[$0.id] } ?? target.name }
            Text("You’re changing \(name ?? "all displays").").foregroundStyle(.secondary)
            let rows = context.target.map(context.rows(of:)) ?? SettingsDisplayRows()
            Button(context.target?.monitor == nil ? "Forget this display" : "Match all displays") {
                withAnimation(.snappy) { context.resetDisplay() }
            }
            .opacity(rows == SettingsDisplayRows() ? 0 : 1)
            .disabled(rows == SettingsDisplayRows())
            ForEach(rows.marks.indices, id: \.self) { EmptyView().modifier(rows.marks[$0]) }
        }
        .font(.callout)
    }
}

struct SettingsDisplayPicker: View {
    private static let segmentLimit = 2

    let choices: [MonitorOverrideTarget]
    let names: [Monitor.ID: String]
    @Binding var selection: MonitorOverrideTarget.ID?

    var body: some View {
        let menu = MonitorOverridePicker(
            title: "Change", allDisplays: "All displays", choices: choices, selection: $selection
        )
        if choices.count <= Self.segmentLimit, choices.allSatisfy({ $0.monitor != nil }) {
            ViewThatFits(in: .horizontal) {
                Picker("Change", selection: $selection) {
                    Text("All displays").tag(MonitorOverrideTarget.ID?.none)
                    ForEach(choices) { choice in
                        Text(choice.monitor.flatMap { names[$0.id] } ?? choice.name).tag(Optional(choice.id))
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                menu
            }
            .labelsHidden()
        } else {
            menu.labelsHidden()
        }
    }
}

private struct WindowsSettingsList: View {
    let context: SettingsControlContext
    let layout: LayoutType
    let monitors: [Monitor]
    @Bindable var navigation: SettingsNavigationModel
    @Binding var showsOneWindow: Bool
    @State private var macTiling = WindowTilingSettingsProbe()

    private static let paths = [
        ["gaps"], ["niri"], ["dwindle"], ["monitorGapOverrides"], ["monitorNiriOverrides"], ["monitorDwindleOverrides"]
    ]

    var body: some View {
        let groups = [WindowsSettingsPage.space]
            + (layout == .dwindle ? WindowsSettingsPage.splits : WindowsSettingsPage.columns)
        SettingsGroupList(
            groups: groups, context: context, navigation: navigation,
            onShow: { showsOneWindow = $0.keys.contains(.oneWindow) || $0.keys.contains(.splitOneWindow) },
            extra: { group in if group == WindowsSettingsPage.history { historyRows } },
            after: { group in
                if group == WindowsSettingsPage.space { layoutChoice }
                if group == groups.last, !macTiling.enabledSettings.isEmpty { macTilingCard }
            }
        )
        .onAppear { macTiling.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            macTiling.refresh()
        }
    }

    @ViewBuilder private var layoutChoice: some View {
        SettingsCodeCount(settings: context.settings, paths: Self.paths)
        HStack(spacing: 12) {
            Picker("Layout", selection: Binding(
                get: { layout }, set: { navigation.selectTab($0 == .dwindle ? "dwindle" : "niri") }
            )) {
                Text("Scrolling columns").tag(LayoutType.niri)
                Text("Splits").tag(LayoutType.dwindle)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text(users).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 4)
        if layout == .niri, showsRows {
            SettingsCaption("On an upright display, columns are rows and widths are heights.").padding(.horizontal, 4)
        }
    }

    private var showsRows: Bool {
        let shown = context.target.map { [$0.monitor].compactMap(\.self) } ?? monitors
        return shown.contains { context.settings.monitors.effectiveOrientation(for: $0) == .vertical }
    }

    private var users: String {
        let workspaces = context.settings.workspaces
        let names = workspaces.configurations
            .filter { (workspaces.layoutType(for: $0.name) == .dwindle ? .dwindle : .niri) == layout }
            .map(\.effectiveDisplayName)
        guard !names.isEmpty else { return "No workspace uses this" }
        return names.count == workspaces.configurations.count
            ? "Used by all workspaces" : "Used by " + names.formatted(.list(type: .and))
    }

    @ViewBuilder private var historyRows: some View {
        SettingsCaption("Takes back the last move, stack or resize in a workspace, and brings it back.")
        ForEach(WindowsSettingsPage.history.otherAnchors, id: \.self) { key in
            LayoutHistoryHotkeyRow(
                actionId: key.lowercased(), anchor: key, settings: context.settings, controller: context.controller
            )
            .labeledContentStyle(SettingsTrailingContentStyle())
            .modifier(SettingsFoundMark(id: key))
        }
    }

    private var macTilingCard: some View {
        SettingsCard(title: "macOS tiles windows too", icon: "exclamationmark.triangle", tint: .yellow) {
            VStack(alignment: .leading, spacing: 5) {
                Text("That gets in the way when you drag one. Turn these off in Desktop & Dock:")
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(macTiling.enabledSettings, id: \.preferenceKey) { setting in
                    Text(verbatim: "• " + setting.localizedName)
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            Button("Open Desktop & Dock Settings", action: macTiling.openDesktopAndDockSettings)
        }
    }
}

extension WindowsSettingsPage {
    static let space = SettingsGroup(
        title: "Space", icon: "inset.filled.rectangle", tint: .mint, keys: [.space, .margins, .fullScreenMargins]
    )

    static let history = SettingsGroup(
        title: "Undo and redo for windows", icon: "arrow.uturn.backward", tint: .orange,
        otherAnchors: ["Undo", "Redo"], isFolded: true
    )

    static let columns = [
        SettingsGroup(
            title: "Columns", icon: "rectangle.split.3x1", tint: .blue,
            keys: [.visibleColumns, .newColumn, .shrinkToFit, .stackMoved]
        ),
        SettingsGroup(
            title: "When one window is left", icon: "rectangle.inset.filled", tint: .blue,
            keys: [.oneWindow, .centerSingle]
        ),
        SettingsGroup(title: "Where you are", icon: "scope", tint: .purple, keys: [.centering, .clickWithoutScrolling]),
        SettingsGroup(
            title: "Moving through them", icon: "arrow.left.arrow.right", tint: .coral,
            keys: [.loop, .keepEnds, .peek, .edgePreviews]
        ),
        SettingsGroup(
            title: "Scrolling past the ends", icon: "arrow.right.square", tint: .coral,
            keys: [.overscroll, .edgeSpace], isFolded: true
        ),
        SettingsGroup(
            title: "Keeping sizes", icon: "square.stack.3d.up", tint: .pink,
            keys: [.keepOpenSizes, .keepPulledSizes, .keepMovedSizes, .keepChangedSizes], isFolded: true
        ),
        SettingsGroup(
            title: "Resizing with keys", icon: "arrow.up.left.and.arrow.down.right", tint: .yellow,
            keys: [.resizeStep, .widthPresets], isFolded: true
        ),
        history
    ]

    static let splits = [
        SettingsGroup(
            title: "Splits", icon: "square.split.2x1", tint: .blue,
            keys: [.smartSplit, .splitRatio, .splitWidth, .stableRoot]
        ),
        SettingsGroup(
            title: "When one window is left", icon: "rectangle.inset.filled", tint: .blue, keys: [.splitOneWindow]
        ),
        SettingsGroup(
            title: "Gap in splits", icon: "square.split.2x2", tint: .mint, keys: [.splitSharedSpace, .splitSpace]
        ),
        SettingsGroup(
            title: "Resizing with keys", icon: "arrow.up.left.and.arrow.down.right", tint: .yellow,
            keys: [.splitResizeStep], isFolded: true
        )
    ]
}

struct SettingsCodeCount: View {
    let settings: SettingsStore
    let paths: [[String]]

    var body: some View {
        let sources = settings.fieldSources
        let sites = sources.sites(for: paths)
        if !sites.isEmpty, let document = sources.document {
            SettingsSourceButton(
                sites: sites, file: settings.settingsFileURL, source: document.source,
                title: "\(sites.count) set in \(settings.settingsFileURL.lastPathComponent)"
            )
            .fixedSize()
            .padding(.horizontal, 4)
        }
    }
}

struct SettingsTrailingContentStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content
        }
    }
}
