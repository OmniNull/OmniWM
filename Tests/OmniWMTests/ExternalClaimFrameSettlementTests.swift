// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ExternalClaimFrameSettlementTests: XCTestCase {
    func testClaimedFrameSubmissionCancelsAndSettlesTheRetainedObserver() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "external-claim-frame-retry")
        let manager = controller.axManager
        let pid = getpid()
        let target = AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(
                element: AXUIElementCreateApplication(pid), windowId: 800_001
            ),
            frame: CGRect(x: 20, y: 30, width: 640, height: 480)
        )
        let settlement = AXFrameSettlement(
            tokens: [WindowToken(pid: pid, windowId: target.windowId)]
        )
        let observer = try XCTUnwrap(settlement.observe(target))
        settlement.seal()
        let decision = manager.frameLedger.prepareFrameApplication(
            target, isRetry: false, terminalObserver: observer
        )
        XCTAssertNotNil(decision.request)

        let gate = ExternalClaimGate.shared
        gate.install(
            .empty,
            windowBindings: [
                ExternalClaimWindowKey(id: UInt32(target.windowId), ownerPID: pid):
                    target.expectedWindow
            ],
            pendingWindowKeys: []
        )
        defer { gate.install(.empty) }

        manager.enqueueFrameApplications([target], isRetry: true)

        XCTAssertTrue(settlement.isSettled)
        XCTAssertTrue(settlement.failed)
    }
}
