// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct WelcomeSetupUndo {
    private struct Field {
        let restore: (WelcomeSetupUndo, inout SettingsExport) -> Void
        let include: (inout WelcomeSetupUndo, SettingsExport, SettingsExport) -> Void

        init<Value: Equatable>(_ path: WritableKeyPath<SettingsExport, Value>, restores: Bool = true) {
            self.init(get: { $0[keyPath: path] }, set: { $0[keyPath: path] = $1 }, restores: restores)
        }

        init<Part, Value: Equatable>(
            _ part: WritableKeyPath<SettingsExport, Part?>, _ path: WritableKeyPath<Part, Value>, standard: Part
        ) {
            self.init(get: { ($0[keyPath: part] ?? standard)[keyPath: path] }, set: { settings, value in
                var changed = settings[keyPath: part] ?? standard
                changed[keyPath: path] = value
                settings[keyPath: part] = changed
            }, restores: true)
        }

        private init<Value: Equatable>(
            get: @escaping (SettingsExport) -> Value, set: @escaping (inout SettingsExport, Value) -> Void,
            restores: Bool
        ) {
            restore = { edit, current in
                guard restores, get(edit.before) != get(edit.after), get(current) == get(edit.after) else { return }
                set(&current, get(edit.before))
            }
            include = { edit, before, after in
                guard get(before) != get(after) else { return }
                if get(edit.before) == get(edit.after) { set(&edit.before, get(before)) }
                set(&edit.after, get(after))
            }
        }
    }

    private static var fields: [Field] {
        [
            Field(\.defaultLayoutType), Field(\.gaps.size), Field(\.niri.centerFocusedColumn),
            Field(\.niri.singleWindowFit), Field(\.dwindle.singleWindowFit), Field(\.focus.followsMouse),
            Field(\.animationsEnabled), Field(\.workspaceBar.enabled), Field(\.hotkeysEnabled),
            Field(\.borders.enabled), Field(\.borders.width), Field(\.borders.color), Field(\.borders.darkColor),
            Field(\.borders.gradient), Field(\.borders.glow, \.enabled, standard: .default),
            Field(\.borders.glow, \.color, standard: .default), Field(\.borders.glow, \.darkColor, standard: .default),
            Field(\.borders.inactiveWindowDimming, \.enabled, standard: .default),
            Field(\.borders.inactiveWindowDimming, \.direction, standard: .default),
            Field(\.borders.inactiveWindowDimming, \.strength, standard: .default),
            Field(\.workspaceConfigurations, restores: false), Field(\.hotkeyBindings, restores: false),
            Field(\.hyperKeyModifiers, restores: false)
        ]
    }

    private var before: SettingsExport
    private var after: SettingsExport
    private let hadGlow: Bool
    private let hadDimming: Bool
    private var createdRows: Set<UUID> = []
    private var gaps = WelcomeRowUndo(rows: \.monitorGapSettings, value: \.innerGap)
    private var columnFits = WelcomeRowUndo(rows: \.monitorNiriSettings, value: \.singleWindowFit)
    private var splitFits = WelcomeRowUndo(rows: \.monitorDwindleSettings, value: \.singleWindowFit)
    private var splitGaps = WelcomeRowUndo(rows: \.monitorDwindleSettings, value: \.innerGap)

    init(_ settings: SettingsExport) {
        before = settings
        after = settings
        hadGlow = settings.borders.glow != nil
        hadDimming = settings.borders.inactiveWindowDimming != nil
    }

    mutating func include(from before: SettingsExport, to after: SettingsExport) {
        for field in Self.fields { field.include(&self, before, after) }
        createdRows.formUnion(Self.rows(in: after).subtracting(Self.rows(in: before)))
        gaps.include(from: before, to: after)
        columnFits.include(from: before, to: after)
        splitFits.include(from: before, to: after)
        splitGaps.include(from: before, to: after)
    }

    func restore(in current: inout SettingsExport) {
        for field in Self.fields { field.restore(self, &current) }
        if !hadGlow, current.borders.glow == .default { current.borders.glow = nil }
        if !hadDimming, current.borders.inactiveWindowDimming == .default {
            current.borders.inactiveWindowDimming = nil
        }
        gaps.restore(in: &current)
        columnFits.restore(in: &current)
        splitFits.restore(in: &current)
        splitGaps.restore(in: &current)
        current.monitorGapSettings.removeAll { createdRows.contains($0.id) && !$0.hasOverrides }
        current.monitorNiriSettings.removeAll { createdRows.contains($0.id) && !$0.hasOverrides }
        current.monitorDwindleSettings.removeAll { createdRows.contains($0.id) && !$0.hasOverrides }
        restoreWorkspaceLayouts(in: &current.workspaceConfigurations)
        restoreShortcuts(in: &current)
    }

    private static func rows(in settings: SettingsExport) -> Set<UUID> {
        Set(
            settings.monitorGapSettings.map(\.id) + settings.monitorNiriSettings.map(\.id)
                + settings.monitorDwindleSettings.map(\.id)
        )
    }

    private func restoreShortcuts(in current: inout SettingsExport) {
        let hyper = current.hyperKeyModifiers
        func retargetedGlobals(
            _ rows: [HotkeyBinding],
            from composition: HyperKeyModifiers
        ) -> [String: HotkeyTrigger] {
            Dictionary(uniqueKeysWithValues: rows.lazy.filter { !$0.command.isPresentationLocal }.map {
                ($0.id, retargetHyper($0.binding, from: composition, to: hyper))
            })
        }
        let previous = retargetedGlobals(before.hotkeyBindings, from: before.hyperKeyModifiers)
        let applied = retargetedGlobals(after.hotkeyBindings, from: after.hyperKeyModifiers)
        let globalIndices = current.hotkeyBindings.indices.filter {
            !current.hotkeyBindings[$0].command.isPresentationLocal
        }
        let currentTriggers = current.hotkeyBindings.map(\.binding)
        var restored = currentTriggers
        for index in globalIndices {
            let row = current.hotkeyBindings[index]
            if let trigger = previous[row.id], row.binding == applied[row.id] {
                restored[index] = trigger
            }
        }

        while true {
            var blocked: [Int] = []
            for index in globalIndices where restored[index] != currentTriggers[index] {
                for other in globalIndices where other != index && restored[index].conflicts(with: restored[other]) {
                    blocked.append(index)
                    break
                }
            }
            guard !blocked.isEmpty else { break }
            for index in blocked {
                restored[index] = currentTriggers[index]
            }
        }

        for index in globalIndices {
            current.hotkeyBindings[index].binding = restored[index]
        }
    }

    private func restoreWorkspaceLayouts(in current: inout [WorkspaceConfiguration]) {
        let reusedIDs = Set(
            [before.workspaceConfigurations, after.workspaceConfigurations, current]
                .flatMap { rows -> [UUID] in
                    Dictionary(grouping: rows, by: \.id).compactMap { id, group in group.count > 1 ? id : nil }
                }
        )
        func layouts(_ rows: [WorkspaceConfiguration]) -> [WorkspaceKey: LayoutType] {
            Dictionary(rows.map { (key($0), $0.layoutType) }, uniquingKeysWith: { first, _ in first })
        }
        func key(_ row: WorkspaceConfiguration) -> WorkspaceKey {
            WorkspaceKey(id: row.id, name: reusedIDs.contains(row.id) ? row.name : nil)
        }
        let previous = layouts(before.workspaceConfigurations)
        let applied = layouts(after.workspaceConfigurations)
        for index in current.indices {
            let identity = key(current[index])
            if let layout = previous[identity], layout != applied[identity],
               current[index].layoutType == applied[identity]
            {
                current[index].layoutType = layout
            }
        }
    }

    private struct WorkspaceKey: Hashable {
        let id: UUID
        let name: String?
    }
}

private struct WelcomeRowUndo<Row: MonitorSettingsType, Value: Equatable> where Row.ID == UUID {
    let rows: WritableKeyPath<SettingsExport, [Row]>
    let value: WritableKeyPath<Row, Value?>
    private var before: [UUID: Value?] = [:]
    private var after: [UUID: Value?] = [:]

    init(rows: WritableKeyPath<SettingsExport, [Row]>, value: WritableKeyPath<Row, Value?>) {
        self.rows = rows
        self.value = value
    }

    mutating func include(from old: SettingsExport, to new: SettingsExport) {
        for row in new[keyPath: rows] {
            let previous = old[keyPath: rows].first { $0.id == row.id }.flatMap { $0[keyPath: value] }
            guard previous != row[keyPath: value] else { continue }
            if before[row.id] == nil { before.updateValue(previous, forKey: row.id) }
            after.updateValue(row[keyPath: value], forKey: row.id)
        }
    }

    func restore(in current: inout SettingsExport) {
        for index in current[keyPath: rows].indices {
            let row = current[keyPath: rows][index]
            guard let previous = before[row.id], let applied = after[row.id], row[keyPath: value] == applied
            else { continue }
            current[keyPath: rows][index][keyPath: value] = previous
        }
    }
}
