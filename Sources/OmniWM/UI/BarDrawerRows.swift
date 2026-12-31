// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct DrawerWidgetList: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let drawer: ShellDrawerConfig
    @State private var draft: [String]?
    @State private var panels = ShellDrawerPanels()

    var body: some View {
        let widgets = draft ?? desktop.drawerMembers(drawer.id)
        let candidates = desktop.libraryEntries(.drawer("")).filter { !widgets.contains($0.name) }
        let request = desktop.panelRequest((widgets + candidates.map(\.name)).sorted())
        let states = panels.values(for: request)
        let load = ShellDrawerPanels.Load(request: request, attempt: panels.attempt)
        Group {
            if drawer.island {
                Text("The style decides what’s in it.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(widgets, id: \.self) { row($0, state: states[$0], in: widgets) }
                        .reorderable()
                }
                .reorderContainer(for: String.self, itemID: \.self) { difference in
                    let next = difference.applied(to: widgets)
                    if let moved = difference.sources.first { save(next, "Move \(ShellBarLayout.title(of: moved))") }
                }
                BarAddMenu(entries: candidates.map { $0.checked(states[$0.name]) }, add: { entry in
                    save(widgets + [entry.name], "Add \(entry.title)")
                }, label: { BarAddLabel() })
                DrawerPanelProblem(panels: panels, request: request)
            }
        }
        .task(id: load) { await panels.load(load) }
    }

    private func row(_ widget: String, state: ShellSettingsPreview.Panel?, in widgets: [String]) -> some View {
        let title = ShellBarLayout.title(of: widget), canRemove = widgets.count > 1
        return HStack(spacing: 10) {
            BarGrip()
            Image(systemName: desktop.snapshot?.descriptors[widget]?.icon ?? "puzzlepiece.extension")
                .foregroundStyle(SettingsTint(for: widget).color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium).lineLimit(1)
                switch state {
                case .missing: problem("It has nothing to show in a drawer.")
                case let .failed(text): problem(text)
                default: EmptyView()
                }
            }
            Spacer(minLength: 8)
            Button {
                save(widgets.filter { $0 != widget }, "Remove \(title)")
            } label: {
                Image(systemName: "minus.circle").frame(width: 24, height: 24).foregroundStyle(.secondary)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canRemove)
            .help(canRemove ? "Remove \(title)" : "A drawer needs a widget")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 13))
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(SettingsTint.coral.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save(_ widgets: [String], _ name: String) {
        guard widgets != (draft ?? desktop.drawerMembers(drawer.id)) else { return }
        withAnimation(.snappy) { draft = widgets }
        Task {
            await desktop.setWidgets(widgets, ofDrawer: drawer.id, name: name, undo: context.undo)
            if draft == widgets { draft = nil }
        }
    }
}

private struct DrawerPanelProblem: View {
    let panels: ShellDrawerPanels
    let request: ShellSettingsPreview.PanelRequest?

    var body: some View {
        if panels.hasFailure(for: request) {
            let problem = panels.problem ?? "Some widgets couldn’t be checked."
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(SettingsTint.coral.color)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Try Again", action: panels.retry)
            }
        }
    }
}

extension ShellDesktopEditor.LibraryEntry {
    func checked(_ panel: ShellSettingsPreview.Panel?) -> Self {
        var entry = self
        entry.available = panel == .available
        if case let .failed(problem)? = panel { entry.problem = problem }
        if panel == .missing { entry.problem = "Nothing to show in a drawer" }
        return entry
    }
}

struct DrawerOpeningRows: View {
    private static let startingLength: Double = 320

    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let navigation: SettingsNavigationModel
    let drawer: ShellDrawerConfig

    var body: some View {
        let hover = desktop.drawerField("hover", of: drawer.id, \.hover).map(get: { $0 == true }, set: { $0 = $1 })
        let closes = desktop.drawerField("close", of: drawer.id) { $0.closesOnLeave ? "leave" : "outside" }
            .map(get: { $0 == "leave" }, set: { $0 = $1 ? "leave" : "outside" })
        toggle("Open it when the pointer is at the edge", hover, "Drawer Hover")
        if hover.value { area }
        toggle("Close it when the pointer leaves", closes, "Drawer Closing")
        shortcut
    }

    @ViewBuilder private var area: some View {
        let depth = desktop.drawerField("reach", of: drawer.id) { Double($0.reach) }
            .map(get: { $0 ?? 1 }, set: { $0 = $1 })
        let length = desktop.drawerField("width", of: drawer.id) { $0.width.map(Double.init) }
        slider("Depth of that area", depth, 1 ... 100, "Drawer Area")
        if !(desktop.isStyleDrawer(drawer.id) && length.value != nil) {
            toggle(
                "Only the middle of the edge",
                length.map(get: { $0 != nil }, set: { $0 = $1 ? $0 ?? Self.startingLength : nil }), "Drawer Area"
            )
        }
        if length.value != nil {
            let title = "Length of that area", named = context.withUndoName("Drawer Area")
            let field = length.map(get: { $0 ?? Self.startingLength }, set: { $0 = $1 })
            SettingsControlRow(title: title, field: field, context: named) {
                SettingsSliderControl(
                    title: title, field: field, context: named,
                    range: .init(range: 1 ... 4000, unit: "pt"),
                    typed: .init(range: 1 ... Double.greatestFiniteMagnitude, unit: "pt"), digits: 5
                )
            }
        }
    }

    @ViewBuilder private var shortcut: some View {
        switch desktop.drawerShortcut(drawer.id) {
        case .available:
            let action = ActionCatalog.shellTogglePrefix + drawer.id
            let trigger = desktop.settings.hotkeyBindings.first { $0.id == action }?.binding ?? .unassigned
            BarPartLink(
                title: "Shortcut",
                value: trigger.isUnassigned ? "None" : HotkeySettingsDisplayModel.displayString(for: trigger)
            ) { navigation.request(SettingsRoute(section: .hotkeys, itemID: action)) }
        case .spaces: SettingsCaption("Its name has a space, so it can’t have a shortcut.")
        case .needsHost:
            if desktop.barEnabled || desktop.islandEnabled {
                SettingsCaption("This drawer has no shortcut yet.")
            }
        }
    }

    private func toggle(_ title: String, _ field: SettingsField<Bool>, _ name: String) -> some View {
        SettingsControlRow(title: title, field: field, context: context.withUndoName(name)) {
            SettingsSwitchControl(title: title, field: field, context: context.withUndoName(name))
        }
    }

    private func slider(
        _ title: String, _ field: SettingsField<Double>, _ range: ClosedRange<Double>, _ name: String
    ) -> some View {
        SettingsControlRow(title: title, field: field, context: context.withUndoName(name)) {
            SettingsSliderControl(
                title: title, field: field, context: context.withUndoName(name),
                range: SettingsNumberRange(range: range, step: 1, unit: "pt")
            )
        }
    }
}

struct NewDrawer: Equatable {
    var name: String?
    var edge = ShellDrawerConfig.Edge.right
    var widget: String?

    func availableWidget(in states: [String: ShellSettingsPreview.Panel]) -> String? {
        widget.flatMap { states[$0] == .available ? $0 : nil }
    }

    var drawer: ShellDrawerConfig {
        ShellDrawerConfig(id: "", edge: edge, widgets: [widget].compactMap(\.self), hover: false)
    }
}

struct NewDrawerRows: View {
    private static let usual = ["control-center", "calendar", "weather"]

    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    @Binding var plan: NewDrawer
    let cancel: (() -> Void)?
    let done: (String) -> Void
    @State private var panels = ShellDrawerPanels()

    var body: some View {
        let entries = desktop.libraryEntries(.drawer(""))
        let request = desktop.panelRequest(entries.map(\.name).sorted())
        let load = ShellDrawerPanels.Load(request: request, attempt: panels.attempt)
        let states = panels.values(for: request)
        let name = plan.name ?? suggestion, problem = desktop.drawerNameProblem(name)
        let first = plan.availableWidget(in: states)
        VStack(alignment: .leading, spacing: 14) {
            DrawerEdgePicker(
                field: SettingsField(
                    read: { plan.edge }, mark: .init(), write: { plan.edge = $0 },
                    capture: { .capture({ plan.edge }, restore: { plan.edge = $0 }) }
                ), context: context.withUndoName("Drawer Edge")
            )
            row("First widget") {
                BarAddMenu(
                    entries: entries.map { $0.checked(states[$0.name]) },
                    add: { plan.widget = $0.name },
                    label: {
                        SettingsMenuLabel(text: plan.widget.map(ShellBarLayout.title) ?? "Choose")
                    }
                )
            }
            DrawerPanelProblem(panels: panels, request: request)
            if !states.isEmpty, first == nil, !panels.hasFailure(for: request) {
                SettingsCaption("No widgets with a panel are available.")
            }
            row("Name") {
                TextField("Name", text: Binding(get: { name }, set: { plan.name = $0 }))
                    .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing)
                    .padding(.horizontal, 10).frame(width: 200, height: 28)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 8))
            }
            Text(problem ?? "Shortcuts and scripts use this name.").font(.caption)
                .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(SettingsTint.coral.color))
            HStack(spacing: 10) {
                Spacer()
                if let cancel { Button("Cancel", action: cancel).buttonStyle(BarButtonStyle()) }
                Button("Add Drawer") { if let first { add(name, first) } }
                    .buttonStyle(BarButtonStyle(isProminent: true))
                    .disabled(problem != nil || first == nil)
                    .opacity(problem != nil || first == nil ? 0.5 : 1)
            }
        }
        .task(id: load) {
            await panels.load(load)
            guard !Task.isCancelled else { return }
            let states = panels.values(for: request)
            guard plan.availableWidget(in: states) == nil else { return }
            plan.widget = (Self.usual + entries.map(\.name)).first { states[$0] == .available }
        }
    }

    private var suggestion: String {
        let names = ["drawer"] + (2 ... 99).map { "drawer-\($0)" }
        return names.first { desktop.drawerNameProblem($0) == nil } ?? ""
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            control()
        }
        .frame(minHeight: 28)
    }

    private func add(_ name: String, _ widget: String) {
        let id = ShellDrawerName.normalized(name), edge = plan.edge
        Task {
            await desktop
                .editDrawers("Add \(ShellBarLayout.title(of: id))", undo: context.undo) { configuration, style in
                    try await configuration.addDrawer(id, edge: edge, widget: widget, profile: style)
                }
            if desktop.drawer(id) != nil { done(id) }
        }
    }
}
