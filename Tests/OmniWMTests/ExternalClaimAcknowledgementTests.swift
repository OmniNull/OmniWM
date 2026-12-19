// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import OmniWMIPC
import XCTest

@MainActor
final class ExternalClaimAcknowledgementTests: XCTestCase {
    func testWithheldWindowErrorIsExposedOnTheIPCContract() {
        XCTAssertEqual(IPCErrorCode.windowExternallyClaimed.rawValue, "window_externally_claimed")
        let response = IPCApplicationBridge.response(
            for: .windowExternallyClaimed, id: "withheld", kind: .window
        )
        XCTAssertEqual(response.code, .windowExternallyClaimed)
        XCTAssertFalse(response.ok)
    }

    func testAcknowledgementReportsAppliedAndSkippedResources() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "external-claim-ack")
        let root = FileManager.default.temporaryDirectory
            .appending(path: "OmniWMExternalClaimAckTests/\(UUID().uuidString)/external-claims")
        let store = ExternalClaimStore(paths: ExternalClaimPaths(rootDirectory: root))
        let coordinator = ExternalClaimCoordinator(controller: controller, store: store)
        coordinator.setEnabled(true)
        defer {
            coordinator.setEnabled(false)
            ExternalClaimGate.shared.install(.empty)
            try? FileManager.default.removeItem(at: root)
        }
        coordinator.applyAcceptedSnapshot(ExternalClaimSnapshot(
            revision: store.snapshot.revision + 1, producers: []
        ))
        XCTAssertEqual(ExternalClaimGate.shared.snapshot(), store.snapshot)
        let session = try XCTUnwrap(coordinator.currentSession)
        let producerID = UUID()
        let document = ExternalClaimDocument(
            session: session,
            producer: ExternalClaimProducerIdentity(
                id: producerID,
                pid: getpid(),
                startTime: try XCTUnwrap(ExternalClaimStartTime.current(pid: getpid()))
            ),
            generation: 2,
            displays: [ExternalClaimDisplay(id: CGMainDisplayID())],
            windows: [ExternalClaimWindow(id: 9_999_999, ownerPID: 9_999_999)]
        )
        try ExternalClaimFiles.writeAtomically(
            JSONEncoder().encode(document),
            to: store.claimPaths.claim(producerID: producerID)
        )
        let snapshot = store.refreshNow()
        coordinator.applyAcceptedSnapshot(snapshot)
        XCTAssertFalse(coordinator.writeReadyAcknowledgements(snapshot))

        let acknowledgement = try JSONDecoder().decode(
            ExternalClaimAcknowledgement.self,
            from: Data(contentsOf: store.claimPaths.acknowledgement(producerID: producerID))
        )
        XCTAssertTrue(acknowledgement.isCurrent(
            session: session, producerID: producerID, generation: 2
        ))
        XCTAssertEqual(acknowledgement.skipped, [
            ExternalClaimSkippedResource(
                kind: .display, id: CGMainDisplayID(), reason: "mainDisplay"
            ),
            ExternalClaimSkippedResource(
                kind: .window, id: 9_999_999, ownerPID: 9_999_999,
                reason: "windowNotPresent"
            )
        ])
    }
}
