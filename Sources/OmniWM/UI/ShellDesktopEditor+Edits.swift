// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    var barOverride: WorkspaceBarProfileOverride? {
        (snapshot?.config ?? (selectedStyle == activeStyle ? configuration.config : nil))?.barOverride
    }

    var layout: ShellBarLayout? {
        snapshot?.layout
    }

    func schema(for widget: String) -> ShellRootSettings? {
        snapshot?.schemas[widget] ?? snapshot?.schemas[ShellSlotID.base(widget)]
    }

    func isComponent(_ widget: String) -> Bool {
        let base = ShellSlotID.base(widget)
        return layout?.widgets.contains { $0.name == base && $0.isBarComponent } == true
    }

    func values(for widget: String) -> [String: ShellComponentValue] {
        snapshot.map { ShellWidgetSettingsModel.values(widget: widget, config: $0.config) } ?? [:]
    }

    func displayTitle(for widget: String) -> String {
        let configured = values(for: widget)
        if case let .string(label)? = configured["label"] {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if ShellSlotID.base(widget) == "status-item",
           case let .string(bundle)? = configured["bundleID"]
        {
            let trimmed = bundle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let name = StatusItemBridgeController.appName(for: trimmed)
                if case let .number(raw)? = configured["ordinal"], let ordinal = Int(exactly: raw.rounded(.down)),
                   ordinal > 0, ordinal < Int.max
                {
                    return "\(name) #\(ordinal + 1)"
                }
                return name
            }
        }
        return ShellBarLayout.title(of: widget)
    }

    struct WidgetStatus {
        let error: String?
        var problems: [String] = []
    }

    func status(for widget: String) -> WidgetStatus? {
        guard selectedStyle == activeStyle, let host = controller.workspaceBarManager.shellHost,
              host.config.profile == selectedStyle
        else { return nil }
        guard let entry = host.widgets[widget] else {
            guard host.missingWidgets.contains(widget) else { return nil }
            return WidgetStatus(error: ShellWidgetHost.missingWidget(widget))
        }
        return WidgetStatus(error: entry.runtimeStatus.error, problems: entry.problems.all)
    }

    func barTarget(_ key: String, table: String = "workspaceBar") -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: table.split(separator: ".").map(String.init) + [key])
    }

    var previewStyle: ShellBarStyle? {
        snapshot.map { ShellSettingsPreview.style(settings: settings.workspaceBar, config: $0.config) }
    }

    func inherited(for monitor: Monitor) -> ResolvedBarSettings {
        settings.workspaceBar.isolated(profileOverride: barOverride).resolved(
            for: monitor,
            includingProfileMonitor: false
        )
    }

    func monitorSettings(for monitor: Monitor) -> MonitorBarSettings {
        MonitorSettingsStore.get(for: monitor, in: barOverride?.monitorOverrides ?? [])
            ?? MonitorBarSettings(monitorName: monitor.name)
    }

    func displayTarget(_ monitor: Monitor, key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, monitor: monitor.id, path: ["monitorBarOverrides", key])
    }

    func setDisplay<Value: Sendable>(
        _ monitor: Monitor, key: String, value: Value,
        apply: @escaping @MainActor (inout MonitorBarSettings, Value) -> Void
    ) {
        let style = selectedStyle
        writes.submit(value, for: displayTarget(monitor, key: key)) { [self] value in
            try await configuration.updateMonitor(monitor, profile: style) { apply(&$0, value) }
            await reload()
        }
    }

    func widgetTarget(_ widget: String, key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: ["widgets", widget, key])
    }

    func pending<Value>(_ target: ShellSettingsWriteQueue.Target, as type: Value.Type = Value.self) -> Value? {
        writes.value(for: target, as: type)
    }

    func set<Value: Encodable & Sendable>(_ value: Value?, key: String, table: String = "workspaceBar") {
        let style = selectedStyle
        writes.submit(value, for: barTarget(key, table: table)) { [self] in
            try await configuration.set($0, key: key, table: table, profile: style)
            await reload()
        }
    }

    func setWidget(_ value: ShellComponentValue?, widget: String, key: String) {
        let style = selectedStyle
        writes.submit(value, for: widgetTarget(widget, key: key)) { [self] in
            try await configuration.setWidgetValue($0, widget: widget, key: key, profile: style)
            await reload()
        }
    }

    func reset(_ table: String, name: String, undo: SettingsUndo, state: @escaping () -> some Equatable) async {
        let style = selectedStyle
        await change(name, undo: undo, state: state) { [configuration] in
            try await configuration.reset(table: table, profile: style)
        }.value
    }

    var shaderValues: [Double] {
        pending(barTarget("values", table: "barShader"), as: [Double].self) ?? snapshot?.config.barShader
            .map { shader in
                (0 ..< ShellBarShader.valueCount).map { Double(shader.values[$0]) }
            } ?? []
    }

    func setShaderValue(_ value: Double, at index: Int) {
        var values = shaderValues
        guard values.indices.contains(index) else { return }
        values[index] = value
        set(values, key: "values", table: "barShader")
    }

    var barEnabled: Bool {
        settings.workspaceBar.enabled
    }

    var islandEnabled: Bool {
        settings.island.enabled
    }

    func setIslandEnabled(_ enabled: Bool) {
        settings.island.enabled = enabled
        controller.updateWorkspaceBarSettings()
    }

    var priorityOrder: [String] {
        snapshot?.config.priorityOrder(hiddenBarEnabled: settings.hiddenBar.enabled) ?? []
    }

    func movePriority(_ name: String, to index: Int, undo: SettingsUndo) async {
        let style = selectedStyle, hiddenBar = settings.hiddenBar.enabled
        await change(
            "Move \(displayTitle(for: name))", undo: undo, state: { [self] in priorityOrder },
            { [configuration] in
                try await configuration.editPriority(profile: style) {
                    $0.priority(moving: name, to: index, hiddenBarEnabled: hiddenBar)
                }
            }
        ).value
    }
}
