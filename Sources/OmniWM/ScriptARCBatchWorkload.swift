// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ScriptARCCounters

@MainActor
func measureWindowBatches(in directory: URL) async throws {
    let start = ContinuousClock.now
    for kind in ScriptARCWindowBatch.Kind.allCases {
        let root = directory.appendingPathComponent(kind.route)
        let warm = try await ScriptARCWindowBatch(directory: root.appendingPathComponent("warm"), kind: kind)
        defer { warm.close() }
        try await warm.measure(report: false)
        if kind.changesLayout {
            let audit = try await ScriptARCWindowBatch(directory: root.appendingPathComponent("sample"), kind: kind)
            defer { audit.close() }
            try await audit.measure(report: true)
        } else {
            try await warm.measure(report: true)
        }
    }
    print("batch-audit duration=\(start.duration(to: .now))")
}

@MainActor
private struct ScriptARCWindowBatch {
    enum Kind: String, CaseIterable {
        case absent
        case single
        case multi
        case refused

        var route: String {
            "batch/" + rawValue
        }

        var changesLayout: Bool {
            self == .single || self == .multi
        }
    }

    private static let chord = "Control+Option+B"
    private static let nativeRowsPerWorkspace = 4
    private static let diagnosticFileURL = URL(fileURLWithPath: "/script-arc-audit/batch/init.luau")
    private let fixture: ScriptARCFixture
    private let scene: BatchScene
    private let kind: Kind
    private let command: HotkeyCommand

    init(directory: URL, kind: Kind) async throws {
        self.kind = kind
        let fixture = try ScriptARCFixture(
            directory: directory, diagnosticFileURL: Self.diagnosticFileURL,
            nativeRowsPerWorkspace: Self.nativeRowsPerWorkspace
        )
        self.fixture = fixture
        let scene = try BatchScene(fixture: fixture)
        self.scene = scene
        let queue = try await fixture.acceptTitleScript("""
        omniwm.keymap.set("\(Self.chord)", function(c)
            \(scene.statement(kind, session: fixture.controller.scriptSession.identity))
        end)
        """)
        await queue.waitForAuditPark()
        command = try fixture.binding(Self.chord)
    }

    func close() {
        fixture.script.stop()
        fixture.controller.layoutRefreshController.resetState()
    }

    func measure(report: Bool) async throws {
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        let sequence = manager.worldSeq
        let transactionsBefore = batchCommitCount(manager)
        let focus = manager.nativeManagedFocusToken
        let viewports = scene.workspaces.map { manager.niriViewportState(for: $0) }
        refresh.beginPerformanceCapture()
        defer { _ = refresh.endPerformanceCapture() }
        script_arc_batch_reset()
        precondition(fixture.key(command, measured: true) == .executed)
        try await fixture.measureWorker(seed: false)
        scene.checkLayout(kind, in: controller)
        let changed: UInt64 = kind.changesLayout ? 1 : 0
        precondition(batchCommitCount(manager) == transactionsBefore + Int(changed))
        if !kind.changesLayout { precondition(manager.worldSeq == sequence) }
        precondition(manager.nativeManagedFocusToken == focus)
        precondition(refresh.performanceCounters?.refreshesEnqueued == changed)
        precondition(refresh.performanceCounters?.refreshesStarted == 0)
        if kind.changesLayout {
            precondition(refresh.layoutState.pendingRefresh?.affectedWorkspaceIds == scene.touchedWorkspaces(kind))
        } else {
            precondition(refresh.layoutState.pendingRefresh == nil)
            precondition(scene.workspaces.map { manager.niriViewportState(for: $0) } == viewports)
        }
        if kind == .refused {
            precondition(fixture.script.diagnostic?.contains("batch row 2") == true)
        } else {
            precondition(fixture.script.diagnostic == nil)
        }
        if report {
            script_arc_report(kind.route, "key/idle", 1)
            script_arc_batch_report(kind.route)
            scene.reportProjectionExpectation(kind)
        }
    }

    private func batchCommitCount(_ manager: WorkspaceManager) -> Int {
        manager.reconcileTraceDump().split(separator: "\n").count {
            $0.contains("event=user_command label=niri_batch")
        }
    }
}

@MainActor
private struct BatchScene {
    private let left: WorkspaceDescriptor.ID
    private let right: WorkspaceDescriptor.ID
    private let columns: [[[WindowToken]]]

    var workspaces: [WorkspaceDescriptor.ID] {
        [left, right]
    }

    init(fixture: ScriptARCFixture) throws {
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        guard let left = manager.workspace(for: fixture.token),
              let right = manager.workspaceId(for: "2", createIfMissing: false),
              let monitor = manager.monitor(for: left)
        else { throw ScriptARCError("Missing checked window batch audit workspaces") }
        self.left = left
        self.right = right

        controller.settings.borders.enabled = false
        controller.settings.island.enabled = false
        refresh.layoutState.isRefreshSuspendedForLockScreen = true
        refresh.layoutState.backingScaleByDisplay = [monitor.displayId: monitor.backingScale]
        let engine = NiriLayoutEngine()
        manager.niriEngine = engine
        controller.niriLayoutHandler.syncMonitorsToNiriEngine()
        for workspace in [left, right] {
            let tokens = manager.tiledEntries(in: workspace).map(\.token)
            manager.withEngineMutationScope(in: workspace) {
                _ = engine.syncWindows(tokens, in: workspace, selectedNodeId: nil)
            }
        }
        columns = [left, right].map { workspace in
            engine.columns(in: workspace).map { $0.windowNodes.map(\.token) }
        }
        precondition(columns.allSatisfy { $0.count > 1 && $0.allSatisfy { $0.count == 1 } })
        precondition(refresh.layoutState.pendingRefresh == nil && refresh.layoutState.activeRefresh == nil)
    }

    func touchedWorkspaces(_ kind: ScriptARCWindowBatch.Kind) -> Set<WorkspaceDescriptor.ID> {
        switch kind {
        case .absent,
             .refused: []
        case .single: [left]
        case .multi: [left, right]
        }
    }

    func statement(_ kind: ScriptARCWindowBatch.Kind, session: ConfigScriptSession) -> String {
        let leftId = ConfigScriptWindowID.string(columns[0].last![0], session: session)
        let rightId = ConfigScriptWindowID.string(columns[1].last![0], session: session)
        switch kind {
        case .absent:
            return "assert(c.windowId and not c.windows and not c.workspaceWindows)"
        case .single:
            return """
            omniwm.dispatch("batch", {
                {action = "place-in-own-column", id = "\(leftId)", slot = 1, fromWorkspaceId = "\(left)"}
            })
            """
        case .multi,
             .refused:
            let secondDestination = kind == .refused ? Self.unknownWorkspace : left
            return """
            omniwm.dispatch("batch", {
                {action = "move-to-workspace", id = "\(leftId)", workspaceId = "\(right)", fromWorkspaceId = "\(left)"},
                {action = "move-to-workspace", id = "\(rightId)", workspaceId = "\(secondDestination)", fromWorkspaceId = "\(right)"}
            })
            """
        }
    }

    private static let unknownWorkspace = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    func checkLayout(_ kind: ScriptARCWindowBatch.Kind, in controller: WMController) {
        let manager = controller.workspaceManager
        let engine = controller.niriEngine!
        let expected: [[[WindowToken]]] = switch kind {
        case .absent,
             .refused: columns
        case .single: [[columns[0].last!] + Array(columns[0].dropLast()), columns[1]]
        case .multi:
            [Array(columns[0].dropLast()) + [columns[1].last!], Array(columns[1].dropLast()) + [columns[0].last!]]
        }
        for (workspace, rows) in zip(workspaces, expected) {
            precondition(engine.columns(in: workspace).map { $0.windowNodes.map(\.token) } == rows)
            precondition(rows.allSatisfy { $0.allSatisfy { manager.workspace(for: $0) == workspace } })
        }
    }

    func reportProjectionExpectation(_ kind: ScriptARCWindowBatch.Kind) {
        let touched = touchedWorkspaces(kind)
        let copied = workspaces.indices.filter { touched.contains(workspaces[$0]) }.flatMap { columns[$0] }
        let members = copied.reduce(0) { $0 + $1.count }
        print("batch-expect/\(kind.route) roots=\(touched.count) columns=\(copied.count) windows=\(members)")
    }
}
