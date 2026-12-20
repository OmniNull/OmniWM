// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

@MainActor
final class ExternalClaimFocusTests: XCTestCase {
    func testFocusedClaimedWindowReconcilesExternalFocusWithoutAdmission() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "external-claim-focus")
        let workspace = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let pid = getpid()
        let existing = WindowToken(pid: pid, windowId: 930_001)
        let claimed = WindowToken(pid: pid, windowId: 930_002)
        _ = WindowAdmissionTestSupport.track(existing, in: workspace, controller: controller)
        let claimedAXRef = WindowAdmissionTestSupport.track(
            claimed, in: workspace, controller: controller
        )
        XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
            existing, in: workspace, activateWorkspaceOnMonitor: false
        ))
        XCTAssertEqual(controller.workspaceManager.nativeFocusOwner, .managed(existing))
        controller.hasStartedServices = true
        controller.axEventHandler.frontmostApplicationPIDProvider = { pid }
        let gate = ExternalClaimGate.shared
        gate.install(snapshot(windows: [ExternalClaimWindow(
            id: UInt32(claimed.windowId), ownerPID: pid
        )]))
        defer {
            gate.install(.empty)
            controller.hasStartedServices = false
            controller.axEventHandler.cleanup()
        }

        try deliverFocus(
            claimedAXRef, token: claimed, to: controller
        )

        XCTAssertEqual(
            controller.workspaceManager.nativeFocusOwner,
            .external(pid: pid, windowId: claimed.windowId)
        )
        XCTAssertNotNil(controller.workspaceManager.entry(for: claimed))
    }

    func testFocusedOwnerReservedWindowReconcilesExternalFocusWithoutAdmission() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "external-claim-owner-focus")
        let workspace = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let pid = getpid()
        let existing = WindowToken(pid: pid, windowId: 930_011)
        let held = WindowToken(pid: pid, windowId: 930_012)
        _ = WindowAdmissionTestSupport.track(existing, in: workspace, controller: controller)
        XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
            existing, in: workspace, activateWorkspaceOnMonitor: false
        ))
        controller.hasStartedServices = true
        controller.axEventHandler.frontmostApplicationPIDProvider = { pid }
        let gate = ExternalClaimGate.shared
        gate.install(snapshot(windowOwnerReservations: [
            ExternalClaimWindowOwnerReservation(token: UUID(), ownerPID: pid)
        ]))
        defer {
            gate.install(.empty)
            controller.hasStartedServices = false
            controller.axEventHandler.cleanup()
        }

        try deliverFocus(
            WindowAdmissionTestSupport.axRef(for: held), token: held, to: controller
        )

        XCTAssertEqual(
            controller.workspaceManager.nativeFocusOwner,
            .external(pid: pid, windowId: held.windowId)
        )
        XCTAssertNil(controller.workspaceManager.entry(for: held))
        XCTAssertEqual(controller.externalClaimCoordinator.heldWindowCount, 1)
    }

    private func deliverFocus(
        _ axRef: AXWindowRef, token: WindowToken, to controller: WMController
    ) throws {
        let handler = controller.axEventHandler
        let observation = handler.beginActivationObservation(
            pid: token.pid, source: .focusedWindowChanged,
            causalGeneration: nil, controller: controller
        )
        handler.handleActivationFactsResolved(ActivationFacts(
            pid: token.pid,
            source: .focusedWindowChanged,
            origin: .external,
            observationGeneration: observation,
            requestedAtSeq: EventIntake.currentSeq(),
            focusedWindow: FocusedWindowFact(
                axRef: axRef, isFullscreen: false, isSystemModalSurface: false
            ),
            appVisibilityGeneration: controller.workspaceManager
                .appVisibilityGeneration(for: token.pid)
        ))
    }

    private func snapshot(
        windows: [ExternalClaimWindow] = [],
        windowOwnerReservations: [ExternalClaimWindowOwnerReservation] = []
    ) -> ExternalClaimSnapshot {
        ExternalClaimSnapshot(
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
                    windows: windows,
                    windowOwnerReservations: windowOwnerReservations
                )
            ]
        )
    }
}
