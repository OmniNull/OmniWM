// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DwindleBalanceRecoveryTests: XCTestCase {
    func testBalanceRetriesAWindowThatHasStartedAcceptingResizes() throws {
        try exerciseBalance(acceptsResize: true)
    }

    func testBalancePreservesAGenuineDisplayWidthMinimum() throws {
        try exerciseBalance(acceptsResize: false)
    }

    private func exerciseBalance(acceptsResize: Bool) throws {
        let controller = WindowAdmissionTestSupport.controller()
        controller.serviceLifecycleManager.connectAXFrameCallbacks(controller)
        controller.motionPolicy.animationsEnabled = false
        controller.settings.animationsEnabled = false
        let manager = controller.workspaceManager
        let ax = controller.axManager
        let ledger = ax.frameLedger
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let desktop = screen.divided(atDistance: 30, from: .maxYEdge).remainder
        let monitor = Monitor(
            id: .init(displayId: 467605), displayId: 467605,
            frame: screen, visibleFrame: desktop, hasNotch: false, name: "Dwindle launch"
        )
        manager.applyMonitorConfigurationChange([monitor])
        let name = "625"
        let workspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: name, layoutType: .dwindle, controller: controller
        ))
        _ = manager.focusWorkspace(named: name)
        controller.enableDwindleLayout()
        let first = WindowToken(pid: 467606, windowId: 467607)
        let second = WindowToken(pid: first.pid + 1, windowId: first.windowId + 1)
        let peerWidth: CGFloat = 210
        let peerFloor = CGSize(width: peerWidth, height: 130)
        _ = WindowAdmissionTestSupport.track(first, in: workspace, controller: controller)
        manager.setCachedConstraints(.init(minSize: peerFloor, maxSize: .zero, isFixed: false), for: first)

        func layout() throws -> WorkspaceLayoutPlan {
            try XCTUnwrap(manager.withEngineMutationScope {
                controller.dwindleLayoutHandler.layoutWithDwindleEngine(activeWorkspaces: [workspace]).first
            })
        }

        func target(_ token: WindowToken, in plan: WorkspaceLayoutPlan) throws -> AXFrameApplicationTarget {
            let change = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == token })
            let executor = controller.layoutRefreshController.diffExecutor
            return try XCTUnwrap(executor.prepareFrameOnlyUpdates([change], controller: controller).frameUpdates.first)
        }

        func request(_ target: AXFrameApplicationTarget) -> AXFrameApplicationRequest? {
            ledger.prepareFrameApplication(target, isRetry: false, terminalObserver: nil).request
        }

        func refuse(_ write: AXFrameApplicationRequest, width: CGFloat) throws -> CGRect {
            var observed = write.frame
            observed.size.width = width
            func report(_ attempt: AXFrameApplicationRequest) {
                ax.handleFrameApplyResults([WindowAdmissionTestSupport.verificationMismatchFrameResult(
                    request: attempt, observed: observed
                )])
            }
            report(write)
            let retry = try XCTUnwrap(ax.pendingFrameRetry(for: write.windowId))
            _ = ax.cancelPendingFrameRetry(for: write.windowId)
            let final = try XCTUnwrap(ledger.prepareFrameApplication(
                retry.applicationTarget(windowId: write.windowId), isRetry: true, terminalObserver: nil
            ).request)
            report(final)
            XCTAssertNil(ax.pendingFrameRetry(for: write.windowId))
            XCTAssertTrue(ledger.hasTerminalRefusal(for: write.windowId))
            return observed
        }

        _ = try layout()
        controller.axEventHandler.trackPreparedCreate(.init(
            windowId: UInt32(second.windowId), token: second, axRef: WindowAdmissionTestSupport.axRef(for: second),
            ruleEffects: .none, admissionHints: .none, appFullscreen: false,
            replacementMetadata: .init(workspaceId: workspace, mode: .tiling, frame: desktop),
            structuralReplacementMatch: nil, observedFrame: desktop
        ))
        let declared = CGSize(width: 150, height: peerFloor.height)
        manager.setCachedConstraints(.init(minSize: declared, maxSize: .zero, isFixed: false), for: second)
        let original = try target(second, in: layout())
        _ = try refuse(XCTUnwrap(request(original)), width: desktop.width)
        let adjusted = try layout()
        let right = try refuse(XCTUnwrap(request(target(second, in: adjusted))), width: desktop.width)
        let left = try refuse(XCTUnwrap(request(target(first, in: adjusted))), width: peerWidth)
        XCTAssertTrue(left.intersects(right))
        let blocked = try target(second, in: layout())
        XCTAssertNil(request(blocked))
        XCTAssertNotNil(ledger.enforcedSizePlacement(for: second.windowId, targetFrame: blocked.frame))

        controller.dwindleLayoutHandler.balanceSizes()
        XCTAssertEqual(manager.observedSizeEvidence(for: second)?.minSize.width, desktop.width)
        XCTAssertTrue(ledger.hasTerminalRefusal(for: first.windowId))
        XCTAssertNil(ledger.enforcedSizePlacement(for: second.windowId, targetFrame: blocked.frame))
        let balanced = try target(second, in: layout())
        XCTAssertEqual(balanced.frame, blocked.frame)
        let retry = try XCTUnwrap(request(balanced))
        XCTAssertTrue(retry.verify)
        XCTAssertEqual(retry.components, .all)
        XCTAssertNil(request(balanced))
        if acceptsResize {
            ax.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: retry)])
            XCTAssertNil(manager.observedSizeEvidence(for: second))
            let restored = try layout()
            let recovered = try target(second, in: restored)
            XCTAssertEqual(recovered.frame, original.frame)
            XCTAssertFalse(try target(first, in: restored).frame.intersects(recovered.frame))
        } else {
            _ = try refuse(retry, width: desktop.width)
            XCTAssertEqual(manager.observedSizeEvidence(for: second)?.minSize.width, desktop.width)
            XCTAssertNil(request(balanced))
        }
    }
}
