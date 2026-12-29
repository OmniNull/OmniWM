// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    var barOverride: WorkspaceBarProfileOverride? {
        snapshot?.config.barOverride
    }

    var layout: ShellBarLayout? {
        snapshot?.layout
    }

    var previewStyle: ShellBarStyle? {
        snapshot
            .map { ShellSettingsPreview.style(settings: settings.workspaceBar, config: $0.config, monitor: monitor) }
    }

    var previewDisplay: ShellSettingsPreview.Display? {
        guard let snapshot, let monitor else { return nil }
        return ShellSettingsPreview.display(settings: settings.workspaceBar, config: snapshot.config, monitor: monitor)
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

    func schema(for widget: String) -> ShellRootSettings? {
        snapshot?.schemas[widget] ?? snapshot?.schemas[ShellSlotID.base(widget)]
    }

    func componentOptions(for widget: String) -> [String: ShellComponentOption]? {
        let base = ShellSlotID.base(widget)
        guard let options = schema(for: widget)?.options, !options.isEmpty,
              layout?.widgets.contains(where: { $0.name == base && $0.isBarComponent }) == true
        else { return nil }
        return options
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

    @discardableResult
    func addStatusItem(_ item: DiscoveredStatusItem, to lane: ShellLane) async -> Bool {
        var options: [String: ShellComponentValue] = [
            "bundleID": .string(item.key.bundleID),
            "ordinal": .number(Double(item.key.ordinal)),
            "display": .string("themed")
        ]
        if !item.identifier.isEmpty {
            options["identifier"] = .string(item.identifier)
        }
        let hint = item.key.ordinal > 0 ? "\(item.appName)-\(item.key.ordinal + 1)" : item.appName
        return await addConfiguredSlot(base: "status-item", hint: hint, options: options, to: lane) != nil
    }

    struct WidgetStatus {
        let state: String
        let error: String?
        var problems: [String] = []
    }

    func status(for widget: String) -> WidgetStatus? {
        guard scope == .active, let host = controller.workspaceBarManager.shellHost,
              host.config.profile == selectedStyle
        else { return nil }
        guard let entry = host.widgets[widget] else {
            guard host.missingWidgets.contains(widget) else { return nil }
            return WidgetStatus(
                state: ShellWidgetReport.State.failed.rawValue, error: ShellWidgetHost.missingWidget(widget)
            )
        }
        let status = entry.runtimeStatus
        return WidgetStatus(state: status.state.rawValue, error: status.error, problems: entry.problems.all)
    }

    func barTarget(_ key: String, table: String = "workspaceBar") -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: table.split(separator: ".").map(String.init) + [key])
    }

    func displayTarget(_ monitor: Monitor, key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, monitor: monitor.id, path: ["monitorBarOverrides", key])
    }

    func widgetTarget(_ widget: String, key: String) -> ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: ["widgets", widget, key])
    }

    func pending<Value>(_ target: ShellSettingsWriteQueue.Target, as type: Value.Type = Value.self) -> Value? {
        writes.value(for: target, as: type)
    }

    func set<Value: Encodable & Sendable>(
        _ value: Value?, key: String, table: String = "workspaceBar", continuous: Bool = false
    ) {
        let profile = selectedStyle
        let write: @MainActor (Value?) async throws -> Void = { [self] in
            try await configuration.set($0, key: key, table: table, profile: profile)
            if continuous { await reload() }
        }
        if continuous { writes.submit(value, for: barTarget(key, table: table), write: write) }
        else { perform { try await write(value) } }
    }

    func reset(table: String = "workspaceBar") {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.reset(table: table, profile: profile) }
    }

    func resetWidgetOptions(_ widget: String) {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.resetWidgetOptions(widget: widget, profile: profile) }
    }

    func setDisplay<Value: Sendable>(
        _ monitor: Monitor, key: String, value: Value, continuous: Bool = false,
        apply: @escaping @MainActor (inout MonitorBarSettings, Value) -> Void
    ) {
        let profile = selectedStyle
        let write: @MainActor (Value) async throws -> Void = { [self] value in
            try await configuration.updateMonitor(monitor, profile: profile) { apply(&$0, value) }
            if continuous { await reload() }
        }
        if continuous { writes.submit(value, for: displayTarget(monitor, key: key), write: write) }
        else { perform { try await write(value) } }
    }

    func resetDisplay(_ monitor: Monitor) {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.updateMonitor(monitor, profile: profile, change: nil) }
    }

    func resetSavedDisplay(_ row: MonitorBarSettings, key: String?, profile: String) {
        perform { [configuration] in try await configuration.resetSavedMonitor(row, key: key, profile: profile) }
    }

    func resetSharedDisplay(_ target: MonitorOverrideTarget, change: ((inout MonitorBarSettings) -> Void)?) {
        guard var row = target.settings(in: settings.workspaceBar.monitorOverrides) else { return }
        change?(&row)
        target.store(
            change == nil || row.overriddenKeys.isEmpty ? nil : row,
            in: &settings.workspaceBar.monitorOverrides
        )
        controller.updateWorkspaceBarSettings()
    }

    func setWidget(_ value: ShellComponentValue?, widget: String, key: String, continuous: Bool = false) {
        let profile = selectedStyle
        let write: @MainActor (ShellComponentValue?) async throws -> Void = { [self] in
            try await configuration.setWidgetValue($0, widget: widget, key: key, profile: profile)
            if continuous { await reload() }
        }
        if continuous { writes.submit(value, for: widgetTarget(widget, key: key), write: write) }
        else { perform { try await write(value) } }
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
        set(values, key: "values", table: "barShader", continuous: true)
    }

    func setAdaptivePalette(_ enabled: Bool) {
        let profile = selectedStyle
        perform { [configuration] in _ = try await configuration.setAdaptivePalette(enabled, profile: profile) }
    }

    func selectTheme(_ name: String) {
        let profile = selectedStyle
        perform { [configuration] in _ = try await configuration.selectTheme(name, profile: profile) }
    }

    func selectScheme(_ scheme: ShellWallpaperScheme) {
        let profile = selectedStyle
        perform { [configuration] in _ = try await configuration.selectScheme(scheme, profile: profile) }
    }

    func setSystemStats(_ enabled: Bool) {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.setSystemStatsEnabled(enabled, profile: profile) }
    }

    var barEnabled: Bool {
        settings.workspaceBar.enabled
    }

    func setBarEnabled(_ enabled: Bool) {
        controller.setWorkspaceBarEnabled(enabled)
    }

    var islandEnabled: Bool {
        settings.island.enabled
    }

    func setIslandEnabled(_ enabled: Bool) {
        settings.island.enabled = enabled
        controller.updateWorkspaceBarSettings()
    }

    func dragPayload(for widget: String) -> String {
        ["omniwm-lane", dragToken, selectedStyle, widget].joined(separator: "\n")
    }

    @discardableResult
    func drop(_ payload: String, into lane: ShellLane, at index: Int) -> Bool {
        let parts = payload.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "omniwm-lane", parts[1] == dragToken, parts[2] == selectedStyle,
              let layout, layout.lane(of: parts[3]) != nil || layout.addable.contains(where: { $0.name == parts[3] })
        else { return false }
        let name = parts[3]
        let names = layout.names(in: lane)
        let target = layout.lane(of: name) == lane && (names.firstIndex(of: name) ?? index) < index ? index - 1 : index
        editLanes { $0.add(name, to: lane, at: min(max(0, target), names.count)) }
        focus(name)
        return true
    }

    @discardableResult
    func add(_ name: String, to lane: ShellLane) async -> Bool {
        let profile = selectedStyle
        var placedName = name
        let added = await run { [configuration] in
            try await configuration.editBar(profile: profile) { layout in
                let base = ShellSlotID.base(name)
                if layout.lane(of: name) != nil, ShellBarLayout.repeatableWidgets.contains(base) {
                    let existing = Set(layout.leading + layout.center + layout.trailing)
                    placedName = ShellSlotID.make(base: base, hint: "copy", existing: existing)
                }
                layout.add(placedName, to: lane)
            }
        }
        if added { focus(placedName) }
        return added
    }

    @discardableResult
    func addConfiguredSlot(
        base: String,
        hint: String,
        options: [String: ShellComponentValue],
        to lane: ShellLane
    ) async -> String? {
        let profile = selectedStyle
        var created: String?
        let added = await run { [configuration] in
            created = try await configuration.addConfiguredSlot(
                base: base, hint: hint, options: options, to: lane, profile: profile
            )
        }
        if added, let created {
            focus(created)
            return created
        }
        return nil
    }

    func remove(_ name: String) {
        editLanes { $0.remove(name) }
    }

    func move(_ name: String, to lane: ShellLane) {
        editLanes { $0.move(name, to: lane) }
    }

    func shift(_ name: String, by delta: Int) {
        editLanes { $0.shift(name, by: delta) }
    }

    var priorityOrder: [String] {
        snapshot?.config.priorityOrder(hiddenBarEnabled: settings.hiddenBar.enabled) ?? []
    }

    func priorityPayload(for widget: String) -> String {
        ["omniwm-priority", dragToken, selectedStyle, widget].joined(separator: "\n")
    }

    @discardableResult
    func dropPriority(_ payload: String, at index: Int) -> Bool {
        let parts = payload.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "omniwm-priority", parts[1] == dragToken, parts[2] == selectedStyle,
              priorityOrder.contains(parts[3])
        else { return false }
        let name = parts[3]
        let hiddenBar = settings.hiddenBar.enabled
        editPriority { $0.priority(moving: name, to: index, hiddenBarEnabled: hiddenBar) }
        return true
    }

    func shiftPriority(_ name: String, by delta: Int) {
        let hiddenBar = settings.hiddenBar.enabled
        editPriority { $0.priority(shifting: name, by: delta, hiddenBarEnabled: hiddenBar) }
    }

    private func editPriority(_ change: @escaping @Sendable (ShellConfig) -> [String]?) {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.editPriority(profile: profile, change) }
    }

    func resetLayout() {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.resetBarLayout(profile: profile) }
    }

    private func editLanes(_ change: @escaping @MainActor (inout ShellBarLayout) -> Void) {
        let profile = selectedStyle
        perform { [configuration] in try await configuration.editBar(profile: profile, change) }
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { await run(operation) }
    }

    @discardableResult
    func run(_ operation: @escaping @MainActor () async throws -> Void) async -> Bool {
        guard await writes.drain() else {
            problem = "A change could not be saved. Retry or discard it first."
            return false
        }
        do {
            try await operation()
            await reload()
            return true
        } catch is CancellationError {
            return false
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}
