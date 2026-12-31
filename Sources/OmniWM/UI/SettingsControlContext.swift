// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

@MainActor
struct SettingsField<Value: Equatable> {
    let read: () -> Value
    let value: Value
    let isCurrent: () -> Bool
    let isOwn: Bool
    let isShared: Bool
    let isAvailable: Bool
    let mark: SettingsFieldMark
    let write: (Value) -> Void
    let capture: () -> SettingsSnapshot
    let reset: (() -> Void)?

    init(
        read: @escaping () -> Value,
        isCurrent: (() -> Bool)? = nil,
        isOwn: Bool = false,
        isShared: Bool = false,
        isAvailable: Bool = true,
        mark: SettingsFieldMark,
        write: @escaping (Value) -> Void,
        capture: @escaping () -> SettingsSnapshot,
        reset: (() -> Void)? = nil
    ) {
        let value = read()
        self.read = read
        self.value = value
        self.isCurrent = isCurrent ?? { read() == value }
        self.isOwn = isOwn
        self.isShared = isShared
        self.isAvailable = isAvailable
        self.mark = mark
        self.write = write
        self.capture = capture
        self.reset = reset
    }

    func map<Other: Equatable>(
        get: @escaping (Value) -> Other,
        set: @escaping (inout Value, Other) -> Void
    ) -> SettingsField<Other> {
        SettingsField<Other>(
            read: { get(read()) }, isCurrent: isCurrent, isOwn: isOwn, isShared: isShared, isAvailable: isAvailable,
            mark: mark,
            write: { next in
                var value = read()
                set(&value, next)
                write(value)
            },
            capture: capture, reset: reset
        )
    }

    func map<Other: Equatable>(_ path: WritableKeyPath<Value, Other>) -> SettingsField<Other> {
        map(get: { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 })
    }

    func marked(field mark: SettingsFieldMark) -> Self {
        Self(
            read: read, isCurrent: isCurrent, isOwn: isOwn, isShared: isShared, isAvailable: isAvailable, mark: mark,
            write: write, capture: capture, reset: reset
        )
    }

    func number() -> SettingsField<Double> where Value == Int {
        map(get: Double.init, set: { $0 = Int($1) })
    }
}

@MainActor
struct SettingsRows<Row: MonitorSettingsType> where Row.ID == UUID {
    let path: ReferenceWritableKeyPath<SettingsStore, [Row]>
    let hasOverrides: KeyPath<Row, Bool>
    let make: (String) -> Row
    let commit: (() -> Void) -> Void
}

@MainActor
struct SettingsOwnValue<Row, Value> {
    let inherited: Value
    let get: (Row) -> Value?
    let set: (inout Row, Value?) -> Void
}

extension SettingsOwnValue {
    init(_ path: WritableKeyPath<Row, Value?>, inherited: Value) {
        self.init(inherited: inherited, get: { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 })
    }
}

@MainActor
struct SettingsControlContext {
    let settings: SettingsStore
    let controller: WMController
    let undo: SettingsUndo
    var target: MonitorOverrideTarget?
    var isForDark = false
    var undoName = ""
    var isShared = false

    func row<Row: MonitorSettingsType>(_ rows: [Row]) -> String? where Row.ID == UUID {
        target?.settings(in: rows)?.id.uuidString
    }

    func everywhere<Value: Equatable>(
        read: @escaping () -> Value,
        write: @escaping (Value) -> Void,
        field: SettingsFieldMark,
        apply: @escaping () -> Void = {}
    ) -> SettingsField<Value> {
        assert(target == nil || isShared, "A setting for all displays needs isShared")
        let commit: (Value) -> Void = { value in
            let before = read()
            write(value)
            if read() != before { apply() }
        }
        return SettingsField(
            read: read, isShared: target != nil, mark: field, write: commit,
            capture: { .capture(read, restore: commit) }
        )
    }

    func everywhere<Root: AnyObject, Value: Equatable>(
        _ root: Root,
        _ path: ReferenceWritableKeyPath<Root, Value>,
        field: SettingsFieldMark,
        apply: @escaping () -> Void = {}
    ) -> SettingsField<Value> {
        everywhere(
            read: { root[keyPath: path] },
            write: { value in settings.edit { root[keyPath: path] = value } },
            field: field, apply: apply
        )
    }

    func gaps<Value: Equatable>(
        _ shared: ReferenceWritableKeyPath<GapSettings, Value>,
        _ own: WritableKeyPath<MonitorGapSettings, Value?>,
        field sharedMark: SettingsFieldMark,
        field ownMark: SettingsFieldMark,
        apply: @escaping () -> Void
    ) -> SettingsField<Value> {
        guard target != nil else { return everywhere(settings.gaps, shared, field: sharedMark, apply: apply) }
        return gapRow(SettingsOwnValue(own, inherited: settings.gaps[keyPath: shared]), field: ownMark)
    }

    func gapRow<Value: Equatable>(
        _ value: SettingsOwnValue<MonitorGapSettings, Value>,
        field: SettingsFieldMark
    ) -> SettingsField<Value> {
        own(value, in: SettingsRows(
            path: \.gaps.monitorOverrides, hasOverrides: \.hasOverrides,
            make: { MonitorGapSettings(monitorName: $0) },
            commit: { edit in
                edit()
                controller.updateMonitorGapSettings()
            }
        ), mark: field)
    }

    func niri<Value: Equatable>(
        _ shared: ReferenceWritableKeyPath<NiriSettings, Value>,
        _ own: WritableKeyPath<MonitorNiriSettings, Value?>,
        field sharedMark: SettingsFieldMark,
        field ownMark: SettingsFieldMark,
        apply: @escaping () -> Void
    ) -> SettingsField<Value> {
        guard target != nil else { return everywhere(settings.niri, shared, field: sharedMark, apply: apply) }
        return niriRow(SettingsOwnValue(own, inherited: settings.niri[keyPath: shared]), field: ownMark)
    }

    func niriRow<Value: Equatable>(
        _ value: SettingsOwnValue<MonitorNiriSettings, Value>,
        field: SettingsFieldMark
    ) -> SettingsField<Value> {
        own(value, in: SettingsRows(
            path: \.niri.monitorOverrides, hasOverrides: \.hasOverrides,
            make: { MonitorNiriSettings(monitorName: $0) },
            commit: { edit in
                rebalancingColumns {
                    edit()
                    controller.updateMonitorNiriSettings()
                }
            }
        ), mark: field)
    }

    func dwindle<Value: Equatable>(
        _ shared: ReferenceWritableKeyPath<DwindlePreferences, Value>,
        _ own: WritableKeyPath<MonitorDwindleSettings, Value?>,
        field sharedMark: SettingsFieldMark,
        field ownMark: SettingsFieldMark,
        apply: @escaping () -> Void
    ) -> SettingsField<Value> {
        guard target != nil else { return everywhere(settings.dwindle, shared, field: sharedMark, apply: apply) }
        return dwindleRow(SettingsOwnValue(own, inherited: settings.dwindle[keyPath: shared]), field: ownMark)
    }

    func dwindleRow<Value: Equatable>(
        _ value: SettingsOwnValue<MonitorDwindleSettings, Value>,
        field: SettingsFieldMark
    ) -> SettingsField<Value> {
        own(value, in: SettingsRows(
            path: \.dwindle.monitorOverrides, hasOverrides: \.hasOverrides,
            make: { MonitorDwindleSettings(monitorName: $0) },
            commit: { edit in
                edit()
                controller.updateMonitorDwindleSettings()
            }
        ), mark: field)
    }

    private func own<Row, Value: Equatable>(
        _ value: SettingsOwnValue<Row, Value>,
        in rows: SettingsRows<Row>,
        mark: SettingsFieldMark
    ) -> SettingsField<Value> {
        guard let target else { preconditionFailure("A display's own value needs a display") }
        assert(!isShared, "A setting for one display can't be shared")
        let read = { target.settings(in: settings[keyPath: rows.path]) }
        let isAvailable = target.isIdentified || read() != nil
        let write: (Value?) -> Void = { next in
            guard isAvailable else { return }
            var row = read() ?? target.newRow(rows.make)
            value.set(&row, next)
            let edited = row[keyPath: rows.hasOverrides] ? row : nil
            rows.commit {
                if target.monitor != nil {
                    target.store(edited, in: &settings[keyPath: rows.path])
                } else {
                    target.replaceRows(in: &settings[keyPath: rows.path], with: [edited].compactMap(\.self))
                }
            }
        }
        let restore: ([Row]) -> Void = { saved in
            rows.commit { target.replaceRows(in: &settings[keyPath: rows.path], with: saved) }
        }
        let isOwn = read().flatMap(value.get) != nil
        return SettingsField(
            read: { read().flatMap(value.get) ?? value.inherited }, isOwn: isOwn, isAvailable: isAvailable, mark: mark,
            write: { write($0) },
            capture: { .capture({ target.rows(in: settings[keyPath: rows.path]) }, restore: restore) },
            reset: isOwn ? { write(nil) } : nil
        )
    }
}

extension SettingsControlContext {
    func targeting(_ target: MonitorOverrideTarget?) -> Self {
        var context = self
        context.target = target
        return context
    }

    func withUndoName(_ name: String) -> Self {
        var context = self
        context.undoName = name
        return context
    }

    private var stepName: String {
        guard let target, !isShared else { return undoName }
        return "\(undoName) on \(target.name)"
    }

    func isFromCode(_ mark: SettingsFieldMark) -> Bool {
        settings.fieldSources.isFromCode(mark)
    }

    @inline(never)
    func change(_ field: SettingsField<some Equatable>, merging key: String? = nil, _ edit: () -> Void) {
        if !undo.isRecording, isFromCode(field.mark) { edit() }
        else { undo.perform(stepName, merging: key, capture: field.capture, edit) }
    }

    func commit<Value>(_ value: Value, to field: SettingsField<Value>) {
        guard field.isCurrent() else { return }
        change(field) { field.write(value) }
    }

    func choose<Value>(_ value: Value, in field: SettingsField<Value>) {
        if value != field.read() { change(field) { field.write(value) } }
    }

    func begin(_ field: SettingsField<some Equatable>) {
        if !isFromCode(field.mark) { undo.begin(stepName, capture: field.capture) }
    }
}

struct SettingsDisplayRows: Equatable {
    var gaps: [MonitorGapSettings] = []
    var niri: [MonitorNiriSettings] = []
    var dwindle: [MonitorDwindleSettings] = []

    @MainActor
    var marks: [SettingsFieldMark] {
        gaps.map { SettingsFieldMark(.monitorGapOverrides, row: $0.id.uuidString) }
            + niri.map { SettingsFieldMark(.monitorNiriOverrides, row: $0.id.uuidString) }
            + dwindle.map { SettingsFieldMark(.monitorDwindleOverrides, row: $0.id.uuidString) }
    }
}

extension SettingsControlContext {
    func rows(of target: MonitorOverrideTarget) -> SettingsDisplayRows {
        SettingsDisplayRows(
            gaps: target.rows(in: settings.gaps.monitorOverrides),
            niri: target.rows(in: settings.niri.monitorOverrides),
            dwindle: target.rows(in: settings.dwindle.monitorOverrides)
        )
    }

    private var visibleColumns: SettingsVisibleColumns? {
        target?.monitor.map { SettingsVisibleColumns(settings.niri.resolved(for: $0)) }
    }

    private func rebalancingColumns(_ edit: () -> Void) {
        let before = visibleColumns
        edit()
        guard let monitor = target?.monitor, let visibleColumns, visibleColumns != before, visibleColumns.fits
        else { return }
        controller.rebalanceNiriSizesForVisibleContainerCountChange(on: monitor.id)
    }

    func resetDisplay() {
        guard let target else { return }
        let restore: (SettingsDisplayRows) -> Void = { rows in
            rebalancingColumns {
                settings.edit {
                    target.replaceRows(in: &settings.gaps.monitorOverrides, with: rows.gaps)
                    target.replaceRows(in: &settings.niri.monitorOverrides, with: rows.niri)
                    target.replaceRows(in: &settings.dwindle.monitorOverrides, with: rows.dwindle)
                }
                controller.updateMonitorGapSettings()
                controller.updateMonitorNiriSettings()
                controller.updateMonitorDwindleSettings()
            }
        }
        let edit = { restore(SettingsDisplayRows()) }
        if rows(of: target).marks.contains(where: isFromCode) { return edit() }
        undo.perform("Reset", capture: { .capture({ rows(of: target) }, restore: restore) }, edit)
    }
}
