// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WorkspacePostLayoutTraceTests: XCTestCase {
    private let generation: UInt64 = 1

    func testRejectedTransitionReportsAllCheckedWatermarksAtTheForwardedSequence() throws {
        let manager = InputControllerTestSupport.controller(for: self).workspaceManager
        let destination = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let planned = manager.worldSeq
        let checked: InvalidationDomain = [.workspace, .focus]
        let preview = WorkspacePostLayoutTrace.Preview(serial: 2, route: .keyboardPreview)
        let target = WindowToken(pid: getpid(), windowId: 901)
        beginCapture()
        defer { endCapture() }
        var callbacks: [String] = []
        let invalidated = WorkspacePostLayoutTrace.observeInvalidation(
            {
                callbacks.append("placement-invalidated")
                WorkspacePostLayoutTrace.recordFallback()
            },
            transition: .init(destination: destination, target: target, preview: preview, hasPlacementCallback: true),
            generation: generation
        )
        let action = RefreshPostLayoutAction(
            workspaceSeqs: [destination: planned], domains: checked,
            action: { callbacks.append("submitted") },
            invalidatedAction: invalidated
        )
        manager.noteInvalidation(workspaceId: destination, domains: .workspace)
        let accepted = manager.worldSeq
        let forwarded = action.forwarded(
            by: [destination: AcceptedSeq(after: accepted, domains: checked)], currentAtEntry: [destination]
        )
        forwarded.runIfCurrent(using: manager)
        XCTAssertEqual(callbacks, ["submitted"])
        XCTAssertEqual(WorkspacePostLayoutTrace.shared.dump(), "none")

        manager.noteInvalidation(workspaceId: destination, domains: .layout)
        let layoutMark = manager.worldSeq
        manager.noteInvalidation(workspaceId: nil, domains: .workspace)
        let workspaceMark = manager.worldSeq
        manager.noteInvalidation(workspaceId: destination, domains: .focus)
        let focusMark = manager.worldSeq
        forwarded.runIfCurrent(using: manager)
        XCTAssertEqual(callbacks, ["submitted", "placement-invalidated"])

        let rows = traceRows()
        let failure = try XCTUnwrap(rows.first { $0["kind"] == "gate-rejected" })
        let callback = try XCTUnwrap(rows.first { $0["kind"] == "transition-callback" })
        let fallback = try XCTUnwrap(rows.first { $0["kind"] == "focus-fallback" })
        assertWatermarks(
            failure, destination: destination, planned: accepted, checked: checked,
            marks: .init(workspace: workspaceMark, layout: layoutMark, focus: focusMark)
        )
        assertCallback(
            callback, matches: failure, fallback: fallback,
            transition: .init(destination: destination, target: target, preview: preview, hasPlacementCallback: true)
        )
    }

    private func assertCallback(
        _ callback: [String: String], matches failure: [String: String], fallback: [String: String],
        transition: WorkspacePostLayoutTrace.Transition
    ) {
        XCTAssertEqual(failure["capture_gen"], String(generation))
        XCTAssertEqual(callback["callback"], "placement-invalidated")
        XCTAssertEqual(failure["gate_id"], callback["gate_id"])
        XCTAssertEqual(callback["gate_id"], fallback["gate_id"])
        XCTAssertEqual(callback["destination"], transition.destination.uuidString)
        XCTAssertEqual(callback["flight_serial"], transition.preview.map { String($0.serial) })
        XCTAssertEqual(callback["route"], transition.preview?.route.rawValue)
        XCTAssertEqual(callback["target"], transition.target.map { "\($0.pid):\($0.windowId)" })
    }

    private func assertWatermarks(
        _ failure: [String: String], destination: WorkspaceDescriptor.ID, planned: UInt64,
        checked: InvalidationDomain, marks: InvalidationMarks
    ) {
        XCTAssertEqual(failure["workspace"], destination.uuidString)
        XCTAssertEqual(failure["planned_seq"], String(planned))
        XCTAssertEqual(failure["checked_mask"], String(checked.rawValue))
        XCTAssertEqual(failure["rejected_mask"], String(checked.rawValue))
        XCTAssertEqual(failure["workspace_mark"], String(marks.workspace))
        XCTAssertEqual(failure["layout_mark"], String(marks.layout))
        XCTAssertEqual(failure["focus_mark"], String(marks.focus))
    }

    func testMissingWorkspaceHasNoRejectingDomainAndCaptureOffStillCallsInvalidation() throws {
        let manager = InputControllerTestSupport.controller(for: self).workspaceManager
        let missingWorkspace = UUID()
        var callbacks: [String] = []
        let action = RefreshPostLayoutAction(
            workspaceSeqs: [missingWorkspace: manager.worldSeq],
            action: { callbacks.append("submitted") },
            invalidatedAction: { callbacks.append("invalidated") }
        )
        beginCapture()
        defer { endCapture() }
        FrameEffectTraceContext.endCapture()
        action.runIfCurrent(using: manager)
        XCTAssertEqual(callbacks, ["invalidated"])
        XCTAssertEqual(WorkspacePostLayoutTrace.shared.dump(), "none")

        FrameEffectTraceContext.beginCapture(generation: generation)
        action.runIfCurrent(using: manager)
        XCTAssertEqual(callbacks, ["invalidated", "invalidated"])
        let failure = try XCTUnwrap(traceRows().first)
        XCTAssertEqual(failure["kind"], "gate-rejected")
        XCTAssertEqual(failure["workspace"], missingWorkspace.uuidString)
        XCTAssertEqual(failure["rejected_mask"], String(InvalidationDomain().rawValue))
        XCTAssertEqual(failure["workspace_mark"], "none")
    }

    private func beginCapture() {
        WorkspacePostLayoutTrace.Resource().beginCapture()
        FrameEffectTraceContext.beginCapture(generation: generation)
    }

    private func endCapture() {
        FrameEffectTraceContext.endCapture()
        let resource = WorkspacePostLayoutTrace.Resource()
        resource.endCapture()
        resource.releaseStorage()
    }

    private func traceRows() -> [[String: String]] {
        WorkspacePostLayoutTrace.shared.dump().split(separator: "\n").map { row in
            Dictionary(uniqueKeysWithValues: row.split(separator: " ").compactMap { word in
                let fields = word.split(separator: "=", maxSplits: 1)
                guard fields.count == 2 else { return nil }
                return (String(fields[0]), String(fields[1]))
            })
        }
    }
}
