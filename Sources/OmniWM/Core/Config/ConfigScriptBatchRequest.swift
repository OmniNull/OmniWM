// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost

struct ConfigScriptBatchRequest: Equatable, Sendable {
    static let limit = Int(OMNI_CONFIG_COMMAND_LIMIT)

    enum Action: Equatable, Sendable {
        case moveToWorkspace(WorkspaceDescriptor.ID)
        case placeInOwnColumn(Int)
    }

    struct Row: Equatable, Sendable {
        let id: ConfigScriptWindowID.Decoded
        let fromWorkspaceId: WorkspaceDescriptor.ID?
        let action: Action

        static func == (lhs: Row, rhs: Row) -> Bool {
            lhs.id == rhs.id && lhs.fromWorkspaceId == rhs.fromWorkspaceId && lhs.action == rhs.action
        }
    }

    let rows: [Row]
}

extension ConfigScriptBatchRequest {
    init(wire: UnsafeBufferPointer<omni_config_batch_row>) throws(ConfigScriptError) {
        var rows: [Row] = []
        var seen: Set<WindowToken> = []
        rows.reserveCapacity(wire.count)
        seen.reserveCapacity(wire.count)
        for (index, row) in wire.enumerated() {
            let number = index + 1
            guard let id = ConfigScriptWindowID.decode(Self.bytes(row.window_id)) else {
                throw Self.failure(number, "id must be a session-scoped window ID")
            }
            guard seen.insert(id.token).inserted else {
                throw Self.failure(number, "the window already appears in this batch")
            }
            let source = row.from_workspace_id.data == nil ? nil : try Self.workspaceId(
                row.from_workspace_id, field: "fromWorkspaceId", row: number
            )
            rows.append(Row(id: id, fromWorkspaceId: source, action: try Self.action(row, at: number)))
        }
        self.rows = rows
    }

    private static func action(_ row: omni_config_batch_row, at number: Int) throws(ConfigScriptError) -> Action {
        switch row.action {
        case OMNI_CONFIG_BATCH_MOVE_TO_WORKSPACE:
            return try .moveToWorkspace(workspaceId(row.workspace_id, field: "workspaceId", row: number))
        case OMNI_CONFIG_BATCH_PLACE_IN_OWN_COLUMN:
            guard row.slot > 0, row.slot <= OMNI_CONFIG_MAX_SAFE_INTEGER, let slot = Int(exactly: row.slot) else {
                throw failure(number, "slot must be a positive safe integer")
            }
            return .placeInOwnColumn(slot)
        default:
            throw failure(number, "unknown action")
        }
    }

    private static func workspaceId(
        _ span: omni_config_span, field: String, row: Int
    ) throws(ConfigScriptError) -> WorkspaceDescriptor.ID {
        let uuidByteLength = 36
        guard span.length == uuidByteLength,
              let id = WorkspaceDescriptor.ID(uuidString: String(decoding: bytes(span), as: UTF8.self))
        else { throw failure(row, "\(field) must be a workspace UUID") }
        return id
    }

    private static func bytes(_ span: omni_config_span) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: span.data, count: span.length)
    }

    private static func failure(_ row: Int, _ reason: String) -> ConfigScriptError {
        ConfigScriptError(line: nil, message: "batch row \(row): \(reason)")
    }
}

extension ConfigScriptStage {
    static var batchCallback: omni_config_batch_callback {
        { context, rows, count, location, error, capacity in
            guard let rows else { return false }
            return Self.dispatch(into: context, at: location, error: error, capacity: capacity) {
                () throws(ConfigScriptError) in
                try .batch(ConfigScriptBatchRequest(wire: UnsafeBufferPointer(start: rows, count: count)))
            }
        }
    }
}
