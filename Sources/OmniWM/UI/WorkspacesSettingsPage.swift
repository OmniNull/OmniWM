// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMAutomation
import SwiftUI

struct WorkspacesSettingsPage: View {
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var monitors = Monitor.sortedByPosition(Monitor.current())
    @State private var selection: WorkspaceConfiguration.ID?

    static let groups = [
        SettingsGroup(
            title: "All workspaces", icon: "square.stack.3d.up", tint: .mint,
            keys: [.workspaceLayout, .workspaceWrap, .workspaceBack]
        ),
        SettingsGroup(
            title: "Apps that come back", icon: "clock.arrow.circlepath", tint: .blue, keys: [.restoreWindows]
        ),
        SettingsGroup(title: "Scratchpads", icon: "tray", tint: .orange, keys: [.scratchpadHide, .scratchpadBlur])
    ]

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let editor = SettingsWorkspaceEditor(context: context)
        let workspaces = editor.workspaces
        let selected = workspaces.first { $0.id == selection } ?? workspaces.first
        let displays = SettingsDisplays(monitors: monitors, settings: settings)
        let homes = Dictionary(grouping: workspaces) { editor.home(of: $0, among: displays.managed) }
        SettingsPlacesFrame { height in
            let panel = SettingsWorkspaceHomes(
                editor: editor, displays: displays, homes: homes, height: height,
                selected: selected?.id, select: { selection = $0 },
                openDisplay: { navigation.request(SettingsRoute(section: .monitors, itemID: $0.routeID)) }
            )
            ViewThatFits(in: .vertical) {
                panel.fixedSize(horizontal: false, vertical: true)
                ScrollView { panel }
            }
            .layoutPriority(1)
        } card: {
            if let selected {
                SettingsWorkspaceCard(
                    workspace: selected, editor: editor, displays: displays,
                    openShortcut: { navigation.request(SettingsRoute(section: .hotkeys, itemID: $0)) }
                )
                .id(selected.id)
            }
        } list: {
            SettingsGroupList(
                groups: Self.groups, context: context, navigation: navigation, extra: { _ in EmptyView() },
                after: { _ in EmptyView() }
            )
        }
        .onChange(of: navigation.route, initial: true) { _, route in
            guard let id = route.itemID else { return }
            selection = workspaces.first { $0.name == id || $0.id.uuidString == id }?.id
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.sortedByPosition(Monitor.current())
        }
    }
}

private struct SettingsWorkspaceHomes: View {
    private struct Drag: Equatable {
        let source: Monitor.ID
        let target: Monitor.ID?
    }

    private nonisolated static let space = "homes"

    let editor: SettingsWorkspaceEditor
    let displays: SettingsDisplays
    let homes: [Monitor.ID?: [WorkspaceConfiguration]]
    let height: CGFloat
    let selected: WorkspaceConfiguration.ID?
    let select: (WorkspaceConfiguration.ID) -> Void
    let openDisplay: (OutputId) -> Void
    @State private var drag: Drag?
    @State private var frames: [Monitor.ID: CGRect] = [:]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let monitors = displays.monitors
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                SettingsCardTitle(title: "Where they live", icon: "display.2", tint: .blue)
                if displays.managed.count > 1 {
                    Text("Drag a workspace to the display you want it on.").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { select(editor.add(on: monitors.first(where: \.isMain)).id) } label: {
                    Label("Add Workspace", systemImage: "plus").settingsHeaderButton()
                }
                .buttonStyle(.plain)
                .help(WorkspaceConfigurationAddPolicy.addButtonHelp)
                .settingsField(.workspaces, row: nil)
            }
            HStack(alignment: .bottom, spacing: 18) {
                ForEach(monitors) { monitor in
                    let workspaces = homes[monitor.id] ?? []
                    display(monitor, workspaces: workspaces)
                        .zIndex(monitor.id == drag?.source ? 1 : 0)
                }
            }
            .coordinateSpace(.named(Self.space))
        }
        .padding(16)
        .settingsPanel(cornerRadius: 22, tint: .blue)
    }

    private func display(_ monitor: Monitor, workspaces: [WorkspaceConfiguration]) -> some View {
        let isManaged = displays.isManaged(monitor)
        let role = displays.role(of: monitor)
        return VStack(spacing: 8) {
            Button { openDisplay(OutputId(from: monitor)) } label: {
                VStack(spacing: 8) {
                    SettingsDisplayPicture(
                        scene: SettingsDisplayScene(
                            monitor: monitor, layout: editor.context.settings.workspaces.usualLayout,
                            controller: editor.context.controller,
                            isDark: colorScheme == .dark
                        ),
                        width: monitor.pictureWidth(fitting: CGSize(width: height * 2, height: height))
                    )
                    .equatable()
                    HStack(spacing: 6) {
                        Text(displays.name(of: monitor)).font(.headline)
                        Image(systemName: "gearshape").foregroundStyle(.secondary)
                    }
                    if !role.isEmpty { Text(role).font(.callout).foregroundStyle(.secondary) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Open the settings of this display")
            SettingsFlow {
                ForEach(workspaces) { workspace in
                    MovableChip(
                        workspace: workspace, isSelected: workspace.id == selected, select: select,
                        changed: { point in
                            let next = Drag(source: monitor.id, target: target(at: point)?.id)
                            if next != drag { drag = next }
                        },
                        ended: { point in
                            drag = nil
                            if let destination = target(at: point) {
                                editor.move(workspace.id, to: destination, among: displays.managed)
                            }
                        }
                    )
                }
            }
            .frame(minHeight: 32, alignment: .top)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .opacity(isManaged ? 1 : 0.5)
        .background(.tint.opacity(drag?.target == monitor.id ? 0.18 : 0), in: .rect(cornerRadius: 16))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[monitor.id] = $0 }
    }

    private func target(at point: CGPoint) -> Monitor? {
        displays.managed.first { frames[$0.id]?.contains(point) == true }
    }

    private struct MovableChip: View {
        let workspace: WorkspaceConfiguration
        let isSelected: Bool
        let select: (WorkspaceConfiguration.ID) -> Void
        let changed: (CGPoint) -> Void
        let ended: (CGPoint) -> Void
        @GestureState private var offset: CGSize?

        var body: some View {
            Button { select(workspace.id) } label: {
                SettingsWorkspaceChip(workspace: workspace, isSelected: isSelected)
            }
            .buttonStyle(.plain)
            .background {
                if offset != nil {
                    RoundedRectangle(cornerRadius: 10).fill(.thickMaterial).shadow(radius: 8, y: 4)
                }
            }
            .offset(offset ?? .zero)
            .zIndex(offset == nil ? 0 : 1)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(SettingsWorkspaceHomes.space))
                    .updating($offset) { value, offset, _ in offset = value.translation }
                    .onChanged { changed($0.location) }
                    .onEnded { ended($0.location) }
            )
        }
    }
}

struct SettingsWorkspaceChip: View {
    let workspace: WorkspaceConfiguration
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 7) {
            Text(workspace.name).foregroundStyle(workspace.displayName == nil ? .primary : .secondary)
            if let name = workspace.displayName, !name.isEmpty { Text(name).fontWeight(.medium) }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minWidth: 34, maxWidth: 160, minHeight: 32)
        .background(
            isSelected ? AnyShapeStyle(.tint.opacity(0.3)) : AnyShapeStyle(.primary.opacity(0.08)),
            in: .rect(cornerRadius: 10)
        )
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: isSelected ? 1.5 : 0) }
        .contentShape(.rect(cornerRadius: 10))
    }
}

private struct SettingsWorkspaceCard: View {
    let workspace: WorkspaceConfiguration
    let editor: SettingsWorkspaceEditor
    let displays: SettingsDisplays
    let openShortcut: (String) -> Void

    private var shortcut: HotkeyBinding? {
        guard let number = WorkspaceIDPolicy.workspaceNumber(from: workspace.name) else { return nil }
        return editor.context.settings.hotkeyBindings.first { $0.id == "switchWorkspace.\(number - 1)" }
    }

    var body: some View {
        let row = workspace.id.uuidString
        VStack(alignment: .leading, spacing: 14) {
            header
            HStack {
                Text("Name or emoji")
                Spacer(minLength: 12)
                SettingsWorkspaceNameField(workspace: workspace, editor: editor, width: 210)
            }
            .settingsField(.workspaces, row: row, leaf: "displayName")
            HStack {
                Text("Home display")
                Spacer(minLength: 12)
                SettingsWorkspaceHomeMenu(workspace: workspace, editor: editor, displays: displays)
            }
            .settingsField(.workspaces, row: row, leaf: "monitorAssignment")
            Text(homeCaption).font(.caption).foregroundStyle(.secondary)
            Text("Layout")
            SettingsPictureChoicesControl(
                field: editor.layout(of: workspace), context: editor.context.withUndoName("Layout"),
                choices: [
                    SettingsChoice(value: .defaultLayout, label: "As usual"),
                    SettingsChoice(value: .niri, label: "Columns"), SettingsChoice(value: .dwindle, label: "Splits")
                ]
            ) { layout, _ in
                SettingsLayoutGlyph(
                    layout: layout == .defaultLayout ? editor.context.settings.workspaces.defaultLayoutType : layout
                )
                .opacity(layout == .defaultLayout ? 0.6 : 1)
            }
            .settingsField(.workspaces, row: row, leaf: "layoutType")
            if workspace.layoutType == .defaultLayout {
                let usual = editor.context.settings.workspaces.defaultLayoutType
                Text("Your usual layout is \(usual == .dwindle ? "splits" : "scrolling columns").")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsPanel(cornerRadius: 20, tint: .blue)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(workspace.name)
                .font(.title2.bold())
                .foregroundStyle(.white)
                .frame(minWidth: 38, minHeight: 38)
                .background(.tint, in: .rect(cornerRadius: 10))
            Text("Workspace \(workspace.name)").font(.title3.bold())
            Spacer()
            if let shortcut {
                Button { openShortcut(shortcut.id) } label: {
                    HStack(spacing: 4) {
                        if shortcut.binding.isUnassigned { Text("Add a shortcut").foregroundStyle(.secondary) }
                        else {
                            ForEach(
                                Array(SettingsKeycaps.symbols(for: shortcut.binding).enumerated()), id: \.offset
                            ) { SettingsKeycap(symbol: $0.element, size: 28) }
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Change the shortcut")
            }
            Button { editor.delete(workspace) } label: { Image(systemName: "trash").frame(width: 28, height: 28) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(!editor.canDelete(workspace))
                .settingsField(.workspaces, row: workspace.id.uuidString)
                .help(WorkspaceConfigurationDeletePolicy.deleteHelp(
                    workspace, settings: editor.context.settings,
                    workspaceManager: editor.context.controller.workspaceManager
                ))
        }
    }

    private var homeCaption: String {
        switch workspace.monitorAssignment {
        case .main: "Moves along when another display becomes the main one."
        case .secondary,
             .tertiary: "Counts the displays that are connected, in the order under Displays."
        case let .specificDisplay(output):
            if let monitor = output.resolveMonitor(in: displays.monitors) {
                if !displays.isManaged(monitor) {
                    "OmniWM leaves this display alone. The workspace stays on another display."
                } else if monitor.displayUUID == nil {
                    "macOS can only identify this display for the current session."
                } else {
                    "Returns to this display when you reconnect it."
                }
            } else {
                "\(output.name) isn’t connected. The workspace stays on another display."
            }
        }
    }
}

struct SettingsWorkspaceNameField: View {
    let workspace: WorkspaceConfiguration
    let editor: SettingsWorkspaceEditor
    let width: CGFloat
    @State private var name: String
    @FocusState private var isNaming: Bool

    init(workspace: WorkspaceConfiguration, editor: SettingsWorkspaceEditor, width: CGFloat) {
        self.workspace = workspace
        self.editor = editor
        self.width = width
        _name = State(initialValue: workspace.displayName ?? "")
    }

    var body: some View {
        TextField("Name or emoji", text: $name, prompt: Text("Only the number"))
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .frame(width: width, height: 30)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 9))
            .focused($isNaming)
            .onSubmit(rename)
            .onChange(of: isNaming) { _, isNaming in if !isNaming { rename() } }
            .onChange(of: workspace.displayName) { _, next in name = next ?? "" }
            .onDisappear(perform: rename)
    }

    private func rename() {
        guard name != workspace.displayName ?? "" else { return }
        editor.rename(workspace, to: name)
    }
}

struct SettingsWorkspaceHomeMenu: View {
    let workspace: WorkspaceConfiguration
    let editor: SettingsWorkspaceEditor
    let displays: SettingsDisplays

    var body: some View {
        let home = WorkspaceHomeSelection(workspace.monitorAssignment, monitors: displays.monitors)
        return Menu {
            ForEach([MonitorAssignment.main, .secondary, .tertiary], id: \.self) { role in
                Button(role.homeName) { live(on: role) }
            }
            Divider()
            ForEach(displays.monitors) { monitor in
                let name = displays.name(of: monitor)
                Button(monitor.displayUUID == nil ? "\(name) (Session only)" : name) {
                    live(on: home.tag(for: monitor))
                }
            }
        } label: {
            SettingsMenuLabel(text: home.monitor.map(displays.name(of:)) ?? home.assignment.homeName)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func live(on assignment: MonitorAssignment) {
        editor.move(workspace, to: assignment)
    }
}

extension MonitorAssignment {
    var homeName: String {
        switch self {
        case .main: "Main display"
        case .secondary: "Second display"
        case .tertiary: "Third display"
        case let .specificDisplay(output): output.name
        }
    }
}

struct SettingsLayoutGlyph: View {
    let layout: LayoutType

    var body: some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 3).frame(width: 15)
            if layout == .dwindle {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3).opacity(0.6)
                    RoundedRectangle(cornerRadius: 3).opacity(0.4)
                }
                .frame(width: 15)
            } else {
                RoundedRectangle(cornerRadius: 3).frame(width: 15).opacity(0.6)
                RoundedRectangle(cornerRadius: 3).frame(width: 7).opacity(0.35)
            }
        }
        .frame(height: 26)
    }
}
