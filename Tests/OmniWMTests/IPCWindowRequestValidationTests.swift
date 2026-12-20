// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMExternalClaims
import OmniWMIPC
import XCTest

@MainActor
final class IPCWindowRequestValidationTests: XCTestCase {
    func testOutOfRangeOpaqueWindowIDsReturnInvalidArguments() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "ipc-window-id-range")
        let sessionToken = "range-session"
        let executor = IPCWindowRequestExecutor(controller: controller, sessionToken: sessionToken)
        for windowId in [-1, Int(UInt32.max) + 1] {
            let opaque = IPCWindowOpaqueID.encode(
                pid: 4242, windowId: windowId, sessionToken: sessionToken
            )
            let request = IPCWindowRequest(name: .navigate, windowId: opaque)
            XCTAssertEqual(executor.handle(request), .invalidArguments)
        }
    }

    func testValidOpaqueWindowIDStillReportsAnExternalClaim() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "ipc-window-id-claimed")
        let sessionToken = "claim-session"
        let owner: pid_t = 4242
        let windowId: UInt32 = 101
        let gate = ExternalClaimGate.shared
        let snapshot = ExternalClaimSnapshot(
            revision: 1,
            producers: [
                ExternalClaimProducerState(
                    identity: ExternalClaimProducerIdentity(
                        id: UUID(), pid: getpid(),
                        startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
                    ),
                    generation: 1,
                    displayReservations: [],
                    displays: [],
                    windows: [ExternalClaimWindow(id: windowId, ownerPID: owner)]
                )
            ]
        )
        gate.install(snapshot)
        defer { gate.install(.empty) }
        let request = IPCWindowRequest(
            name: .navigate,
            windowId: IPCWindowOpaqueID.encode(
                pid: owner, windowId: Int(windowId), sessionToken: sessionToken
            )
        )
        let executor = IPCWindowRequestExecutor(
            controller: controller, sessionToken: sessionToken
        )
        XCTAssertEqual(executor.handle(request), .windowExternallyClaimed)
    }
}
