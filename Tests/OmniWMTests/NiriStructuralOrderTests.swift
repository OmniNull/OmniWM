// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import QuartzCore
import XCTest

@MainActor
final class NiriStructuralOrderTests: XCTestCase {
    @MainActor
    private final class Order {
        let selected = WindowToken(pid: 95_830, windowId: 95_831)
        let neighbor = WindowToken(pid: 95_830, windowId: 95_832)
        let floating = WindowToken(pid: 95_833, windowId: 95_834)
        var above: [WindowToken] = []
        var visits: [Int] = []
        var raises: [WindowToken] = []
        var jobs: [RunLoopJob] = []
        var accept = true
        var found = true

        func operations() -> WindowFocusOperations {
            WindowFocusOperations(
                activateApp: { _ in XCTFail("Unexpected activation") },
                focusSpecificWindow: { _, _, _ in XCTFail("Unexpected focus change") },
                raiseWindow: { _ in XCTFail("Synchronous raise") },
                visitWindowsAbove: { id, visit in
                    self.visits.append(id)
                    for token in self.above where !visit(token.windowId) { return false }
                    return self.found
                },
                enqueueRetryRaise: { pid, window, job, allowsHidden, _ in
                    XCTAssertFalse(allowsHidden)
                    self.raises.append(WindowToken(pid: pid, windowId: window.windowId))
                    self.jobs.append(job)
                    return self.accept
                }
            )
        }
    }

    func testSwapPreservesSelectedTileAbovePeerAndCoalescesReversals() throws {
        let order = Order()
        let controller = try makeController(order)
        order.above = [order.neighbor]
        let handler = controller.niriLayoutHandler
        handler.moveColumn(direction: .right)
        XCTAssertEqual(order.raises, [order.selected])
        handler.moveColumn(direction: .left)
        XCTAssertEqual(order.raises, [order.selected])
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, order.selected)
        let job = try XCTUnwrap(order.jobs.first)
        XCTAssertFalse(job.isCancelled)
        _ = controller.intentLedger.beginManagedRequest(
            token: order.neighbor,
            workspaceId: try XCTUnwrap(controller.activeWorkspace()?.id)
        )
        XCTAssertTrue(job.isCancelled)
    }

    func testConsumeAndExpelRaiseOnlySelectedTile() throws {
        for directional in [true, false] {
            let order = Order()
            let controller = try makeController(order)
            order.above = [order.neighbor]
            let handler = controller.niriLayoutHandler
            let consumed = directional ? handler.consumeOrExpelWindow(direction: .right) : handler
                .consumeWindowIntoColumn()
            XCTAssertTrue(consumed)
            XCTAssertEqual(order.raises, [order.selected])
            let job = try XCTUnwrap(order.jobs.first)
            XCTAssertNil(controller.intentLedger.completeDeferredRetryRaise(job: job))
            let expelled = directional ? handler.consumeOrExpelWindow(direction: .left) : handler
                .expelWindowFromColumn()
            XCTAssertTrue(expelled)
            XCTAssertEqual(order.raises, [order.selected, order.selected])
            XCTAssertNil(controller.intentLedger.activeManagedRequest)
        }
    }

    func testNoRaiseAboveFloatingWindowOrForTopmostTileOrUnknownOrder() throws {
        let order = Order()
        let controller = try makeController(order)
        let handler = controller.niriLayoutHandler
        XCTAssertFalse(handler.expelWindowFromColumn())
        XCTAssertTrue(order.visits.isEmpty)
        handler.moveColumn(direction: .right)
        XCTAssertEqual(order.visits, [order.selected.windowId])
        let workspace = try XCTUnwrap(controller.activeWorkspace()?.id)
        _ = WindowAdmissionTestSupport.track(order.floating, in: workspace, controller: controller)
        _ = controller.workspaceManager.setWindowMode(.floating, for: order.floating)
        order.above = [order.neighbor, order.floating]
        handler.moveColumn(direction: .left)
        order.above = [order.neighbor]
        order.found = false
        handler.moveColumn(direction: .right)
        XCTAssertTrue(order.raises.isEmpty)
    }

    func testRejectedWorkerDoesNotBlockNextCommandAndFocusLossCancels() throws {
        let order = Order()
        let controller = try makeController(order)
        order.above = [order.neighbor]
        order.accept = false
        controller.niriLayoutHandler.moveColumn(direction: .right)
        order.accept = true
        controller.niriLayoutHandler.moveColumn(direction: .left)
        XCTAssertEqual(order.raises, [order.selected, order.selected])
        let job = try XCTUnwrap(order.jobs.last)
        controller.intentLedger.cancelConfirmedWorkerRaise(unlessFocused: nil)
        XCTAssertTrue(job.isCancelled)
    }

    private func makeController(_ order: Order) throws -> WMController {
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "NiriStructuralOrderTests", windowFocusOperations: order.operations()
        )
        controller.axEventHandler.frontmostApplicationPIDProvider = { order.selected.pid }
        controller.settings.animationsEnabled = true
        controller.settings.niri.shrinkToFit = false
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        controller.layoutRefreshController.layoutState.hasCompletedInitialRefresh = true
        let manager = controller.workspaceManager
        let displayId: CGDirectDisplayID = 95_835
        let frame = CGRect(x: 0, y: 0, width: 1_600, height: 900)
        let monitor = Monitor(
            id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Structural Order"
        )
        manager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        _ = manager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        engine.animationClock = AnimationClock(time: CACurrentMediaTime())
        let tokens = [order.selected, order.neighbor]
        var selection: NodeId?
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
            let node = engine.addWindow(token: token, to: workspace, afterSelection: selection)
            if selection == nil { selection = node.id }
        }
        let span = frame.width / CGFloat(tokens.count)
        for column in engine.columns(in: workspace) {
            column.width = .fixed(span)
            column.cachedWidth = span
        }
        manager.updateNiriViewportState(
            ViewportState(activeColumnIndex: 0, viewOffset: 0, selectedNodeId: selection), for: workspace
        )
        _ = manager.confirmManagedFocus(order.selected, in: workspace, activateWorkspaceOnMonitor: false)
        return controller
    }
}
