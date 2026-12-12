// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct ShellDesktopWidgetInspector: View {
    let editor: ShellDesktopEditor
    let widget: String
    @State private var runningItems: [DiscoveredStatusItem] = []

    private var schema: ShellRootSettings? {
        editor.schema(for: widget)
    }

    private var componentOptions: [String: ShellComponentOption]? {
        guard let options = schema?.options, !options.isEmpty,
              editor.layout?.widgets.contains(where: { $0.name == widget && $0.isBarComponent }) == true
        else { return nil }
        return options
    }

    var body: some View {
        headerSection
        optionsSection
        if ShellSlotID.base(widget) == "world-clock" {
            ShellDesktopClocksDraft(editor: editor)
        }
        if ["weather", "calendar", "control-center"].contains(ShellSlotID.base(widget)) {
            ShellDesktopWeatherDraft(editor: editor)
        }
        actionsSection
            .task(id: widget) {
                guard ShellSlotID.base(widget) == "status-item" else {
                    runningItems = []
                    return
                }
                runningItems = await editor.controller.workspaceBarManager.statusItemBridge.discoverRunningItems()
            }
    }

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(editor.displayTitle(for: widget)).font(.title3.bold())
                Text(ShellWidgetSettingsModel.description(widget)).font(.caption).foregroundStyle(.secondary)
                LabeledContent("Source", value: source).font(.caption).foregroundStyle(.secondary)
                if let status = editor.status(for: widget) {
                    LabeledContent("Status", value: ShellWidgetSettingsModel.title(status.state))
                        .font(.caption)
                    if let error = status.error {
                        Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var optionsSection: some View {
        Section {
            if ShellSlotID.base(widget) == "status-item", !runningItems.isEmpty {
                statusItemQuickPicker
            }
            if let options = componentOptions {
                ShellDesktopStagedOptions(editor: editor, widget: widget, options: options)
            } else {
                ForEach(schema?.options.keys.sorted() ?? [], id: \.self) { key in
                    if let option = schema?.options[key] {
                        optionRow(key, option: option)
                    }
                }
                if schema?.options.isEmpty != false {
                    Text("This widget has no additional visual options.").foregroundStyle(.secondary)
                } else {
                    Button("Reset Options to Style Defaults") {
                        editor.resetWidgetOptions(widget)
                    }
                }
            }
        } header: { Text("Options") }
            footer: { Text("Shared by all displays in this style.") }
    }

    private var actionsSection: some View {
        Section {
            if editor.layout?.lane(of: widget) == nil {
                Menu("Add to Bar") {
                    ForEach(ShellLane.allCases, id: \.self) { lane in
                        Button(ShellBarLayout.side(
                            lane, vertical: ShellBarLayout.vertical(editor.barSettings, on: editor.monitors)
                        )) { Task { await editor.add(widget, to: lane) } }
                    }
                }
            } else {
                if ShellBarLayout.repeatableWidgets.contains(ShellSlotID.base(widget)) {
                    Menu("Add Another Copy") {
                        ForEach(ShellLane.allCases, id: \.self) { lane in
                            Button(ShellBarLayout.side(
                                lane, vertical: ShellBarLayout.vertical(editor.barSettings, on: editor.monitors)
                            )) { Task { await editor.add(ShellSlotID.base(widget), to: lane) } }
                        }
                    }
                }
                Button("Remove from Bar", role: .destructive) { editor.remove(widget) }
            }
            if schema?.network.isEmpty == false {
                Button("Network & Permissions…") { editor.openPermissions(.bar, ShellSlotID.base(widget)) }
            }
        }
    }

    private var statusItemQuickPicker: some View {
        Menu("Select Running Menu-Bar Item…") {
            ForEach(runningItems) { item in
                let label = item.key.ordinal > 0 ? "\(item.appName) #\(item.key.ordinal + 1)" : item.appName
                let suffix = item.title.isEmpty ? "" : " — \(item.title)"
                Button(label + suffix) {
                    editor.setWidget(.string(item.key.bundleID), widget: widget, key: "bundleID")
                    editor.setWidget(.number(Double(item.key.ordinal)), widget: widget, key: "ordinal")
                    editor.setWidget(
                        item.identifier.isEmpty ? nil : .string(item.identifier),
                        widget: widget,
                        key: "identifier"
                    )
                }
            }
        }
    }

    @ViewBuilder private func optionRow(_ key: String, option: ShellComponentOption) -> some View {
        if widget == "launcher", key == "mode" {
            launcherMode(key)
        } else if option.kind == .strings || option.kind == .string && !key.lowercased().hasSuffix("color") {
            ShellDesktopTextDraft(
                editor: editor, widget: widget, option: key, title: option.title,
                multiline: option.kind == .strings, maximum: option.maxLength
            )
        } else {
            let target = editor.widgetTarget(widget, key: key)
            ShellSettingsOptionRow(
                key: key, option: option,
                value: editor.pending(target, as: ShellComponentValue.self) ?? editor.values(for: widget)[key]
            ) {
                editor.setWidget($0, widget: widget, key: key, continuous: option.kind == .number)
            }
        }
    }

    private func launcherMode(_ key: String) -> some View {
        Picker("Open", selection: Binding(
            get: {
                if case let .string(value)? = editor.values(for: widget)[key] { value } else { "__default" }
            },
            set: { editor.setWidget($0 == "__default" ? nil : .string($0), widget: widget, key: key) }
        )) {
            Text("Last Used Palette Mode").tag("__default")
            ForEach(CommandPaletteMode.allCases, id: \.self) {
                Text(ShellWidgetSettingsModel.title($0.rawValue)).tag($0.rawValue)
            }
        }
    }

    private var source: String {
        switch editor.layout?.source(of: widget) {
        case .builtIn: "Built-in"
        case let .profile(name): editor.configuration.styleTitle(name)
        case .yours: "Your shell folder"
        case let .plugin(name): name
        case nil: "Unavailable"
        }
    }
}
