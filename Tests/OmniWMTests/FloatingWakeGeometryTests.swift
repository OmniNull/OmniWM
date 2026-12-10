// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class FloatingWakeGeometryTests: XCTestCase {
    func testEarlyGeometryOnBothSidesOfWakePreservesTheExternalAnchor() throws {
        let fixture = try NiriWorkspaceScrollFixture(windowCount: 1)
        defer { fixture.stop() }
        let manager = fixture.manager
        let external = fixture.monitor
        let temporary = monitor(
            id: .init(displayId: external.displayId + 1),
            frame: CGRect(
                origin: external.frame.origin,
                size: CGSize(width: external.frame.width / 2, height: external.frame.height / 2)
            )
        )
        let externalFrame = insetFrame(on: external)
        let temporaryFrame = insetFrame(on: temporary)
        let token = trackFloatingWindow(on: fixture, frame: externalFrame)
        let anchor = try XCTUnwrap(manager.floatingState(for: token))
        XCTAssertTrue(external.frame.contains(temporaryFrame))
        XCTAssertFalse(temporary.frame.contains(externalFrame))

        try observe(temporaryFrame, from: temporary, token: token, fixture: fixture)
        XCTAssertEqual(manager.floatingState(for: token), anchor)
        XCTAssertEqual(manager.observedState(for: token)?.frame, externalFrame)

        manager.applyMonitorConfigurationChange([temporary])
        XCTAssertEqual(manager.monitorId(for: fixture.workspace), temporary.id)
        XCTAssertNil(manager.observedState(for: token)?.frame)
        try observe(externalFrame, from: external, token: token, fixture: fixture)
        XCTAssertEqual(manager.floatingState(for: token), anchor)

        manager.applyMonitorConfigurationChange([external])
        XCTAssertEqual(manager.monitorId(for: fixture.workspace), external.id)
        XCTAssertEqual(manager.resolvedFloatingFrame(for: token), externalFrame)
        XCTAssertEqual(frameWrites(for: token, on: external, fixture: fixture), [externalFrame])

        try observe(externalFrame, from: external, token: token, fixture: fixture)
        XCTAssertEqual(manager.observedState(for: token)?.frame, externalFrame)
        XCTAssertEqual(manager.floatingState(for: token), anchor)
        XCTAssertTrue(frameWrites(for: token, on: external, fixture: fixture).isEmpty)
    }

    func testObservationWaitsForTheCommittedBoundsWhenDisplayIDIsUnchanged() throws {
        let fixture = try NiriWorkspaceScrollFixture(windowCount: 1)
        defer { fixture.stop() }
        let display = fixture.monitor
        let frame = insetFrame(on: display)
        let token = trackFloatingWindow(on: fixture, frame: frame)
        let margin = frame.minX - display.frame.minX
        let revised = monitor(
            id: display.id, frame: display.frame.offsetBy(dx: margin / 2, dy: 0)
        )
        let movedFrame = insetFrame(on: revised)
        XCTAssertTrue(display.frame.contains(movedFrame))

        try observe(movedFrame, from: revised, token: token, fixture: fixture)
        XCTAssertEqual(fixture.manager.floatingState(for: token)?.lastFrame, frame)

        fixture.manager.applyMonitorConfigurationChange([revised])
        try observe(movedFrame, from: revised, token: token, fixture: fixture)
        XCTAssertEqual(fixture.manager.floatingState(for: token)?.lastFrame, movedFrame)
        XCTAssertEqual(fixture.manager.observedState(for: token)?.frame, movedFrame)
    }

    private func monitor(id: Monitor.ID, frame: CGRect) -> Monitor {
        Monitor(id: id, displayId: id.displayId, frame: frame, visibleFrame: frame, hasNotch: false, name: "Wake")
    }

    private func insetFrame(on monitor: Monitor) -> CGRect {
        let frame = monitor.visibleFrame
        return frame.insetBy(dx: frame.width / 8, dy: frame.height / 8)
    }

    private func trackFloatingWindow(on fixture: NiriWorkspaceScrollFixture, frame: CGRect) -> WindowToken {
        let pid: pid_t = 95_302
        let token = WindowToken(pid: pid, windowId: Int(pid))
        _ = fixture.manager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId,
            to: fixture.workspace, mode: .floating
        )
        fixture.manager.updateFloatingGeometry(frame: frame, for: token, referenceMonitor: fixture.monitor)
        return token
    }

    private func observe(
        _ frame: CGRect, from monitor: Monitor, token: WindowToken, fixture: NiriWorkspaceScrollFixture
    ) throws {
        fixture.controller.axEventHandler.updateFloatingWindowGeometryAndMonitorMembership(
            entry: try XCTUnwrap(fixture.manager.entry(for: token)),
            frame: frame,
            sampledDisplay: .init(id: monitor.id, frame: monitor.frame)
        )
    }

    private func frameWrites(
        for token: WindowToken, on monitor: Monitor, fixture: NiriWorkspaceScrollFixture
    ) -> [CGRect] {
        let refresh = fixture.controller.layoutRefreshController
        var plan = EffectPlan(workspacePlans: [WorkspaceLayoutPlan(
            workspaceId: fixture.workspace,
            monitor: refresh.buildMonitorSnapshot(for: monitor),
            sessionPatch: WorkspaceSessionPatch(workspaceId: fixture.workspace, plannedSeq: fixture.manager.worldSeq),
            diff: WorkspaceLayoutDiff()
        )])
        refresh.applyWorkspaceMonitorRelocations([:], reconcileDurableState: true, to: &plan)
        return plan.workspacePlans[0].diff.frameChanges.filter { $0.token == token }.map(\.frame)
    }
}
