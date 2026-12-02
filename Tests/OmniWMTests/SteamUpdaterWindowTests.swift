// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class SteamUpdaterWindowTests: XCTestCase {
    func testFirstCreatedWindowIsAdmittedWhenSteamAXLookupFails() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SteamUpdaterCreate")
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        let handler = controller.axEventHandler
        defer {
            handler.cleanup()
            refresh.resetState()
        }
        let displayFrame = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let monitor = Monitor(
            id: .init(displayId: 72_000), displayId: 72_000, frame: displayFrame, visibleFrame: displayFrame,
            hasNotch: false, name: "Test", isMain: true
        )
        manager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(manager.activeWorkspaceOrFirst(on: monitor.id))
        let token = WindowToken(pid: 1_900_001, windowId: 72_002)
        let frame = CGRect(x: 150, y: 200, width: 400, height: 133)
        let windowId = UInt32(token.windowId)
        let info = WindowServerInfo(id: windowId, pid: token.pid, level: 0, frame: frame)
        handler.windowInfoProvider = { $0 == windowId ? info : nil }
        handler.createdWindowIdentityProvider = { observedToken in
            XCTAssertEqual(observedToken, token)
            return .init(axRef: nil, isSteamBootstrap: true)
        }
        let updater = TestApplication().updater(for: token)
        refresh.steamBootstrapForPID = { pid in
            guard pid == token.pid else { return nil }
            return .init { (updater, frame) }
        }
        refresh.beginInventoryStabilityBarrier()
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        await handler.lifecycleQueries.task?.value
        if refresh.layoutState.inventoryStabilityHeldFullRescan == nil {
            let identityLookup = try XCTUnwrap(handler.admissionRetryStateByWindowId[windowId]?.task)
            await identityLookup.value
        }
        let request = try XCTUnwrap(refresh.layoutState.inventoryStabilityHeldFullRescan)
        _ = try await refresh.buildFullEffectPlan(
            removalPayloads: [], scope: request.rescanScope, permitsMissingRetirement: true,
            relayoutWorkspaceIds: nil, postLayoutActions: []
        )

        let entry = try XCTUnwrap(manager.entry(for: token))
        XCTAssertEqual(entry.workspaceId, workspace.id)
        XCTAssertEqual(entry.mode, .floating)
        XCTAssertEqual(entry.target, .steamUpdater)
        XCTAssertEqual(entry.observedState.frame, frame)
        XCTAssertNil(handler.admissionRetryStateByWindowId[windowId])
    }

    func testUpdaterEntersWorkspaceAsFloatingAndKeepsItsWindowIdentity() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SteamUpdaterWindowTests")
        let manager = controller.workspaceManager
        let source = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let destination = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        let token = WindowToken(pid: 72_001, windowId: 72_002)
        let frame = CGRect(x: 150, y: 200, width: 400, height: 133)

        XCTAssertTrue(manager.addSteamUpdaterWindow(token, to: source, frame: frame))
        let entry = try XCTUnwrap(manager.entry(for: token))
        XCTAssertEqual(entry.target, .steamUpdater)
        XCTAssertEqual(entry.mode, .floating)
        XCTAssertNil(entry.axRef)
        XCTAssertEqual(entry.observedState.frame, frame)
        XCTAssertEqual(manager.floatingEntries(in: source).map(\.token), [token])
        XCTAssertFalse(manager.promoteLifetimeAuthorityForObservedTopLevelWindows([token]))

        manager.setWorkspace(for: token, to: destination)
        XCTAssertEqual(manager.floatingEntries(in: destination).map(\.token), [token])
        XCTAssertTrue(manager.floatingEntries(in: source).isEmpty)
        XCTAssertEqual(manager.removeWindow(pid: token.pid, windowId: token.windowId)?.token, token)
        XCTAssertNil(manager.entry(for: token))
    }

    func testUpdaterAdmissionDoesNotReplaceAnExistingAXWindow() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SteamUpdaterWindowTests")
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let token = WindowToken(pid: 72_001, windowId: 72_002)
        let reference = AXWindowRef(
            element: AXUIElementCreateApplication(token.pid), windowId: token.windowId
        )
        manager.addWindow(reference, pid: token.pid, windowId: token.windowId, to: workspace)

        XCTAssertFalse(manager.addSteamUpdaterWindow(
            token, to: workspace, frame: CGRect(x: 150, y: 200, width: 400, height: 133)
        ))
        XCTAssertEqual(manager.entry(for: token)?.target, .external(reference))
        XCTAssertEqual(manager.entry(for: token)?.mode, .tiling)
    }

    func testReturningToWorkspaceRetriesUnhide() async throws {
        let fixture = try restorationFixture()
        let (updater, application) = (fixture.updater, fixture.application)
        application.refusedUnhides = 1
        await updater.setWorkspaceVisible(false)?.value
        XCTAssertEqual(application.isHidden, true)

        await updater.setWorkspaceVisible(true)?.value
        XCTAssertEqual(application.unhideRequests, application.refusedUnhides + 1)
        XCTAssertEqual(application.isHidden, false)
        XCTAssertNotNil(fixture.controller.workspaceManager.entry(for: updater.token))
    }

    func testLeavingAgainWaitsForTheUpdaterWindowToOrderIn() async throws {
        let fixture = try restorationFixture()
        let (updater, application) = (fixture.updater, fixture.application)
        await updater.setWorkspaceVisible(false)?.value
        await updater.setWorkspaceVisible(true)?.value
        XCTAssertFalse(application.isHidden)

        application.isWindowOnScreen = false
        let previousRequests = application.hideRequests
        await updater.setWorkspaceVisible(false)?.value
        XCTAssertFalse(application.isHidden)
        XCTAssertEqual(application.hideRequests, previousRequests)

        application.isWindowOnScreen = true
        let otherWindow = WindowToken(pid: updater.token.pid, windowId: updater.token.windowId + 1)
        XCTAssertNil(updater.noteWindowOrderedIn(otherWindow))
        XCTAssertEqual(application.hideRequests, previousRequests)

        let requested = expectation(description: "native hide requested after the updater ordered in")
        application.onHideRequest = { _ in requested.fulfill() }
        fixture.controller.axEventHandler.handleCGSEvent(
            .visibilityChanged(windowId: UInt32(updater.token.windowId), orderedIn: true)
        )
        await fulfillment(of: [requested], timeout: failureBound)
        XCTAssertTrue(application.isHidden)
        XCTAssertEqual(application.hideRequests, previousRequests + 1)
        await fixture.controller.layoutRefreshController.retireSteamUpdaterWindow()?.value
        XCTAssertFalse(application.isHidden)
    }

    func testRetirementRetriesUnhideAndSharesRecoveryAcrossCalls() async throws {
        let fixture = try restorationFixture()
        let (updater, application) = (fixture.updater, fixture.application)
        let refresh = fixture.controller.layoutRefreshController
        application.refusedUnhides = 1
        await updater.setWorkspaceVisible(false)?.value
        XCTAssertEqual(application.isHidden, true)

        let restoration = try XCTUnwrap(refresh.retireSteamUpdaterWindow())
        let repeated = try XCTUnwrap(refresh.retireSteamUpdaterWindow())
        XCTAssertTrue(refresh.pendingSteamUpdaterRestoration?.updater === updater)
        XCTAssertNil(fixture.controller.workspaceManager.entry(for: updater.token))

        await restoration.value
        await repeated.value
        XCTAssertEqual(application.unhideRequests, application.refusedUnhides + 1)
        XCTAssertEqual(application.isHidden, false)
        XCTAssertNil(refresh.pendingSteamUpdaterRestoration)
    }

    func testFailedRestorationRetainsTheUpdaterForServiceStop() async throws {
        let fixture = try restorationFixture()
        let (controller, updater) = (fixture.controller, fixture.updater)
        let application = fixture.application
        let refresh = controller.layoutRefreshController
        application.refusedUnhides = 2
        await updater.setWorkspaceVisible(false)?.value

        let restoration = try XCTUnwrap(refresh.retireSteamUpdaterWindow())
        await restoration.value
        XCTAssertEqual(application.unhideRequests, application.refusedUnhides)
        XCTAssertEqual(application.isHidden, true)
        XCTAssertTrue(refresh.pendingSteamUpdaterRestoration?.updater === updater)
        XCTAssertNil(refresh.pendingSteamUpdaterRestoration?.task)
        XCTAssertNil(controller.workspaceManager.entry(for: updater.token))

        await withCheckedContinuation { continuation in
            controller.serviceLifecycleManager.stopRestoringWindows(forQuit: true) {
                continuation.resume()
            }
        }
        XCTAssertEqual(application.unhideRequests, application.refusedUnhides + 1)
        XCTAssertEqual(application.isHidden, false)
        XCTAssertNil(refresh.pendingSteamUpdaterRestoration)
    }

    func testRetirementPreservesAPreexistingManualHide() throws {
        let fixture = try restorationFixture()
        let application = fixture.application
        let refresh = fixture.controller.layoutRefreshController
        application.isHidden = true

        XCTAssertNil(refresh.retireSteamUpdaterWindow())
        XCTAssertEqual(application.unhideRequests, 0)
        XCTAssertEqual(application.isHidden, true)
        XCTAssertNil(refresh.pendingSteamUpdaterRestoration)
    }

    func testRefusedHideDoesNotTakeOwnershipOfALaterManualHide() async throws {
        let fixture = try restorationFixture()
        let (updater, application) = (fixture.updater, fixture.application)
        application.refusesHide = true
        application.onHideRequest = { $0.confirm(hidden: true) }
        await updater.setWorkspaceVisible(false)?.value
        XCTAssertTrue(application.isHidden)

        await updater.setWorkspaceVisible(true)?.value
        XCTAssertTrue(application.isHidden)
        XCTAssertEqual(application.unhideRequests, 0)
    }

    func testExpiredHideDoesNotTakeOwnershipOfALateConfirmation() async throws {
        let fixture = try restorationFixture()
        let (updater, application) = (fixture.updater, fixture.application)
        application.defersHide = true
        let scheduled = expectation(description: "hide confirmation deadline scheduled")
        application.onExpiryScheduled = { scheduled.fulfill() }
        let hide = try XCTUnwrap(updater.setWorkspaceVisible(false))
        await fulfillment(of: [scheduled], timeout: failureBound)
        XCTAssertFalse(application.isHidden)

        try application.expire()
        application.confirm(hidden: true)
        await hide.value

        await updater.setWorkspaceVisible(true)?.value
        XCTAssertTrue(application.isHidden)
        XCTAssertEqual(application.unhideRequests, 0)
    }

    func testRetirementDiscardsAHideThatHasNotStarted() async throws {
        let fixture = try restorationFixture()
        let refresh = fixture.controller.layoutRefreshController
        let hide = fixture.updater.setWorkspaceVisible(false)

        XCTAssertNil(refresh.retireSteamUpdaterWindow())
        await hide?.value
        XCTAssertEqual(fixture.application.isHidden, false)
        XCTAssertEqual(fixture.application.unhideRequests, 0)
        XCTAssertNil(refresh.pendingSteamUpdaterRestoration)
    }

    func testRetirementRestoresAHideConfirmedAfterTheStopStarts() async throws {
        let fixture = try restorationFixture()
        let application = fixture.application
        application.defersHide = true
        let requested = expectation(description: "native hide requested")
        application.onHideRequest = { _ in requested.fulfill() }
        let hide = try XCTUnwrap(fixture.updater.setWorkspaceVisible(false))
        await fulfillment(of: [requested], timeout: failureBound)
        XCTAssertFalse(application.isHidden)
        XCTAssertNotNil(application.visibilityChanged)

        let stopped = expectation(description: "stop completed")
        fixture.controller.serviceLifecycleManager.stopRestoringWindows(forQuit: true) { stopped.fulfill() }
        application.confirm(hidden: true)
        await hide.value
        await fulfillment(of: [stopped], timeout: failureBound)

        XCTAssertFalse(application.isHidden)
        XCTAssertEqual(application.unhideRequests, 1)
        XCTAssertNil(application.visibilityChanged)
        XCTAssertNil(fixture.controller.layoutRefreshController.pendingSteamUpdaterRestoration)
    }

    private struct RestorationFixture {
        let controller: WMController
        let updater: SteamUpdaterWindow
        let application: TestApplication
    }

    private func restorationFixture() throws -> RestorationFixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "SteamUpdaterRestore")
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let token = WindowToken(pid: 72_001, windowId: 72_002)
        let frame = CGRect(x: 150, y: 200, width: 400, height: 133)
        XCTAssertTrue(manager.addSteamUpdaterWindow(token, to: workspace, frame: frame))
        let application = TestApplication()
        let updater = application.updater(for: token)
        controller.layoutRefreshController.steamUpdaterWindow = updater
        return RestorationFixture(controller: controller, updater: updater, application: application)
    }

    @MainActor
    private final class TestApplication {
        var isHidden = false
        var isWindowOnScreen = true
        var refusesHide = false
        var defersHide = false
        var refusedUnhides = 0
        var hideRequests = 0
        var unhideRequests = 0
        var onHideRequest: ((TestApplication) -> Void)?
        var onExpiryScheduled: (() -> Void)?
        var visibilityChanged: ((Bool) -> Void)?
        private var now = ContinuousClock.now
        private var expiry: (deadline: ContinuousClock.Instant, action: @MainActor () -> Void)?

        func updater(for token: WindowToken) -> SteamUpdaterWindow {
            SteamUpdaterWindow(
                token: token,
                visibility: .init(
                    isHidden: { self.isHidden },
                    canHide: { self.isWindowOnScreen },
                    setHidden: setHidden,
                    observe: { hidden, changed in
                        self.visibilityChanged = { if $0 == hidden { changed() } }
                        return { self.visibilityChanged = nil }
                    },
                    scheduleExpiry: { deadline, expire in
                        self.expiry = (deadline, expire)
                        self.onExpiryScheduled?()
                        return { self.expiry = nil }
                    },
                    now: { self.now }
                )
            )
        }

        func setHidden(_ hidden: Bool) -> Bool {
            if hidden {
                hideRequests += 1
                onHideRequest?(self)
                if refusesHide { return false }
                if defersHide { return true }
            } else {
                unhideRequests += 1
                if unhideRequests <= refusedUnhides { return false }
            }
            confirm(hidden: hidden)
            return true
        }

        func expire() throws {
            let expiry = try XCTUnwrap(expiry)
            now = expiry.deadline
            expiry.action()
        }

        func confirm(hidden: Bool) {
            isHidden = hidden
            visibilityChanged?(hidden)
        }
    }
}
