// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import XCTest

@MainActor
struct ConfigScriptWindowBatchFixture {
    static let sourceName = "1"
    static let writingName = "2"
    static let inboxName = "3"
    static let untouchedName = "4"
    static let chord = "Control+Option+Shift+B"

    let scriptFixture: ConfigScriptWindowFixture
    let display: Monitor

    var base: NiriGatherFixture {
        scriptFixture.base
    }

    var script: ConfigScriptController {
        scriptFixture.script
    }

    var controller: WMController {
        base.controller
    }

    var manager: WorkspaceManager {
        base.manager
    }

    var refresh: LayoutRefreshController {
        controller.layoutRefreshController
    }

    var source: WorkspaceDescriptor.ID {
        base.workspace(Self.sourceName)
    }

    var writing: WorkspaceDescriptor.ID {
        base.workspace(Self.writingName)
    }

    var inbox: WorkspaceDescriptor.ID {
        base.workspace(Self.inboxName)
    }

    var untouched: WorkspaceDescriptor.ID {
        base.workspace(Self.untouchedName)
    }

    var workspaces: [WorkspaceDescriptor.ID] {
        [source, writing, inbox, untouched]
    }

    struct Windows {
        let editor = 1
        let mail = 2
        let focused = 3
        let writingResident = 4
        let inboxResident = 5
        let untouchedResident = 6

        var all: [Int] {
            [editor, mail, focused, writingResident, inboxResident, untouchedResident]
        }
    }

    let windows = Windows()

    static func make() async throws -> Self {
        let display = NiriGatherFixture.monitor(displayId: 74_301)
        let names = [sourceName, writingName, inboxName, untouchedName]
        let base = try NiriGatherFixture(
            prefix: "config-window-batch",
            monitors: [display],
            workspaces: names.map { .init(name: $0, monitor: display) }
        )
        base.controller.settings.animationsEnabled = false
        let fixture = Self(scriptFixture: ConfigScriptWindowFixture(base: base), display: display)
        XCTAssertTrue(base.manager.setActiveWorkspace(fixture.source, on: display.id))
        let windows = fixture.windows
        base.add([windows.editor, windows.mail, windows.focused], to: fixture.source)
        base.add([windows.writingResident], to: fixture.writing)
        base.add([windows.inboxResident], to: fixture.inbox)
        base.add([windows.untouchedResident], to: fixture.untouched)
        try await fixture.scriptFixture.focus(windows.focused, on: sourceName)
        return fixture
    }

    func id(_ window: Int) -> String {
        scriptFixture.id(window)
    }

    func move(
        _ window: Int, to destination: WorkspaceDescriptor.ID, from source: WorkspaceDescriptor.ID? = nil
    ) -> String {
        """
        { action = "move-to-workspace", id = "\(id(window))",
          workspaceId = "\(destination.uuidString)"\(sourceField(source)) }
        """
    }

    func extract(_ window: Int, to slot: Int, from source: WorkspaceDescriptor.ID? = nil) -> String {
        """
        { action = "place-in-own-column", id = "\(id(window))", slot = \(slot)\(sourceField(source)) }
        """
    }

    private func sourceField(_ source: WorkspaceDescriptor.ID?) -> String {
        source.map { ", fromWorkspaceId = \"\($0.uuidString)\"" } ?? ""
    }

    func batch(_ rows: [String]) -> String {
        "omniwm.dispatch('batch', {\n" + rows.joined(separator: ",\n") + "\n})"
    }

    func loadKey(_ body: String, options: String = "") async throws {
        try await scriptFixture.load("""
        omniwm.keymap.set('\(Self.chord)', function(ctx)
        \(body)
        end\(options))
        """)
    }

    func stage(_ rows: [String], after: String = "") async throws -> [ConfigScriptDispatch] {
        let name = "Stage checked batch"
        try await scriptFixture.load("""
        omniwm.command('\(name)', function()
        \(batch(rows))
        \(after)
        end)
        """)
        return try await stageCommand(name)
    }

    func stageCommand(_ name: String) async throws -> [ConfigScriptDispatch] {
        let queue = try XCTUnwrap(script.callbackQueue)
        let command = try XCTUnwrap(script.acceptedCommands.first { $0.name == name })
        return try await queue.generation.invoke(function: command.function, context: ConfigScriptContext()).commands
    }

    func apply(_ commands: [ConfigScriptDispatch]) async throws {
        let queue = try XCTUnwrap(script.callbackQueue)
        try await queue.apply(
            commands,
            target: controller.configScriptTarget(),
            cause: nil,
            controller: controller,
            owner: script
        )
    }

    func enqueueKey() throws -> ConfigScriptCallbackQueue {
        let queue = try XCTUnwrap(script.callbackQueue)
        let binding = try XCTUnwrap(KeySymbolMapper.fromHumanReadable(
            Self.chord, hyperMask: controller.settings.hyperKeyModifiers.carbonMask
        ))
        let command = try XCTUnwrap(script.effectiveBindings.first { $0.binding.chordBinding == binding }?.command)
        XCTAssertEqual(controller.commandHandler.handleHotkeyInvocation(HotkeyInvocation(command: command)), .executed)
        return queue
    }

    func stop() {
        controller.stopConfigScript()
    }

    func enqueueClose(_ window: Int, generation: UInt64? = nil) throws {
        let token = base.token(window)
        let reference = try XCTUnwrap(manager.entry(for: token)?.axRef)
        let intake = controller.eventIntake
        controller.axEventHandler.windowInfoProvider = { _ in nil }
        XCTAssertTrue(intake.enqueue(.axWindow(.windowDestroyed(
            pid: token.pid,
            axRef: reference,
            callbackGeneration: generation
        ))))
    }

    func assertRefusal(
        _ commands: [ConfigScriptDispatch], row: Int, reason: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let before = Snapshot(self)
        var published: [ConfigScriptEventPayload] = []
        let observer = ConfigScriptEventObservers(controller: controller, kinds: [.windowMoveToWorkspace]) { _, event in
            published.append(event)
        }
        defer { observer.stop() }
        refresh.beginPerformanceCapture()
        defer { _ = refresh.endPerformanceCapture() }
        do {
            try await apply(commands)
            XCTFail("Expected a checked batch refusal", file: file, line: line)
        } catch let error as ConfigScriptError {
            XCTAssertEqual(error.line, commands.first?.line, file: file, line: line)
            XCTAssertTrue(
                error.message.localizedCaseInsensitiveContains("row \(row)"),
                error.message,
                file: file,
                line: line
            )
            if let reason {
                XCTAssertTrue(
                    error.message.localizedCaseInsensitiveContains(reason),
                    error.message,
                    file: file,
                    line: line
                )
            }
        }
        XCTAssertEqual(Snapshot(self), before, file: file, line: line)
        XCTAssertTrue(published.isEmpty, file: file, line: line)
        XCTAssertEqual(refresh.performanceSnapshot()?.refreshesEnqueued, 0, file: file, line: line)
    }

    private struct ColumnSnapshot: Equatable {
        let id: NodeId
        let tiles: [NodeId]
        let display: ColumnDisplay
        let active: Int
        let sizing: NiriColumnSizing
        let hidden: [Bool]

        @MainActor
        init(_ column: NiriContainer, using engine: NiriLayoutEngine) {
            id = column.id
            tiles = column.windowNodes.map(\.id)
            display = column.displayMode
            active = column.activeTileIdx
            sizing = NiriColumnSizing(column, engine: engine)
            hidden = column.windowNodes.map(\.isHiddenInTabbedMode)
        }
    }

    struct Snapshot: Equatable {
        let sequence: UInt64
        let focus: FocusSessionSnapshot
        let viewports: [WorkspaceDescriptor.ID: ViewportState]
        let entries: [WindowState?]
        let roots: [NodeId?]
        private let columns: [[ColumnSnapshot]]

        @MainActor
        init(_ fixture: ConfigScriptWindowBatchFixture) {
            let base = fixture.base
            sequence = base.manager.worldSeq
            focus = base.manager.focusSessionSnapshot
            viewports = base.manager.recordedViewportStates
            entries = fixture.windows.all.map { base.manager.entry(for: base.token($0)) }
            roots = fixture.workspaces.map { base.engine.root(for: $0)?.id }
            columns = fixture.workspaces.map { workspace in
                base.engine.columns(in: workspace).map { ColumnSnapshot($0, using: base.engine) }
            }
        }
    }
}
