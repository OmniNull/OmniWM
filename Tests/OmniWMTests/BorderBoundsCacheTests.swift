// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class BorderBoundsCacheTests: XCTestCase {
    private final class UnshownBorderPanel: BorderLayerPanel {
        override func orderFront(_: Any?) {}

        override func moveInWindowServer(to _: CGRect) -> Bool {
            true
        }

        override func reshapeInWindowServer(to _: CGRect) -> Bool {
            true
        }
    }

    private final class LiveBounds {
        var frames: [Int: CGRect]
        private(set) var reads: [Int] = []

        init(for token: WindowToken, frame: CGRect) {
            frames = [token.windowId: frame]
        }

        func read(_ windowId: Int) -> CGRect? {
            reads.append(windowId)
            return frames[windowId]
        }
    }

    @MainActor
    private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let monitor: Monitor
        let token: WindowToken
        let initialFrame: CGRect
        let liveBounds: LiveBounds

        var reconciler: SurfaceReconciler {
            controller.surfaceReconciler
        }

        var manager: WorkspaceManager {
            controller.workspaceManager
        }

        var changedFrame: CGRect {
            initialFrame.offsetBy(dx: initialFrame.width, dy: initialFrame.height)
        }

        func focus(_ target: WindowToken) {
            _ = manager.setManagedFocus(target, in: workspaceId, onMonitor: monitor.id)
            XCTAssertEqual(manager.borderFocusToken, target)
        }

        func reconcileBorder() {
            reconciler.noteBorderChanged()
            reconciler.reconcileNow()
        }

        func assertBorder(
            _ frame: CGRect,
            for target: WindowToken,
            reads: [WindowToken],
            _ message: String = "",
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            XCTAssertEqual(reconciler.appliedScene.border?.token, target, message, file: file, line: line)
            XCTAssertEqual(reconciler.appliedScene.border?.frame, frame, message, file: file, line: line)
            XCTAssertEqual(liveBounds.reads, reads.map(\.windowId), message, file: file, line: line)
        }
    }

    func testSettledReadReusedAcrossFullAndBorderOnlyReconciles() throws {
        try withWarmFixture { fixture in
            fixture.reconciler.noteWorldChanged()
            fixture.reconciler.reconcileNow()

            fixture.assertBorder(fixture.initialFrame, for: fixture.token, reads: [fixture.token])
        }
    }

    func testRetargetReadsEachNewTargetWithOneRetainedSample() throws {
        try withWarmFixture { fixture in
            let original = fixture.token
            let other = WindowToken(pid: original.pid + 1, windowId: original.windowId + 1)
            _ = WindowAdmissionTestSupport.track(other, in: fixture.workspaceId, controller: fixture.controller)
            fixture.controller.axEventHandler.refreshWindowSubscriptions()
            fixture.liveBounds.frames[other.windowId] = fixture.changedFrame

            fixture.focus(other)
            fixture.reconciler.reconcileNow()
            fixture.assertBorder(fixture.changedFrame, for: other, reads: [original, other])

            fixture.focus(original)
            fixture.reconciler.reconcileNow()
            fixture.assertBorder(fixture.initialFrame, for: original, reads: [original, other, original])
        }
    }

    func testFrameEventEvictsOnlyItsWindowBeforeOwnedWindowEarlyReturn() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let registry = fixture.controller.ownedWindowRegistry
            @MainActor
            func registerOwnedWindow(_ windowId: Int) -> String {
                let surfaceID = "border-bounds-observation-\(windowId)"
                registry.registerWindowNumber(
                    surfaceId: surfaceID,
                    policy: SurfacePolicy(
                        kind: .utility,
                        hitTestPolicy: .frontmostInteractive,
                        capturePolicy: .included,
                        suppressesManagedFocusRecovery: false
                    ),
                    windowNumber: windowId,
                    frameProvider: { fixture.initialFrame },
                    visibilityProvider: { true }
                )
                return surfaceID
            }

            let unrelatedWindowId = token.windowId + 1
            let unrelatedSurface = registerOwnedWindow(unrelatedWindowId)
            defer { registry.unregister(surfaceId: unrelatedSurface) }
            fixture.controller.axEventHandler.handleFrameChanged(windowId: UInt32(unrelatedWindowId))
            fixture.reconcileBorder()
            fixture.assertBorder(fixture.initialFrame, for: token, reads: [token])

            let surfaceID = registerOwnedWindow(token.windowId)
            XCTAssertTrue(fixture.controller.isOwnedWindow(windowNumber: token.windowId))
            fixture.liveBounds.frames[token.windowId] = fixture.changedFrame

            fixture.controller.axEventHandler.handleFrameChanged(windowId: UInt32(token.windowId))
            fixture.controller.axEventHandler.handleFrameChanged(windowId: UInt32(unrelatedWindowId))
            registry.unregister(surfaceId: surfaceID)
            fixture.reconcileBorder()

            fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
        }
    }

    func testUnavailableFrameRegistrationsBypassReuse() throws {
        try withWarmFixture { fixture in
            fixture.reconciler.frameRegistrationsAvailableForTesting = false
            assertLiveReadsWhileObservationUnavailable(fixture)
        }
    }

    func testFailedWindowSubscriptionBypassesReuse() throws {
        try withWarmFixture { fixture in
            let handler = fixture.controller.axEventHandler
            handler.windowSubscriptionProvider = { _ in false }
            handler.noteManagedWindowSubscriptionIdentityChanged()
            XCTAssertEqual(handler.lastWindowSubscriptionFailureRevision, handler.windowSubscriptionIdentityRevision)

            assertLiveReadsWhileObservationUnavailable(fixture)
        }
    }

    func testFailedRescanSubscriptionInvalidatesPriorSuccess() throws {
        try withWarmFixture { fixture in
            let handler = fixture.controller.axEventHandler
            let previousRevision = handler.windowSubscriptionIdentityRevision
            let token = fixture.token
            let discovered = WindowToken(pid: token.pid + 1, windowId: token.windowId + 1)
            _ = WindowAdmissionTestSupport.track(discovered, in: fixture.workspaceId, controller: fixture.controller)
            XCTAssertEqual(handler.windowSubscriptionIdentityRevision, previousRevision)
            handler.windowSubscriptionProvider = { _ in false }

            handler.subscribeToManagedWindows()

            XCTAssertEqual(handler.lastSuccessfulWindowSubscriptionRevision, previousRevision)
            XCTAssertNotEqual(handler.lastWindowSubscriptionFailureRevision, previousRevision)
            XCTAssertEqual(handler.lastWindowSubscriptionFailureRevision, handler.windowSubscriptionIdentityRevision)
            assertLiveReadsWhileObservationUnavailable(fixture)
        }
    }

    func testPendingWriteReadsPresentedBoundsUntilSettlement() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let axManager = fixture.controller.axManager
            let presentedWhilePending = fixture.initialFrame.union(fixture.changedFrame)
            let request = try stageWrite(in: fixture)
            fixture.liveBounds.frames[token.windowId] = presentedWhilePending

            fixture.reconcileBorder()
            fixture.reconcileBorder()
            fixture.assertBorder(presentedWhilePending, for: token, reads: [token, token, token])

            fixture.liveBounds.frames[token.windowId] = request.frame
            axManager.handleFrameApplyResults([WindowAdmissionTestSupport.successfulFrameResult(request: request)])
            fixture.reconcileBorder()
            fixture.assertBorder(request.frame, for: token, reads: [token, token, token, token])
        }
    }

    func testWriteCompletedBetweenPassesEvictsSample() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let request = try stageWrite(in: fixture)
            fixture.liveBounds.frames[token.windowId] = request.frame
            fixture.controller.axManager.handleFrameApplyResults([
                WindowAdmissionTestSupport.successfulFrameResult(request: request)
            ])
            XCTAssertFalse(fixture.controller.axManager.hasPendingFrameWrite(for: token.windowId))

            fixture.reconcileBorder()
            fixture.assertBorder(request.frame, for: token, reads: [token, token])
        }
    }

    func testMovingBorderWithoutPlannedGeometryReadsLiveBounds() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let driver = fixture.manager.animationDriver
            XCTAssertNotNil(driver.beginGesture(in: fixture.workspaceId, isTrackpad: true))
            defer { driver.removeMotions(for: [fixture.workspaceId]) }
            fixture.liveBounds.frames[token.windowId] = fixture.changedFrame

            fixture.reconcileBorder()

            XCTAssertTrue(fixture.reconciler.appliedScene.border?.isMoving == true)
            fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
        }
    }

    func testOpenSkyLightTransactionDoesNotSeedSettledBounds() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            SkyLight.shared.withTransactionScope {
                fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
                fixture.reconcileBorder()
                fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
            }
            fixture.liveBounds.frames[token.windowId] = fixture.initialFrame
            fixture.reconcileBorder()
            fixture.reconcileBorder()
            fixture.assertBorder(fixture.initialFrame, for: token, reads: [token, token, token])
        }
    }

    func testCoalescedVisibilityChangesEvictSample() throws {
        for transition in VisibilityChange.allCases {
            try withWarmFixture { fixture in
                let token = fixture.token
                fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
                applyVisibilityRoundTrip(transition, to: fixture)
                fixture.focus(token)
                fixture.reconciler.reconcileNow()

                fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token], "\(transition)")
            }
        }
    }

    func testRekeyRoundTripEvictsSampleForSameLifetime() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let temporary = WindowToken(pid: token.pid, windowId: token.windowId + 1)
            let admission = try XCTUnwrap(fixture.manager.entry(for: token)).admission
            _ = try XCTUnwrap(fixture.manager.rekeyWindow(
                from: token, to: temporary, newAXRef: WindowAdmissionTestSupport.axRef(for: temporary)
            ))
            let restored = try XCTUnwrap(fixture.manager.rekeyWindow(
                from: temporary, to: token, newAXRef: WindowAdmissionTestSupport.axRef(for: token)
            ))
            XCTAssertEqual(restored.admission, admission)
            fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
            fixture.focus(token)
            fixture.reconciler.reconcileNow()

            fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
        }
    }

    func testSameIDReadmissionReadsNewWindow() throws {
        try withWarmFixture { fixture in
            let token = fixture.token
            let removed = try XCTUnwrap(fixture.manager.removeWindow(pid: token.pid, windowId: token.windowId))
            _ = WindowAdmissionTestSupport.track(token, in: fixture.workspaceId, controller: fixture.controller)
            let readmitted = try XCTUnwrap(fixture.manager.entry(for: token))
            XCTAssertNotEqual(readmitted.admission, removed.admission)
            fixture.controller.axEventHandler.refreshWindowSubscriptions()
            fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
            fixture.focus(token)
            fixture.reconciler.reconcileNow()

            fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
        }
    }

    func testDisplayCoordinateChangeClearsSample() throws {
        try withWarmFixture { fixture in
            fixture.liveBounds.frames[fixture.token.windowId] = fixture.changedFrame

            NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
            fixture.reconciler.reconcileNow()

            fixture.assertBorder(fixture.changedFrame, for: fixture.token, reads: [fixture.token, fixture.token])
        }
    }

    func testNativeSpaceIntakeClearsSampleBeforeInventory() throws {
        try withWarmFixture { fixture in
            let lifecycle = fixture.controller.serviceLifecycleManager
            defer { lifecycle.topologyInventory.cancel() }
            fixture.liveBounds.frames[fixture.token.windowId] = fixture.changedFrame

            lifecycle.handleActiveSpaceDidChange()
            fixture.reconcileBorder()

            fixture.assertBorder(fixture.changedFrame, for: fixture.token, reads: [fixture.token, fixture.token])
        }
    }

    func testObservationStopRequiresFreshReadAfterResume() throws {
        try withWarmFixture { fixture in
            let handler = fixture.controller.axEventHandler
            let token = fixture.token
            let admission = try XCTUnwrap(fixture.manager.entry(for: token)).admission
            fixture.reconciler.frameRegistrationsAvailableForTesting = false
            handler.cleanup()
            fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
            fixture.reconciler.frameRegistrationsAvailableForTesting = true
            handler.refreshWindowSubscriptions()
            XCTAssertEqual(fixture.manager.entry(for: token)?.admission, admission)

            fixture.reconcileBorder()
            fixture.reconcileBorder()

            fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])
        }
    }

    func testReconcilerCleanupDiscardsSample() throws {
        try withWarmFixture { fixture in
            fixture.reconciler.cleanup()
            fixture.liveBounds.frames[fixture.token.windowId] = fixture.changedFrame
            fixture.reconcileBorder()

            fixture.assertBorder(fixture.changedFrame, for: fixture.token, reads: [fixture.token, fixture.token])
        }
    }

    private enum VisibilityChange: CaseIterable {
        case parking, appHide, minimize, withdrawal, fullscreen
    }

    private func applyVisibilityRoundTrip(_ change: VisibilityChange, to fixture: Fixture) {
        let token = fixture.token
        let manager = fixture.manager
        switch change {
        case .parking:
            manager.setHiddenState(HiddenState(
                proportionalPosition: HiddenState.proportionalPosition(
                    topLeft: CGPoint(x: fixture.initialFrame.minX, y: fixture.initialFrame.maxY),
                    in: fixture.monitor.frame
                ),
                referenceMonitorId: fixture.monitor.id,
                reason: .layoutTransient(.left)
            ), for: token)
            XCTAssertNotNil(manager.hiddenState(for: token))
            manager.setHiddenState(nil, for: token)
            XCTAssertNil(manager.hiddenState(for: token))
        case .appHide:
            manager.setAppHidden(true, pid: token.pid, source: .workspaceManager)
            XCTAssertTrue(manager.isAppHidden(token))
            manager.setAppHidden(false, pid: token.pid, source: .workspaceManager)
            XCTAssertFalse(manager.isAppHidden(token))
        case .minimize:
            XCTAssertTrue(manager.setWindowMinimized(true, token: token))
            XCTAssertTrue(manager.setWindowMinimized(false, token: token))
        case .withdrawal:
            XCTAssertTrue(manager.setWindowNativeWithdrawn(true, token: token))
            XCTAssertTrue(manager.setWindowNativeWithdrawn(false, token: token))
        case .fullscreen:
            manager.setLayoutReason(.nativeFullscreen, for: token)
            XCTAssertEqual(manager.layoutReason(for: token), .nativeFullscreen)
            XCTAssertTrue(manager.restoreFromNativeState(for: token))
        }
    }

    private func assertLiveReadsWhileObservationUnavailable(_ fixture: Fixture) {
        let token = fixture.token
        fixture.liveBounds.frames[token.windowId] = fixture.changedFrame
        fixture.reconcileBorder()
        fixture.assertBorder(fixture.changedFrame, for: token, reads: [token, token])

        fixture.liveBounds.frames[token.windowId] = fixture.initialFrame
        fixture.reconcileBorder()
        fixture.assertBorder(fixture.initialFrame, for: token, reads: [token, token, token])
    }

    private func stageWrite(in fixture: Fixture) throws -> AXFrameApplicationRequest {
        let reference = try XCTUnwrap(fixture.manager.entry(for: fixture.token)?.axRef)
        return try XCTUnwrap(fixture.controller.axManager.stageFrameWrite(for: AXFrameApplicationTarget(
            pid: fixture.token.pid, window: reference, frame: fixture.changedFrame
        )))
    }

    private func withWarmFixture(_ run: (Fixture) throws -> Void) throws {
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "BorderBoundsCacheTests",
            ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        )
        controller.settings.workspaceBar.enabled = false
        controller.settings.borders.enabled = true
        let monitor = Monitor(
            id: .init(displayId: 815_101), displayId: 815_101,
            frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visibleFrame: .zero,
            hasNotch: false, name: "Border Bounds Cache"
        )
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        manager.assignWorkspaceToMonitor(workspaceId, monitorId: monitor.id)
        _ = manager.setActiveWorkspace(workspaceId, on: monitor.id)
        _ = manager.focusWorkspace(id: workspaceId)
        let activeSpaceID: UInt64 = 1
        manager.commitSpaceTopology(SpaceTopology(
            displays: [
                .init(
                    displayIdentifier: String(monitor.displayId),
                    spaceIds: [activeSpaceID],
                    currentSpaceId: activeSpaceID
                )
            ],
            activeSpaceId: activeSpaceID, fullscreenSpaceIds: [], windowSpace: [:]
        ))
        let token = WindowToken(pid: 815_102, windowId: 815_103)
        let handler = controller.axEventHandler
        handler.windowSubscriptionProvider = { _ in true }
        _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        handler.refreshWindowSubscriptions()
        let initialFrame = CGRect(x: 80, y: 80, width: 480, height: 320)
        let liveBounds = LiveBounds(for: token, frame: initialFrame)
        let applier = BorderSurfaceApplier(
            borderWindowOperations: BorderWindow.Operations(
                createLayerPanel: { frame in
                    _ = NSApplication.shared
                    return UnshownBorderPanel(frame: frame, prefersNativeRim: false)
                },
                excludeFromScreencaptureSelection: { _ in },
                queryWindowInfoDeferred: { _ in nil },
                backingScaleForFrame: { _ in BorderWindow.Display(scale: 1, screenFrame: monitor.frame) },
                orderWindow: { _, _, _ in },
                orderPanel: { _, _, _ in }
            ),
            cornerSampleProvider: { _ in nil }
        )
        let reconciler = SurfaceReconciler(controller: controller, borderApplier: applier)
        controller.surfaceReconciler.cleanup()
        controller.setSurfaceReconcilerForTesting(reconciler)
        controller.borderLiveBoundsProviderForTesting = liveBounds.read
        reconciler.frameRegistrationsAvailableForTesting = true
        controller.hasStartedServices = true
        defer {
            controller.hasStartedServices = false
            reconciler.cleanup()
        }
        let fixture = Fixture(
            controller: controller, workspaceId: workspaceId,
            monitor: monitor, token: token, initialFrame: initialFrame, liveBounds: liveBounds
        )
        fixture.focus(token)
        reconciler.reconcileNow()
        fixture.reconcileBorder()
        fixture.assertBorder(initialFrame, for: token, reads: [token])
        try run(fixture)
    }
}
