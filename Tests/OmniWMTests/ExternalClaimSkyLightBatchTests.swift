// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ExternalClaimSkyLightBatchTests: XCTestCase {
    func testBatchMovesFilterClaimedWindowsBeforeBothTransactionBranches() {
        let gate = ExternalClaimGate.shared
        let pid = getpid()
        let normalWindow: UInt32 = 999_998
        let scopedWindow: UInt32 = 999_999
        let bindings = [normalWindow, scopedWindow].reduce(
            into: [ExternalClaimWindowKey: AXWindowRef]()
        ) { bindings, windowId in
            bindings[ExternalClaimWindowKey(id: windowId, ownerPID: pid)] = AXWindowRef(
                element: AXUIElementCreateApplication(pid), windowId: Int(windowId)
            )
        }
        gate.install(.empty, windowBindings: bindings, pendingWindowKeys: [])
        defer { gate.install(.empty) }
        let sky = SkyLight.shared

        XCTAssertEqual(
            sky.batchMoveWindows([
                (windowId: normalWindow, origin: CGPoint(x: 10, y: 20))
            ]),
            .submitted
        )
        XCTAssertTrue(gate.skyLightMoveIsSettled(windowID: normalWindow, observedBounds: nil))

        var scopedResult: SkyLight.TransactionSubmissionResult = .unavailable
        sky.withTransactionScope {
            scopedResult = sky.batchMoveWindows([
                (windowId: scopedWindow, origin: CGPoint(x: 30, y: 40))
            ])
        }
        XCTAssertEqual(scopedResult, .submitted)
        XCTAssertTrue(gate.skyLightMoveIsSettled(windowID: scopedWindow, observedBounds: nil))
        XCTAssertNil(sky.scopedTransaction)

        let claimedProbe = WindowServerInfo(
            id: normalWindow, pid: 1, level: 0,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100)
        )
        let unclaimedProbe = WindowServerInfo(
            id: normalWindow - 1, pid: 1, level: 0,
            frame: CGRect(x: 0, y: 0, width: 100, height: 100)
        )
        XCTAssertFalse(WMController.isEligiblePrivateAPIProbeWindow(
            claimedProbe, hasWorkspaceEntry: false
        ))
        XCTAssertTrue(WMController.isEligiblePrivateAPIProbeWindow(
            unclaimedProbe, hasWorkspaceEntry: false
        ))
        XCTAssertFalse(WMController.isEligiblePrivateAPIProbeWindow(
            unclaimedProbe, hasWorkspaceEntry: true
        ))
    }
}
