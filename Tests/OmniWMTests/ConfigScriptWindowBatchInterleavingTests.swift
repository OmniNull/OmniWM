// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class ConfigScriptWindowBatchInterleavingTests: XCTestCase {
    private typealias Fixture = ConfigScriptWindowBatchFixture

    func testDuplicateLastRowRefusesBeforeAnyStagedEffectRuns() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let earlier = "omniwm.dispatch('window', 'move-column-to-first', '\(fixture.id(windows.focused))')"
        let rows = [
            fixture.move(windows.editor, to: fixture.writing),
            fixture.move(windows.editor, to: fixture.inbox)
        ]
        try await fixture.loadKey(earlier + "\n" + fixture.batch(rows))
        let snapshot = Fixture.Snapshot(fixture)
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

        let queue = try fixture.enqueueKey()
        await queue.waitUntilParked()

        let diagnostic = try XCTUnwrap(fixture.script.diagnostic)
        XCTAssertTrue(diagnostic.localizedCaseInsensitiveContains("row \(rows.count)"), diagnostic)
        XCTAssertEqual(Fixture.Snapshot(fixture), snapshot)
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(fixture.refresh.performanceSnapshot()?.refreshesEnqueued, 0)
    }

    func testQueuedCloseAfterStagingPreventsTheWholeBatch() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let rows = [
            fixture.move(windows.editor, to: fixture.writing),
            fixture.move(windows.mail, to: fixture.inbox)
        ]
        let commands = try await fixture.stage(rows)

        let intake = fixture.controller.eventIntake
        intake.open(sink: fixture.controller.eventInterpreter)
        defer { intake.close() }
        let app = fixture.base.token(windows.mail).pid
        let retired = (AppAXContextRegistry.contexts[app]?.callbackGeneration ?? 0) + 1
        try fixture.enqueueClose(windows.mail, generation: retired)
        XCTAssertNil(intake.firstQueuedClose(in: [fixture.base.token(windows.mail)]))
        try fixture.enqueueClose(windows.mail)
        XCTAssertTrue(intake.hasPendingEvents)

        guard case let .batch(request) = try XCTUnwrap(commands.first).operation else {
            return XCTFail("expected the staged batch")
        }
        let before = Fixture.Snapshot(fixture)
        XCTAssertThrowsError(try fixture.controller.performConfigScriptBatch(
            request, target: fixture.controller.configScriptTarget()
        )) { error in
            XCTAssertEqual(
                (error as? ConfigScriptDispatchRefusal)?.reason,
                "row \(rows.count): a close is queued for this window"
            )
        }
        XCTAssertEqual(Fixture.Snapshot(fixture), before)
        XCTAssertTrue(intake.hasPendingEvents)
        intake.drainNow()
        XCTAssertFalse(intake.hasPendingEvents)
        XCTAssertNil(fixture.manager.entry(for: fixture.base.token(windows.mail)))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        try await fixture.assertRefusal(commands, row: rows.count)
    }

    func testInterveningCommitRejectsAValidatedDetachedPlan() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let base = fixture.base
        let moving = try XCTUnwrap(base.node(fixture.windows.editor, in: fixture.source))
        let engine = base.engine
        let column = try XCTUnwrap(engine.findColumn(containing: moving, in: fixture.source))
        let layout = base.layout(fixture.source)
        let currentSlot = try XCTUnwrap(layout.firstIndex(of: [fixture.windows.editor])) + 1
        let otherSlot = try XCTUnwrap((1 ... layout.count).first { $0 != currentSlot })
        let row = NiriBatchRow(
            number: 1, token: moving.token, node: moving.id, column: column.id,
            source: fixture.source, destination: fixture.source, slot: otherSlot, sizing: nil, assignment: nil
        )
        let plan = try engine.planBatch([row], seq: fixture.manager.worldSeq, manager: fixture.manager)
        XCTAssertEqual(plan.edits.count, 1)
        XCTAssertTrue(fixture.manager.setWindowMinimized(true, token: base.token(fixture.windows.mail)))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertGreaterThan(fixture.manager.worldSeq, plan.seq)

        let snapshot = Fixture.Snapshot(fixture)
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

        XCTAssertFalse(fixture.manager.commitNiriBatch(plan))
        XCTAssertEqual(Fixture.Snapshot(fixture), snapshot)
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(fixture.refresh.performanceSnapshot()?.refreshesEnqueued, 0)
    }

    func testCommittedViewportGestureRefusesTheBatchWithoutSettlingTheGesture() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let commands = try await fixture.stage([fixture.move(fixture.windows.editor, to: fixture.writing)])
        let handler = fixture.controller.mouseEventHandler
        configureColumnGesture(fixture)
        let start = beginColumnGesture(fixture)
        defer { handler.abortActiveGestureIfNeeded() }

        XCTAssertTrue(handler.isViewportGestureActive)
        XCTAssertTrue(fixture.manager.animationDriver.trackpadGestureActive(in: fixture.source))
        try await fixture.assertRefusal(commands, row: 1)
        XCTAssertTrue(handler.isViewportGestureActive)
        XCTAssertEqual(fixture.manager.animationDriver.gestureSessionID(in: fixture.source), start)
    }

    func testAReleasedDragRefusesTheBatchOnlyWhileItsWindowIsUnsettled() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let windows = fixture.windows
        let commands = try await fixture.stage([fixture.move(windows.editor, to: fixture.writing)])
        let mouse = fixture.controller.mouseEventHandler
        let token = fixture.base.token(windows.focused)
        let frame = try XCTUnwrap(fixture.controller.niriLayoutHandler.settledFrames(in: fixture.source)?[token])
        mouse.dragAndRelease(inside: token, standingAt: frame)
        XCTAssertEqual(mouse.state.nativeTitleBarDrag?.phase, .awaitingFrameChange)

        mouse.nativeWindowFrameProvider = { _ in frame.offsetBy(dx: frame.width, dy: 0) }
        try await fixture.assertRefusal(commands, row: 1, reason: "drag")
        mouse.nativeWindowFrameProvider = { _ in frame }

        try await fixture.apply(commands)
        XCTAssertEqual(
            fixture.manager.workspace(for: fixture.base.token(windows.editor)), fixture.writing
        )
        XCTAssertEqual(mouse.state.nativeTitleBarDrag?.phase, .awaitingFrameChange)
    }

    private func configureColumnGesture(_ fixture: Fixture) {
        let settings = fixture.controller.settings.gestures
        settings.scrollEnabled = true
        settings.fingerCount = .three
        settings.workspaceSwipeEnabled = false
        settings.overviewGestureEnabled = false
        settings.windowMoveEnabled = false
        settings.windowResizeEnabled = false
        fixture.refresh.displayLinkActivationForTests = { _ in true }
    }

    private func beginColumnGesture(_ fixture: Fixture) -> AnimationDriver.GestureSessionID? {
        let handler = fixture.controller.mouseEventHandler
        var contacts = handler.state.contactSessions
        let firstContactSlot = 0
        if contacts.generation == 0 { contacts.generation = 1 }
        contacts.sessions[firstContactSlot] += 1
        handler.updateContactSessions(contacts)
        let contact = MultitouchContactSession(
            generation: contacts.generation, slot: firstContactSlot, session: contacts.sessions[firstContactSlot],
            senderId: nil
        )
        let center = fixture.display.visibleFrame
        let location = CGPoint(x: center.midX, y: center.midY)
        let start = CGPoint(x: 0.5, y: 0.5)
        let units = MouseEventHandler.GestureEventSnapshot.normalizedPositionToGestureUnits
        let beyondThreshold = TrackpadGestureIntent.recognitionThreshold / units * 2
        let fingers = fixture.controller.settings.gestures.fingerCount.rawValue
        let time = CACurrentMediaTime()
        let refreshRate = fixture.manager.niriViewportState(for: fixture.source).displayRefreshRate
        let frames: [(NSEvent.Phase, CGPoint)] = [
            (.began, start),
            (.changed, CGPoint(x: start.x - beyondThreshold, y: start.y))
        ]
        for (index, (phase, point)) in frames.enumerated() {
            handler.receiveTapGestureEvent(.init(
                location: location, phaseRawValue: phase.rawValue,
                timestamp: time + Double(index) / refreshRate,
                touches: Array(repeating: .init(phase: .moved, normalizedPosition: point), count: fingers),
                contactSession: contact
            ))
        }
        return fixture.manager.animationDriver.gestureSessionID(in: fixture.source)
    }

    func testFrameFailureAfterCommitKeepsTheBatchTopology() async throws {
        let fixture = try await Fixture.make()
        defer { fixture.stop() }
        let (editor, mail) = (fixture.windows.editor, fixture.windows.mail)
        fixture.base.stack(mail, onto: editor, in: fixture.source)
        let before = fixture.base.layout(fixture.source)
        let stackIndex = try XCTUnwrap(before.firstIndex { $0.contains(mail) })
        let slot = stackIndex + 2
        let valid = fixture.extract(mail, to: slot)
        let refusedRows = [valid, fixture.move(editor, to: UUID())]
        try await fixture.scriptFixture.load("""
        omniwm.command('Accept batch', function()
        \(fixture.batch([valid]))
        end)
        omniwm.command('Refuse batch', function()
        \(fixture.batch(refusedRows))
        end)
        """)
        let accepted = try await fixture.stageCommand("Accept batch")
        let refused = try await fixture.stageCommand("Refuse batch")
        var terminalResults: [AXFrameApplyResult] = []
        let pending = try prepareFrameWrite(for: mail, fixture: fixture) { terminalResults.append($0) }
        let ledger = fixture.controller.axManager.frameLedger

        try await fixture.assertRefusal(refused, row: refusedRows.count)
        XCTAssertEqual(ledger.pendingFrameWrite(for: pending.windowId), pending.frame)
        XCTAssertTrue(terminalResults.isEmpty)

        let sequence = fixture.base.lastTraceSequence()
        try await fixture.apply(accepted)
        XCTAssertEqual(fixture.base.traceLines(after: sequence).count, 1)
        XCTAssertEqual(terminalResults.map(\.writeResult.failureReason), [.cancelled])
        let committed = fixture.base.layout(fixture.source)
        var expected = before
        expected[stackIndex].removeAll { $0 == mail }
        expected.insert([mail], at: slot - 1)
        XCTAssertEqual(committed, expected)

        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(ledger.recentFrameWriteFailure(for: pending.windowId), .contextUnavailable)
        XCTAssertEqual(terminalResults.map(\.requestId), [pending.requestId])
        XCTAssertEqual(fixture.base.layout(fixture.source), committed)
        XCTAssertEqual(fixture.manager.workspace(for: fixture.base.token(mail)), fixture.source)
    }

    private func prepareFrameWrite(
        for window: Int, fixture: Fixture, terminal: @escaping AXFrameApplicationTerminalObserver
    ) throws -> AXFrameApplicationRequest {
        let token = fixture.base.token(window)
        let reference = try XCTUnwrap(fixture.manager.entry(for: token)?.axRef)
        let frame = fixture.display.visibleFrame.insetBy(
            dx: fixture.display.visibleFrame.width / 4,
            dy: fixture.display.visibleFrame.height / 4
        )
        let decision = fixture.controller.axManager.frameLedger.prepareFrameApplication(
            AXFrameApplicationTarget(pid: token.pid, window: reference, frame: frame),
            isRetry: false, terminalObserver: terminal
        )
        XCTAssertTrue(decision.deliveries.isEmpty)
        return try XCTUnwrap(decision.request)
    }
}
