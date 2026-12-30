// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellDesktopEditor {
    typealias OptionField = SettingsField<ShellComponentValue?>

    func attempt(_ work: () async throws -> Void) async {
        do { try await work() } catch is CancellationError {} catch { problem = error.localizedDescription }
    }

    @discardableResult
    func change(
        _ name: String, undo: SettingsUndo?, state: @escaping () -> some Equatable,
        restored: (() -> Void)? = nil,
        _ edit: @escaping @MainActor () async throws -> Void
    ) -> Task<Void, Never> {
        let step = ShellSaves.Step(), style = selectedStyle
        return saves.run { [self] in
            await attempt {
                _ = await writes.drain()
                let before = SettingsSnapshot.capture(state, restoring: { [self] undo in
                    undo.restore({ [self] in
                        await attempt {
                            try await saves.takeBack(step)
                            restored?()
                        }
                        await reload()
                    }, in: saves)
                })
                try await saves.write(step, edit)
                await reload()
                guard restored != nil || !step.changes.isEmpty, selectedStyle == style else { return }
                undo?.record(name, before: before.whenever { [self] in styleInUse == style })
            }
        }
    }

    func option(_ key: String, _ option: ShellComponentOption, of widget: String) -> OptionField {
        field(
            widgetTarget(widget, key: key), saved: { [self] in values(for: widget)[key] ?? option.defaultValue },
            write: { [self] in setWidget($0, widget: widget, key: key) }
        )
    }

    func option(_ key: String, _ option: ShellComponentOption, ofIslandWidget id: String) -> OptionField {
        field(
            componentTarget(id, key: key), saved: { [self] in component(id)?.options[key] ?? option.defaultValue },
            write: { [self] in submit($0, to: componentTarget(id, key: key), .set(id: id, key: key, value: $0)) }
        )
    }

    func islandOption(_ key: String, _ option: ShellComponentOption) -> OptionField {
        field(
            islandRootTarget(key), saved: { [self] in islandRootValues[key] ?? option.defaultValue },
            write: { [self] in submit($0, to: islandRootTarget(key), .rootSetting(key: key, value: $0)) }
        )
    }

    func isOn(islandWidget id: String) -> SettingsField<Bool> {
        let target = componentTarget(id, key: "enabled")
        return field(target, saved: { [self] in component(id)?.enabled == true }, write: { [self] in
            submit($0, to: target, .enable(id: id, value: $0))
        })
    }

    func region(ofIslandWidget id: String) -> SettingsField<String> {
        let target = islandRootTarget("regions")
        let values = { [self] in
            var values = islandRootValues
            if let regions = pending(target, as: ShellComponentValue.self) { values["regions"] = regions }
            return values
        }
        let read = { ShellWidgetSettingsModel.region(id: id, values: values()) }
        let write: (String) -> Void = { [self] in
            let regions = ShellWidgetSettingsModel.regions(
                id: id, placement: $0, components: islandComponents, values: values()
            )
            submit(regions, to: target, .rootSetting(key: "regions", value: regions))
        }
        return field(read: read, write: write)
    }

    func islandPlace<Value: Codable & Equatable & Sendable>(
        _ key: String, _ saved: @escaping (ShellIslandConfig) -> Value, fallback: Value
    ) -> SettingsField<Value> {
        let target = barTarget(key, table: "island")
        return field(target, saved: { [self] in island.map(saved) ?? fallback }, write: { [self] in
            set($0, key: key, table: "island")
        })
    }

    func showsCalendar(_ id: String) -> SettingsField<Bool> {
        let target = ShellSettingsWriteQueue.Target(profile: "", path: ["calendars", id])
        return field(target, saved: { [self] in !configuration.config.hiddenCalendars.contains(id) }, write: { [self] in
            writes.submit($0, for: target) { [configuration] in try await configuration.setCalendar(id, hidden: !$0) }
        })
    }

    func drawerField<Value: Codable & Equatable & Sendable>(
        _ key: String, of id: String, _ saved: @escaping (ShellDrawerConfig) -> Value?
    ) -> SettingsField<Value?> {
        field(drawerTarget(id, key: key), saved: { [self] in drawer(id).flatMap(saved) }, write: { [self] in
            set($0, key: key, table: "drawer." + id)
        })
    }

    private func field<Value: Equatable>(
        _ target: ShellSettingsWriteQueue.Target, saved: @escaping () -> Value, write: @escaping (Value) -> Void
    ) -> SettingsField<Value> {
        field(
            inEveryStyle: target.profile.isEmpty, read: { [self] in pending(target, as: Value.self) ?? saved() },
            write: write
        )
    }

    private func submit<Value: Sendable>(
        _ value: Value, to target: ShellSettingsWriteQueue.Target, _ operation: ShellIslandLayout.Operation
    ) {
        let style = selectedStyle
        writes.submit(value, for: target) { [self] _ in
            _ = try await configuration.island(operation, profile: style)
            await reload()
        }
    }
}

extension ShellDesktopEditor {
    @discardableResult
    func editIsland(_ name: String, _ operation: ShellIslandLayout.Operation, undo: SettingsUndo) async -> String? {
        let style = selectedStyle
        var id: String?
        await change(name, undo: undo, state: { [self] in island }, { [self] in
            id = try await configuration.island(operation, profile: style)
        }).value
        return id
    }

    func editDrawers(
        _ name: String, undo: SettingsUndo,
        _ edit: @escaping @MainActor (ShellConfigurationCoordinator, _ style: String) async throws -> Void
    ) async {
        let style = selectedStyle
        await change(name, undo: undo, state: { [self] in drawers }, { [self] in
            try await edit(configuration, style)
        }).value
    }

    func setWidgets(_ widgets: [String], ofDrawer id: String, name: String, undo: SettingsUndo) async {
        await editDrawers(name, undo: undo) { configuration, style in
            try await configuration.editDrawerWidgets(id, profile: style) { $0 = widgets }
        }
    }
}

extension ShellDesktopEditor {
    func hasOwnValues(on target: MonitorOverrideTarget) -> Bool {
        [barOverride?.monitorOverrides ?? [], settings.workspaceBar.monitorOverrides]
            .contains { target.settings(in: $0)?.overriddenKeys.isEmpty == false }
    }

    func sharedValues(on target: MonitorOverrideTarget) -> SettingsField<[MonitorBarSettings]> {
        let bar = settings.workspaceBar
        let read = { target.rows(in: bar.monitorOverrides) }
        let write: ([MonitorBarSettings]) -> Void = { [controller] in
            target.replaceRows(in: &bar.monitorOverrides, with: $0)
            controller.updateWorkspaceBarSettings()
        }
        let marks = read().map { SettingsFieldMark(SettingsFieldID.monitorBarOverrides, row: $0.id.uuidString) }
        return SettingsField(
            read: read, mark: marks.first(where: settings.fieldSources.isFromCode) ?? marks.first ?? .init(),
            write: write, capture: { .capture(read, restore: write) }
        )
    }

    func clearSharedValues(_ shared: SettingsField<[MonitorBarSettings]>) async -> Bool {
        settings.flushNow()
        await settings.formulaConfirmation.answered()
        guard shared.isCurrent() else { return false }
        shared.write([])
        settings.flushNow()
        await settings.formulaConfirmation.answered()
        return shared.read().isEmpty
    }

    func matchAllDisplays(_ target: MonitorOverrideTarget, name: String, undo: SettingsUndo) async {
        let style = selectedStyle, shared = sharedValues(on: target)
        let own = { [self] in target.settings(in: barOverride?.monitorOverrides ?? []) }
        let state = { [self] in [target.rows(in: barOverride?.monitorOverrides ?? []), shared.read()] }
        let restored: (() -> Void)? = shared.value.isEmpty ? nil : {
            if shared.read().isEmpty { shared.write(shared.value) }
        }
        let undo = settings.fieldSources.isFromCode(shared.mark) ? nil : undo
        await change(name, undo: undo, state: state, restored: restored, { [self] in
            if let row = own() { try await configuration.resetSavedMonitor(row, key: nil, profile: style) }
            guard restored != nil, !(await clearSharedValues(shared)),
                  let step = ShellSaves.Step.recording else { return }
            try await saves.takeBack(step)
            throw CancellationError()
        }).value
    }
}
