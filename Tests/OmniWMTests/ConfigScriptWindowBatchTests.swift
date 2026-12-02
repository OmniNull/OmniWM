// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptWindowBatchTests: XCTestCase {
    private typealias Fixture = ConfigScriptWindowBatchFixture

    func testShortcutRoutesTwoWindowsAndPublishesEveryFinalMembership() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        try await fixture.loadKey("""
        assert(not ctx.truncated.windows and not ctx.truncated.workspaces)
        local windows = {}
        local workspaces = {}
        for _, w in ctx.windows do windows[w.id] = w end
        for _, ws in ctx.workspaces do workspaces[ws.name] = ws.id end
        local editor = assert(windows['\(fixture.id(windows.editor))'])
        local mail = assert(windows['\(fixture.id(windows.mail))'])
        omniwm.dispatch('batch', {
            { action = 'move-to-workspace', id = editor.id,
              workspaceId = assert(workspaces['\(Fixture.writingName)']), fromWorkspaceId = workspaces[editor.workspace] },
            { action = 'move-to-workspace', id = mail.id,
              workspaceId = assert(workspaces['\(Fixture.inboxName)']), fromWorkspaceId = workspaces[mail.workspace] },
        })
        """, options: ", { reads = {'windows', 'workspaces'} }")

        let moves = [(windows.editor, fixture.writing), (windows.mail, fixture.inbox)]
        var publications: [ConfigScriptEventPayload] = []
        let observer = ConfigScriptEventObservers(controller: fixture.controller, kinds: [.windowMoveToWorkspace]) {
            kind, event in
            XCTAssertEqual(kind, .windowMoveToWorkspace)
            for (window, destination) in moves {
                XCTAssertEqual(fixture.manager.workspace(for: fixture.base.token(window)), destination)
                XCTAssertNotNil(fixture.base.node(window, in: destination))
            }
            publications.append(event)
        }
        defer { observer.stop() }
        try await fixture.scriptFixture.press(Fixture.chord)

        XCTAssertEqual(publications.count, moves.count)
        for ((window, destination), destinationName) in zip(moves, [Fixture.writingName, Fixture.inboxName]) {
            let event = try XCTUnwrap(publications.first { $0.id == fixture.id(window) })
            XCTAssertEqual(event.edge, .workspace(
                id: destination.uuidString, name: destinationName,
                previousId: fixture.source.uuidString, previousName: Fixture.sourceName
            ))
        }
    }

    func testCrossedMovesCommitOnceAndRequestOneRelayoutOfTheTouchedWorkspaces() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let base = fixture.base
        let (editor, resident) = (fixture.windows.editor, fixture.windows.writingResident)
        let editorNode = try XCTUnwrap(base.node(editor, in: fixture.source))
        let residentNode = try XCTUnwrap(base.node(resident, in: fixture.writing))
        let originalSource = base.layout(fixture.source)
        let originalWriting = base.layout(fixture.writing)
        let untouched = base.layout(fixture.untouched)
        let commands = try await fixture.stage([
            fixture.move(editor, to: fixture.writing, from: fixture.source),
            fixture.move(resident, to: fixture.source, from: fixture.writing)
        ])
        XCTAssertEqual(commands.count, 1)

        fixture.refresh.beginPerformanceCapture()
        defer { _ = fixture.refresh.endPerformanceCapture() }
        let before = base.lastTraceSequence()
        let focus = fixture.manager.focusSessionSnapshot
        try await fixture.apply(commands)
        let state = fixture.refresh.layoutState
        let request = try XCTUnwrap(state.activeRefresh ?? state.pendingRefresh)

        let commits = base.traceLines(after: before)
        XCTAssertEqual(commits.count, 1)
        XCTAssertTrue(commits.first?.contains("event=user_command label=niri_batch") == true)
        XCTAssertEqual(fixture.refresh.performanceSnapshot()?.refreshesEnqueued, 1)
        XCTAssertEqual(request.reason, .layoutCommand)
        XCTAssertEqual(request.affectedWorkspaceIds, Set([fixture.source, fixture.writing]))
        XCTAssertEqual(base.layout(fixture.source), originalSource.filter { $0 != [editor] } + [[resident]])
        XCTAssertEqual(base.layout(fixture.writing), originalWriting.filter { $0 != [resident] } + [[editor]])
        XCTAssertEqual(base.layout(fixture.untouched), untouched)
        XCTAssertTrue(base.node(editor, in: fixture.writing) === editorNode)
        XCTAssertTrue(base.node(resident, in: fixture.source) === residentNode)
        XCTAssertEqual(fixture.manager.focusSessionSnapshot, focus)
        try assertRestoredMembership(editor, in: fixture.writing, fixture: fixture)
        try assertRestoredMembership(resident, in: fixture.source, fixture: fixture)
    }

    func testMovesRememberedBackgroundSelectionsWithoutChangingFocus() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let base = fixture.base
        let windows = fixture.windows
        let survivingWindow = try XCTUnwrap(windows.all.max()) + 1
        base.add([survivingWindow], to: fixture.writing)
        base.select(windows.writingResident, in: fixture.writing)
        base.select(windows.inboxResident, in: fixture.inbox)
        let columns = base.layout(fixture.writing)
        let survivingColumns = columns.filter { $0 != [windows.writingResident] }
        let survivor = try XCTUnwrap(survivingColumns.first?.first)
        let expectedSelection = try XCTUnwrap(base.node(survivor, in: fixture.writing)?.id)
        let expectedActiveColumn = try XCTUnwrap(survivingColumns.firstIndex { $0.contains(survivor) })
        let focus = fixture.manager.focusSessionSnapshot
        let shownWorkspace = fixture.manager.activeWorkspace(on: fixture.display.id)?.id
        XCTAssertEqual(shownWorkspace, fixture.source)
        let commands = try await fixture.stage([
            fixture.move(windows.writingResident, to: fixture.untouched, from: fixture.writing),
            fixture.move(windows.inboxResident, to: fixture.source, from: fixture.inbox)
        ])

        try await fixture.apply(commands)

        XCTAssertEqual(base.layout(fixture.writing), survivingColumns)
        let viewport = fixture.manager.niriViewportState(for: fixture.writing)
        XCTAssertEqual(viewport.selectedNodeId, expectedSelection)
        XCTAssertEqual(viewport.activeColumnIndex, expectedActiveColumn)
        XCTAssertNil(fixture.manager.niriViewportState(for: fixture.inbox).selectedNodeId)
        XCTAssertEqual(fixture.manager.workspace(for: base.token(windows.writingResident)), fixture.untouched)
        XCTAssertEqual(fixture.manager.workspace(for: base.token(windows.inboxResident)), fixture.source)
        XCTAssertEqual(fixture.manager.focusSessionSnapshot, focus)
        XCTAssertEqual(fixture.manager.activeWorkspace(on: fixture.display.id)?.id, shownWorkspace)
    }

    private func assertRestoredMembership(
        _ window: Int, in workspace: WorkspaceDescriptor.ID, fixture: Fixture
    ) throws {
        let entry = try XCTUnwrap(fixture.manager.entry(for: fixture.base.token(window)))
        XCTAssertEqual(entry.workspaceId, workspace)
        XCTAssertEqual(entry.desiredState.workspaceId, workspace)
        XCTAssertEqual(entry.observedState.workspaceId, workspace)
        let restore = try XCTUnwrap(entry.restoreIntent)
        XCTAssertEqual(restore.workspaceId, workspace)
        let column = try XCTUnwrap(fixture.base.layout(workspace).firstIndex(of: [window]))
        XCTAssertEqual(restore.niriPlacement?.columnIndex, column)
        XCTAssertEqual(restore.niriPlacement?.tileIndex, [window].firstIndex(of: window))
    }

    func testExtractingTwoTabsUsesTheColumnOrderProducedByEarlierRows() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let base = fixture.base
        let windows = fixture.windows
        let thirdTab = try XCTUnwrap(windows.all.max()) + 1
        base.add([thirdTab], to: fixture.source)
        base.stack(windows.mail, onto: windows.editor, in: fixture.source)
        base.stack(thirdTab, onto: windows.editor, in: fixture.source)
        let first = try XCTUnwrap(base.engine.columns(in: fixture.source).first)
        let active = try XCTUnwrap(first.windowNodes.firstIndex { $0.token == base.token(windows.mail) })
        fixture.manager.withEngineMutationScope {
            first.displayMode = .tabbed
            first.setActiveTileIdx(active)
            base.engine.updateTabbedColumnVisibility(column: first)
        }
        try await fixture.scriptFixture.focus(windows.mail, on: Fixture.sourceName)
        let focus = fixture.manager.focusSessionSnapshot
        let before = base.layout(fixture.source)
        let sourceIndex = try XCTUnwrap(before.firstIndex { $0.contains(thirdTab) })
        let slotImmediatelyAfterSource = sourceIndex + 2
        let commands = try await fixture.stage([
            fixture.extract(windows.mail, to: slotImmediatelyAfterSource, from: fixture.source),
            fixture.extract(thirdTab, to: slotImmediatelyAfterSource, from: fixture.source)
        ])
        try await fixture.apply(commands)

        var final = before
        final[sourceIndex].removeAll { $0 == windows.mail || $0 == thirdTab }
        final.insert([windows.mail], at: slotImmediatelyAfterSource - 1)
        final.insert([thirdTab], at: slotImmediatelyAfterSource - 1)
        XCTAssertEqual(base.layout(fixture.source), final)
        XCTAssertEqual(first.activeWindow?.token, base.token(windows.editor))
        XCTAssertFalse(try XCTUnwrap(base.node(thirdTab, in: fixture.source)).isHiddenInTabbedMode)
        XCTAssertEqual(fixture.manager.focusSessionSnapshot, focus)
        XCTAssertEqual(
            fixture.manager.niriViewportState(for: fixture.source).selectedNodeId,
            base.node(windows.mail, in: fixture.source)?.id
        )
    }

    func testReordersThatRestoreTheOriginalOrderNeedNoCommit() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let (editor, mail) = (fixture.windows.editor, fixture.windows.mail)
        let layout = fixture.base.layout(fixture.source)
        let editorSlot = try XCTUnwrap(layout.firstIndex(of: [editor])) + 1
        let mailSlot = try XCTUnwrap(layout.firstIndex(of: [mail])) + 1
        let commands = try await fixture.stage([
            fixture.extract(editor, to: mailSlot),
            fixture.extract(mail, to: mailSlot)
        ])
        XCTAssertNotEqual(editorSlot, mailSlot)
        let before = Fixture.Snapshot(fixture)
        fixture.refresh.beginPerformanceCapture()
        defer { _ = fixture.refresh.endPerformanceCapture() }

        try await fixture.apply(commands)

        XCTAssertEqual(Fixture.Snapshot(fixture), before)
        XCTAssertEqual(fixture.refresh.performanceSnapshot()?.refreshesEnqueued, 0)
    }

    func testNoOpProducesNoCommitMembershipOrRefresh() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let slot = try XCTUnwrap(fixture.base.layout(fixture.source).firstIndex(of: [windows.editor])) + 1
        let commands = try await fixture.stage([
            fixture.extract(windows.editor, to: slot, from: fixture.source),
            fixture.move(windows.mail, to: fixture.source)
        ])
        let before = Fixture.Snapshot(fixture)
        var publications = 0
        let observer = ConfigScriptEventObservers(
            controller: fixture.controller,
            kinds: [.windowMoveToWorkspace]
        ) { _, _ in
            publications += 1
        }
        defer { observer.stop() }
        fixture.refresh.beginPerformanceCapture()
        defer { _ = fixture.refresh.endPerformanceCapture() }

        try await fixture.apply(commands)

        XCTAssertEqual(Fixture.Snapshot(fixture), before)
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(fixture.refresh.performanceSnapshot()?.refreshesEnqueued, 0)
    }

    func testInvalidLastDestinationAndSourceGuardLeaveTheWholeModelUnchanged() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let first = fixture.move(windows.editor, to: fixture.writing)
        let rejected = [
            (fixture.move(windows.mail, to: UUID()), "destination"),
            (fixture.move(windows.mail, to: fixture.inbox, from: fixture.writing), "source")
        ]
        let later = "omniwm.dispatch('window', 'move-column-to-first', '\(fixture.id(windows.focused))')"
        for (last, reason) in rejected {
            let rows = [first, last]
            let commands = try await fixture.stage(rows, after: later)
            XCTAssertEqual(commands.count, 2)
            try await fixture.assertRefusal(commands, row: rows.count, reason: reason)
        }
    }

    func testLastRowThatBecameIneligibleAfterStagingLeavesNoChanges() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let rows = [
            fixture.move(windows.editor, to: fixture.writing),
            fixture.move(windows.mail, to: fixture.inbox)
        ]
        let commands = try await fixture.stage(rows)
        XCTAssertTrue(fixture.manager.setWindowMinimized(true, token: fixture.base.token(windows.mail)))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        try await fixture.assertRefusal(commands, row: rows.count, reason: "minimized")
    }

    func testMoveRefusesANativeFocusedSelectedOrPendingFocusWindow() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let native = try await fixture.stage([fixture.move(windows.focused, to: fixture.writing)])
        XCTAssertEqual(fixture.manager.nativeManagedFocusToken, fixture.base.token(windows.focused))
        try await fixture.assertRefusal(native, row: 1, reason: "the focused window")

        let selected = try await fixture.stage([fixture.move(windows.mail, to: fixture.writing)])
        try await fixture.scriptFixture.focus(windows.mail, on: Fixture.sourceName)
        XCTAssertTrue(fixture.manager.clearNativeFocusOwner())
        XCTAssertEqual(fixture.manager.focusSessionSnapshot.selectedManagedToken, fixture.base.token(windows.mail))
        XCTAssertEqual(fixture.manager.focusSessionSnapshot.nativeFocusOwner, .none)
        try await fixture.assertRefusal(selected, row: 1, reason: "the focused window")

        let pending = try await fixture.stage([fixture.move(windows.editor, to: fixture.writing)])
        let pendingToken = fixture.base.token(windows.editor)
        _ = fixture.manager.beginManagedFocusRequest(
            pendingToken, in: fixture.source, onMonitor: fixture.display.id, requestId: fixture.manager.worldSeq + 1
        )
        XCTAssertEqual(fixture.manager.pendingFocusedToken, pendingToken)
        try await fixture.assertRefusal(pending, row: 1, reason: "about to get focus")
    }
}
