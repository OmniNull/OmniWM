// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import TOML

enum SettingsTOMLMigration {
    static let currentSchemaVersion = 5

    private struct LegacyHotkeys: Decodable {
        let hotkeys: [PersistedHotkeyBinding]
    }

    private struct LegacyRouting: Decodable {
        let monitorRoutingOverrides: [MonitorRoutingSettings]
    }

    private struct HotkeyRow {
        let sourceIndex: Int?
        let node: TOMLNode

        var id: String? {
            guard case let .table(fields) = node, case let .string(id) = fields["id"] else { return nil }
            return id
        }

        var path: String {
            sourceIndex.map { "hotkeys[\($0)]" } ?? "hotkeys"
        }
    }

    static func migrate(
        _ raw: inout [String: TOMLNode], from version: Int, report: inout TOMLImportReport
    ) throws -> [Int?]? {
        guard version < currentSchemaVersion else { return nil }
        let legacyHotkeys = raw["hotkeys"]
        if let legacyHotkeys {
            guard case .array = legacyHotkeys else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: [DynamicCodingKey("hotkeys")],
                    debugDescription: "Expected an array of hotkey bindings."
                ))
            }
            let data = try TOMLEncoder().encode(["hotkeys": legacyHotkeys])
            _ = try TOMLDecoder().decode(LegacyHotkeys.self, from: data)
        }

        if version == 0 {
            applyVersionZeroDefaults(to: &raw)
        }
        if version <= 2 {
            try migrateMonitorRouting(&raw, report: &report)
        }
        guard case let .array(nodes) = legacyHotkeys else { return nil }
        var rows = nodes.enumerated().map { HotkeyRow(sourceIndex: $0.offset, node: $0.element) }
        migrateHotkeys(&rows, from: version, report: &report)
        raw["hotkeys"] = .array(rows.map(\.node))
        return rows.map(\.sourceIndex)
    }

    private static func applyVersionZeroDefaults(to raw: inout [String: TOMLNode]) {
        defaultValue(.boolean(true), for: "raiseOnMouseFocus", in: "focus", raw: &raw)
        defaultValue(.boolean(false), for: "fullscreenUsesOuterGaps", in: "gaps", raw: &raw)
        defaultValue(.boolean(false), for: "hideInNativeFullscreen", in: "workspaceBar", raw: &raw)
        if raw["scratchpads"] == nil {
            raw["scratchpads"] = .table([:])
        }
        defaultValue(.table([:]), for: "labels", in: "scratchpads", raw: &raw)
        stampMissingAppRuleIDs(in: &raw)
    }

    private static func defaultValue(
        _ value: TOMLNode,
        for key: String,
        in tableKey: String,
        raw: inout [String: TOMLNode]
    ) {
        guard case .table(var table) = raw[tableKey], table[key] == nil else { return }
        table[key] = value
        raw[tableKey] = .table(table)
    }

    private static func stampMissingAppRuleIDs(in raw: inout [String: TOMLNode]) {
        guard case let .array(rows) = raw["appRules"] else { return }
        raw["appRules"] = .array(rows.map { row in
            guard case .table(var fields) = row, fields["id"] == nil else { return row }
            fields["id"] = .string(UUID().uuidString)
            return .table(fields)
        })
    }

    private static func migrateMonitorRouting(_ raw: inout [String: TOMLNode], report: inout TOMLImportReport) throws {
        guard case let .array(rows) = raw["monitorRoutingOverrides"] else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [DynamicCodingKey("monitorRoutingOverrides")],
                debugDescription: "Expected an array of monitor routing overrides."
            ))
        }
        let data = try TOMLEncoder().encode(["monitorRoutingOverrides": TOMLNode.array(rows)])
        _ = try TOMLDecoder().decode(LegacyRouting.self, from: data)
        guard case .table(var routing) = raw["routing"] else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [DynamicCodingKey("routing")],
                debugDescription: "Cannot migrate monitorRoutingOverrides without a routing table."
            ))
        }
        guard routing["arrangements"] == nil else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: [DynamicCodingKey("routing"), DynamicCodingKey("arrangements")],
                debugDescription: "Cannot migrate monitorRoutingOverrides while routing.arrangements already exists."
            ))
        }

        routing["arrangements"] = .array(rows.isEmpty ? [] : [.table([
            "id": .string(UUID().uuidString),
            "monitors": .array(rows)
        ])])
        raw["routing"] = .table(routing)
        raw.removeValue(forKey: "monitorRoutingOverrides")
        report.changed.append("Moved monitorRoutingOverrides to routing.arrangements.")
    }

    private static func migrateHotkeys(_ rows: inout [HotkeyRow], from version: Int, report: inout TOMLImportReport) {
        if version == 0 {
            mapHotkeys(&rows, ids: [
                "assignFocusedWindowToScratchpad": "assignFocusedWindowToScratchpad.1",
                "toggleScratchpadWindow": "toggleScratchpad.1"
            ], retiring: ["consumeOrExpelWindowLeft", "consumeOrExpelWindowRight"], report: &report)
            let ids = (1 ... 10).flatMap { ["toggleScratchpad.\($0)", "assignFocusedWindowToScratchpad.\($0)"] }
            addMissingUnassignedHotkeys(ids, to: &rows)
        }
        if version <= 1 {
            let ids = (1 ... 9).flatMap { ["switchWorkspaceSlot.\($0)", "moveToWorkspaceSlot.\($0)"] }
            addMissingUnassignedHotkeys(ids + ["closeFocusedWindow"], to: &rows)
        }
        if version <= 3 {
            addMissingUnassignedHotkeys(["setWindowMark", "removeWindowMark"], to: &rows)
        }
        mapHotkeys(&rows, ids: [
            "setContainerPrimarySpan.decrease10Percent": "resizeContainerPrimarySpan.shrink",
            "setContainerPrimarySpan.increase10Percent": "resizeContainerPrimarySpan.grow",
            "setWindowPrimarySpan.decrease10Percent": "resizeWindowPrimarySpan.shrink",
            "setWindowPrimarySpan.increase10Percent": "resizeWindowPrimarySpan.grow",
            "setWindowSecondarySpan.decrease10Percent": "resizeWindowSecondarySpan.shrink",
            "setWindowSecondarySpan.increase10Percent": "resizeWindowSecondarySpan.grow"
        ], report: &report)
    }

    private static func mapHotkeys(
        _ rows: inout [HotkeyRow],
        ids: [String: String],
        retiring: Set<String> = [],
        report: inout TOMLImportReport
    ) {
        let explicitIDs = Set(rows.compactMap(\.id))
        rows = rows.compactMap { row in
            guard case .table(var fields) = row.node, case let .string(id) = fields["id"] else { return row }
            if retiring.contains(id) {
                report.retired.append(
                    "\(row.path) used the retired \(id) action. Use consumeWindowIntoColumn or expelWindowFromColumn."
                )
                return nil
            }
            guard let replacement = ids[id] else { return row }
            if explicitIDs.contains(replacement) {
                report.changed.append(
                    "The \(id) binding at \(row.path) was superseded by the explicit \(replacement) binding."
                )
                return nil
            }
            fields["id"] = .string(replacement)
            report.changed.append("Renamed \(id) at \(row.path) to \(replacement).")
            return HotkeyRow(sourceIndex: row.sourceIndex, node: .table(fields))
        }
    }

    private static func addMissingUnassignedHotkeys(_ ids: [String], to rows: inout [HotkeyRow]) {
        let present = Set(rows.compactMap(\.id))
        let missing = ids.filter { !present.contains($0) }
        guard !missing.isEmpty else { return }
        let unassigned = TOMLNode.string(HotkeyTrigger.unassigned.humanReadableString)
        rows.append(contentsOf: missing.map { id in
            HotkeyRow(sourceIndex: nil, node: .table(["id": .string(id), "binding": unassigned]))
        })
    }
}
