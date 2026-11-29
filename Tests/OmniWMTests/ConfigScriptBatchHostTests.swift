// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptBatchHostTests: XCTestCase {
    private let source = UUID()
    private let destination = UUID()
    private let session = ConfigScriptSession(id: 42)

    func testBatchStagesBothActionsAsOneEffectInRowOrder() async throws {
        let editor = WindowToken(pid: 700, windowId: 1)
        let preview = WindowToken(pid: 700, windowId: 2)
        let slot = Int(OMNI_CONFIG_MAX_SAFE_INTEGER)
        let statement = """
        omniwm.dispatch('batch', {
            \(move(editor, from: source)),
            \(place(preview, slot: String(slot)))
        })
        """
        let lines = ["omniwm.command('Batch', function()", statement, "end)"]
        let loaded = try await load(lines)
        let staged = try await invoke("Batch", in: loaded)
        XCTAssertEqual(staged.commands.count, 1)
        let dispatch = try XCTUnwrap(staged.commands.first)
        guard case let .batch(request) = dispatch.operation else { return XCTFail("Batch was not staged") }
        XCTAssertEqual(request.rows, [
            .init(id: (session, editor), fromWorkspaceId: source, action: .moveToWorkspace(destination)),
            .init(id: (session, preview), fromWorkspaceId: nil, action: .placeInOwnColumn(slot))
        ])
        XCTAssertEqual(dispatch.line, try XCTUnwrap(lines.firstIndex(of: statement)) + 1)
    }

    func testMalformedRowsNameTheRowAndCallerLine() async throws {
        let editor = WindowToken(pid: 700, windowId: 1)
        let preview = WindowToken(pid: 700, windowId: 2)
        let valid = move(editor, from: source)
        let cases = invalidRows(editor: editor, preview: preview, valid: valid)
        for (row, reason) in cases {
            let rows = [valid, row]
            let statement = "omniwm.dispatch('batch', { \(rows.joined(separator: ", ")) })"
            try await assertRejected(statement, message: "batch row \(rows.count): \(reason)")
        }
    }

    func testBatchRequiresAnExactDenseList() async throws {
        let editor = WindowToken(pid: 700, windowId: 1)
        let preview = WindowToken(pid: 700, windowId: 2)
        let first = move(editor, from: source)
        let second = move(preview, from: source)
        try await assertRejected("omniwm.dispatch('batch', { other = \(first) })", message: "consecutive indices")
        try await assertRejected("omniwm.dispatch('batch', { \(first), [3] = \(second) })", message: "batch row")
        try await assertRejected("omniwm.dispatch('batch', { \(first) }, nil)", message: "dense list of rows")
        try await assertRejected("omniwm.dispatch('batch', true)", message: "dense list of rows")
    }

    func testBatchRowsShareTheCallbackBudget() async throws {
        let limit = ConfigScriptBatchRequest.limit
        let prefix = windowId(WindowToken(pid: 700, windowId: 0)).dropLast()
        let source = """
        local rows = {}
        for i = 1, \(limit) do
            rows[i] = { action = 'place-in-own-column', id = '\(prefix)' .. tostring(i), slot = i }
        end
        omniwm.command('Over cap', function()
            omniwm.dispatch('batch', rows)
            omniwm.notify('extra')
        end)
        omniwm.command('Remaining', function()
            omniwm.notify('first')
            omniwm.dispatch('batch', rows)
        end)
        omniwm.command('Oversized', function()
            local oversized = table.clone(rows)
            oversized[#oversized + 1] = {}
            omniwm.dispatch('batch', oversized)
        end)
        omniwm.command('At cap', function()
            omniwm.dispatch('batch', rows)
            omniwm.dispatch('batch', {})
        end)
        omniwm.command('Empty', function() omniwm.dispatch('batch', {}) end)
        """
        let loaded = try await load([source])
        try await assertRejected("Over cap", in: loaded, message: "callback command limit")
        try await assertRejected("Remaining", in: loaded, message: "callback command limit")
        try await assertRejected("Oversized", in: loaded, message: "batch has at most \(limit) rows")
        let empty = try await invoke("Empty", in: loaded)
        XCTAssertTrue(empty.commands.isEmpty)
        let staged = try await invoke("At cap", in: loaded)
        XCTAssertEqual(staged.commands.count, 1)
        guard case let .batch(request)? = staged.commands.first?.operation
        else { return XCTFail("Batch was not staged") }
        XCTAssertEqual(request.rows.count, limit)
    }

    private func invalidRows(editor: WindowToken, preview: WindowToken, valid: String) -> [(String, String)] {
        let id = windowId(preview)
        let tooLarge = Int(OMNI_CONFIG_MAX_SAFE_INTEGER) + 1
        return [
            ("false", "expected a row table"),
            ("{ id = '\(id)' }", "action must be a string"),
            ("{ action = 'close', id = '\(id)' }", "action must be move-to-workspace or place-in-own-column"),
            (
                "{ action = 'move-to-workspace', id = '\(id)', workspaceId = '\(destination)', slot = 1 }",
                "unexpected row field"
            ),
            ("{ action = 'move-to-workspace', id = '\(id)', workspaceId = true }", "workspaceId must be a string"),
            (
                "{ action = 'move-to-workspace', id = '\(id)', workspaceId = '2' }",
                "workspaceId must be a workspace UUID"
            ),
            ("{ action = 'place-in-own-column', id = 'bad', slot = 1 }", "id must be a session-scoped window ID"),
            (
                "{ action = 'place-in-own-column', id = '\(id)', slot = 1, fromWorkspaceId = '2' }",
                "fromWorkspaceId must be a workspace UUID"
            ),
            (place(preview, slot: "'1'"), "slot must be a positive safe integer"),
            (place(preview, slot: "0"), "slot must be a positive safe integer"),
            (place(preview, slot: "1.5"), "slot must be a positive safe integer"),
            (place(preview, slot: String(tooLarge)), "slot must be a positive safe integer"),
            (valid, "the window already appears in this batch"),
            (place(editor, slot: "1"), "the window already appears in this batch")
        ]
    }

    private func windowId(_ token: WindowToken) -> String {
        ConfigScriptWindowID.string(token, session: session)
    }

    private func move(_ token: WindowToken, from source: UUID) -> String {
        """
        { action = 'move-to-workspace', id = '\(windowId(token))', workspaceId = '\(destination)', fromWorkspaceId = '\(source)' }
        """
    }

    private func place(_ token: WindowToken, slot: String) -> String {
        "{ action = 'place-in-own-column', id = '\(windowId(token))', slot = \(slot) }"
    }

    private func assertRejected(_ statement: String, message: String) async throws {
        let lines = ["omniwm.command('Batch', function()", statement, "end)"]
        let loaded = try await load(lines)
        let expectedLine = try XCTUnwrap(lines.firstIndex(of: statement)) + 1
        try await assertRejected("Batch", in: loaded, message: message, line: expectedLine)
    }

    private func assertRejected(
        _ command: String, in loaded: ConfigScriptEvaluation, message: String, line: Int? = nil
    ) async throws {
        let generation = try XCTUnwrap(loaded.generation)
        let function = try XCTUnwrap(loaded.namedCommands.first { $0.name == command }?.function)
        do {
            _ = try await generation.invoke(function: function, context: ConfigScriptContext())
            XCTFail("Accepted malformed batch: \(message)")
        } catch {
            if let line { XCTAssertEqual(error.line, line, error.message) }
            XCTAssertTrue(error.message.contains(message), error.message)
        }
    }

    private func load(_ lines: [String]) async throws -> ConfigScriptEvaluation {
        try await ConfigScriptLoader().evaluate(Data(lines.joined(separator: "\n").utf8), hyperMask: 0)
    }

    private func invoke(_ command: String, in loaded: ConfigScriptEvaluation) async throws -> ConfigScriptInvocation {
        let generation = try XCTUnwrap(loaded.generation)
        let function = try XCTUnwrap(loaded.namedCommands.first { $0.name == command }?.function)
        return try await generation.invoke(function: function, context: ConfigScriptContext())
    }
}
