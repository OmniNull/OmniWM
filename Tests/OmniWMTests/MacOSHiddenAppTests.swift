// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import OmniWMIPC
import XCTest

@MainActor
final class MacOSHiddenAppTests: XCTestCase {
    func testOnlyHideVisibilityRefreshRecoversFocus() {
        XCTAssertTrue(RefreshReason.appHidden.recoversFocusAfterVisibilityChange)
        XCTAssertFalse(RefreshReason.appUnhidden.recoversFocusAfterVisibilityChange)
    }

    func testIPCWindowVisibilityExposesOrthogonalAppHiddenState() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let hiddenToken = addWindow(
            pid: 880_031,
            windowId: 880_131,
            to: workspaceId,
            controller: controller
        )
        let visibleToken = addWindow(
            pid: 880_032,
            windowId: 880_132,
            to: workspaceId,
            controller: controller
        )
        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "hidden-app-tests")
        var checkedWindows: [UInt32] = []
        router.windowOrderedInProvider = { windowId in
            checkedWindows.append(windowId)
            return true
        }

        let windows = router.windowsResult(IPCQueryRequest(name: .windows)).windows
        XCTAssertEqual(checkedWindows, [UInt32(visibleToken.windowId)])
        let hiddenWindow = try XCTUnwrap(windows.first { $0.pid == hiddenToken.pid })
        let visibleWindow = try XCTUnwrap(windows.first { $0.pid == visibleToken.pid })

        XCTAssertEqual(hiddenWindow.layoutReason, .standard)
        XCTAssertEqual(hiddenWindow.isVisible, false)
        XCTAssertEqual(hiddenWindow.isAppHidden, true)
        XCTAssertNil(hiddenWindow.hiddenReason)
        XCTAssertEqual(visibleWindow.isVisible, true)
        XCTAssertEqual(visibleWindow.isAppHidden, false)
        let hiddenWindowJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(hiddenWindow)) as? [String: Any]
        )
        XCTAssertEqual(hiddenWindowJSON["isAppHidden"] as? Bool, true)

        checkedWindows.removeAll()
        let visibleWindows = router.windowsResult(
            IPCQueryRequest(
                name: .windows,
                selectors: IPCQuerySelectors(visible: true),
                fields: ["pid", "is-visible", "is-app-hidden"]
            )
        ).windows
        XCTAssertEqual(checkedWindows, [UInt32(visibleToken.windowId)])
        XCTAssertEqual(visibleWindows.compactMap(\.pid), [visibleToken.pid])
        XCTAssertEqual(visibleWindows.first?.isVisible, true)
        XCTAssertEqual(visibleWindows.first?.isAppHidden, false)
        XCTAssertTrue(IPCAutomationManifest.windowFieldCatalog.contains("is-app-hidden"))
    }

    func testLayoutRefreshInputRetainsAndMarksMacOSHiddenAppWindows() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let hiddenByPIDToken = addWindow(pid: 880_001, windowId: 880_101, to: workspaceId, controller: controller)
        let secondHiddenToken = addWindow(pid: 880_002, windowId: 880_102, to: workspaceId, controller: controller)
        let visibleToken = addWindow(pid: 880_003, windowId: 880_103, to: workspaceId, controller: controller)
        controller.workspaceManager.setAppHidden(true, pid: hiddenByPIDToken.pid, source: .ax)
        controller.workspaceManager.setAppHidden(true, pid: secondHiddenToken.pid, source: .ax)

        let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: workspaceId))
        let input = try XCTUnwrap(
            controller.layoutRefreshController.buildRefreshInput(
                workspaceId: workspaceId,
                monitor: monitor,
                resolveConstraints: false,
                isActiveWorkspace: true
            )
        )

        XCTAssertEqual(
            Set(input.windows.map(\.token)),
            [hiddenByPIDToken, secondHiddenToken, visibleToken]
        )
        XCTAssertEqual(input.excludedTokens, [hiddenByPIDToken, secondHiddenToken])
    }

    func testFocusResolutionSkipsPIDHiddenWindowsEvenBeforeLayoutReasonUpdates() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")

        let hiddenToken = addWindow(pid: 880_006, windowId: 880_106, to: workspaceId, controller: controller)
        let visibleToken = addWindow(pid: 880_007, windowId: 880_107, to: workspaceId, controller: controller)
        _ = controller.workspaceManager.rememberFocus(hiddenToken, in: workspaceId)
        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        let resolvedToken = controller.resolveAndSetWorkspaceFocusToken(for: workspaceId)

        XCTAssertEqual(resolvedToken, visibleToken)
        XCTAssertEqual(controller.workspaceManager.lastFocusedToken(in: workspaceId), visibleToken)
    }

    func testFocusWindowDoesNotActivateMacOSHiddenAppWindows() throws {
        var activatedPIDs: [pid_t] = []
        var focusedTokens: [WindowToken] = []
        let controller = makeController(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { activatedPIDs.append($0) },
                focusSpecificWindow: { pid, windowId, _ in
                    focusedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
                },
                raiseWindow: { _ in }
            )
        )
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let hiddenToken = addWindow(pid: 880_011, windowId: 880_111, to: workspaceId, controller: controller)
        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        controller.focusWindow(hiddenToken)

        XCTAssertTrue(activatedPIDs.isEmpty)
        XCTAssertTrue(focusedTokens.isEmpty)
    }

    func testNewAdmissionInheritsHiddenApplicationState() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let pid: pid_t = 880_012
        controller.workspaceManager.setAppHidden(true, pid: pid, source: .ax)

        let token = addWindow(pid: pid, windowId: 880_112, to: workspaceId, controller: controller)

        XCTAssertTrue(controller.workspaceManager.isAppHidden(token))
        XCTAssertNil(controller.workspaceManager.resolveWorkspaceFocusToken(in: workspaceId))
    }

    func testHiddenFloatingWindowKeepsWorkspaceInactiveRestoreState() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_014, windowId: 880_114, to: workspaceId, controller: controller)
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: token))
        let hiddenState = HiddenState(
            proportionalPosition: CGPoint(x: 0.5, y: 0.5),
            referenceMonitorId: nil,
            reason: .workspaceInactive
        )
        controller.workspaceManager.setHiddenState(hiddenState, for: token)
        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)

        XCTAssertEqual(
            controller.layoutRefreshController.restoreWorkspaceInactiveFloatingWindows(
                activeWorkspaceIds: [workspaceId]
            ),
            0
        )
        XCTAssertEqual(controller.workspaceManager.hiddenState(for: token), hiddenState)
    }

    func testUnhideReparksWindowThatBelongsToInactiveWorkspace() async throws {
        let controller = makeController()
        let sourceWorkspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_015, windowId: 880_115, to: sourceWorkspaceId, controller: controller)
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: token))
        var frameReadCount = 0
        controller.layoutRefreshController.fastFrameProvider = { _, _ in
            frameReadCount += 1
            return CGRect(x: 100, y: 100, width: 500, height: 350)
        }
        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .service)
        controller.axManager.setMacOSAppHidden(
            true,
            pid: token.pid,
            entries: [(pid: token.pid, windowId: token.windowId)]
        )
        _ = controller.workspaceManager.focusWorkspace(named: "2")
        controller.layoutRefreshController.hideInactiveWorkspacesSync()

        XCTAssertTrue(controller.workspaceManager.hiddenState(for: token)?.workspaceInactive == true)
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: token.windowId))
        let frameReadsBeforeUnhide = frameReadCount

        controller.axEventHandler.handleAppUnhidden(pid: token.pid, source: .service)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        XCTAssertTrue(controller.workspaceManager.hiddenState(for: token)?.workspaceInactive == true)
        XCTAssertGreaterThan(frameReadCount, frameReadsBeforeUnhide)
    }

    func testUnhidingAnAppWithAFloatingWindowRescansItSoItsKindIsReadAgain() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let floating = addWindow(pid: 880_021, windowId: 880_121, to: workspaceId, controller: controller)
        let tiled = addWindow(pid: 880_022, windowId: 880_122, to: workspaceId, controller: controller)
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: floating))
        func rescans() -> [RescanScope] {
            let layoutState = controller.layoutRefreshController.layoutState
            return [layoutState.activeRefresh, layoutState.pendingRefresh].compactMap { refresh in
                refresh.flatMap { $0.kind == .fullRescan ? $0.rescanScope : nil }
            }
        }
        func hideAndUnhide(_ token: WindowToken) {
            controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .service)
            controller.axEventHandler.handleAppUnhidden(pid: token.pid, source: .service)
        }

        hideAndUnhide(tiled)
        XCTAssertEqual(rescans(), [])

        hideAndUnhide(floating)
        XCTAssertEqual(rescans(), [.targeted(appPIDs: [floating.pid], nativeSpaceIds: [])])
    }

    func testNativeFullscreenReasonSurvivesAppHideAndUnhide() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_013, windowId: 880_113, to: workspaceId, controller: controller)
        controller.workspaceManager.setLayoutReason(.nativeFullscreen, for: token)

        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)
        controller.workspaceManager.setAppHidden(false, pid: token.pid, source: .ax)

        XCTAssertEqual(controller.workspaceManager.layoutReason(for: token), .nativeFullscreen)
    }

    func testHiddenWorldTransitionAtomicallySuppressesManagedFocus() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_016, windowId: 880_116, to: workspaceId, controller: controller)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        _ = controller.workspaceManager.beginManagedFocusRequest(token, in: workspaceId, requestId: 9)

        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)

        XCTAssertEqual(controller.workspaceManager.selectedManagedToken, token)
        XCTAssertNil(controller.workspaceManager.pendingFocusedToken)
        XCTAssertTrue(controller.workspaceManager.nativeFocusOwner.isExternal)
        XCTAssertNil(controller.workspaceManager.renderableFocusToken)
    }

    func testHiddenWorldTransitionPreservesUnrelatedExternalFocusOwner() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let hiddenToken = addWindow(pid: 880_033, windowId: 880_133, to: workspaceId, controller: controller)
        let externalToken = WindowToken(pid: 880_034, windowId: 880_134)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                hiddenToken,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        XCTAssertTrue(
            controller.workspaceManager.recordExternalFocus(
                pid: externalToken.pid,
                windowId: externalToken.windowId
            )
        )

        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        XCTAssertEqual(controller.workspaceManager.selectedManagedToken, hiddenToken)
        XCTAssertEqual(
            controller.workspaceManager.nativeFocusOwner,
            .external(pid: externalToken.pid, windowId: externalToken.windowId)
        )
    }

    func testHiddenWorldTransitionPreservesOwnedSurfaceFocusOwner() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let hiddenToken = addWindow(pid: 880_035, windowId: 880_135, to: workspaceId, controller: controller)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                hiddenToken,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        XCTAssertTrue(controller.workspaceManager.recordOwnedSurfaceFocus())

        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        XCTAssertEqual(controller.workspaceManager.selectedManagedToken, hiddenToken)
        XCTAssertEqual(controller.workspaceManager.nativeFocusOwner, .ownedSurface)
    }

    func testHiddenWorldTransitionStripsExactWindowFromHiddenExternalOwner() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let hiddenToken = addWindow(pid: 880_036, windowId: 880_136, to: workspaceId, controller: controller)
        XCTAssertTrue(
            controller.workspaceManager.recordExternalFocus(
                pid: hiddenToken.pid,
                windowId: hiddenToken.windowId
            )
        )

        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        XCTAssertEqual(
            controller.workspaceManager.nativeFocusOwner,
            .external(pid: hiddenToken.pid, windowId: nil)
        )
    }

    func testHiddenFocusTransitionPublishesOneSessionChange() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_020, windowId: 880_120, to: workspaceId, controller: controller)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        var changes = 0
        controller.workspaceManager.onSessionStateChanged = { _ in changes += 1 }

        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)

        XCTAssertEqual(changes, 1)
    }

    func testLateActivationFactsCannotRefocusHiddenApplication() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_014, windowId: 880_114, to: workspaceId, controller: controller)
        let axRef = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.axRef)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        controller.hasStartedServices = true

        controller.axEventHandler.handleAppHidden(pid: token.pid)
        controller.axEventHandler.handleActivationFactsResolved(
            ActivationFacts(
                pid: token.pid,
                source: .workspaceDidActivateApplication,
                origin: .external,
                observationGeneration: 0,
                requestedAtSeq: 0,
                focusedWindow: FocusedWindowFact(
                    axRef: axRef,
                    isFullscreen: false,
                    isSystemModalSurface: false
                ),
                appVisibilityGeneration: 0
            )
        )

        XCTAssertEqual(controller.workspaceManager.nativeFocusOwner, .none)
        XCTAssertNil(controller.workspaceManager.renderableFocusToken)
    }

    func testFactsCapturedWhileHiddenCannotRefocusAfterUnhide() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_017, windowId: 880_117, to: workspaceId, controller: controller)
        let axRef = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.axRef)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        controller.hasStartedServices = true
        controller.axEventHandler.handleAppHidden(pid: token.pid)
        let hiddenGeneration = controller.workspaceManager.appVisibilityGeneration(for: token.pid)
        controller.axEventHandler.handleAppUnhidden(pid: token.pid)

        controller.axEventHandler.handleActivationFactsResolved(
            ActivationFacts(
                pid: token.pid,
                source: .workspaceDidActivateApplication,
                origin: .external,
                observationGeneration: 0,
                requestedAtSeq: 0,
                focusedWindow: FocusedWindowFact(
                    axRef: axRef,
                    isFullscreen: false,
                    isSystemModalSurface: false
                ),
                appVisibilityGeneration: hiddenGeneration
            )
        )

        XCTAssertEqual(controller.workspaceManager.nativeFocusOwner, .none)
        XCTAssertNil(controller.workspaceManager.renderableFocusToken)
    }

    func testPIDLifecycleInvalidationRejectsFactsFromPreviousIncarnation() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_018, windowId: 880_118, to: workspaceId, controller: controller)
        let axRef = try XCTUnwrap(controller.workspaceManager.entry(for: token)?.axRef)
        XCTAssertTrue(
            controller.workspaceManager.confirmManagedFocus(
                token,
                in: workspaceId,
                activateWorkspaceOnMonitor: false
            )
        )
        XCTAssertTrue(controller.workspaceManager.recordExternalFocus())
        controller.hasStartedServices = true
        let previousIncarnationGeneration = controller.workspaceManager.appVisibilityGeneration(for: token.pid)
        controller.workspaceManager.invalidateAppVisibility(for: token.pid, source: .service)

        controller.axEventHandler.handleActivationFactsResolved(
            ActivationFacts(
                pid: token.pid,
                source: .workspaceDidActivateApplication,
                origin: .external,
                observationGeneration: 0,
                requestedAtSeq: 0,
                focusedWindow: FocusedWindowFact(
                    axRef: axRef,
                    isFullscreen: false,
                    isSystemModalSurface: false
                ),
                appVisibilityGeneration: previousIncarnationGeneration
            )
        )

        XCTAssertTrue(controller.workspaceManager.nativeFocusOwner.isExternal)
        XCTAssertNil(controller.workspaceManager.renderableFocusToken)
    }

    func testWorkspaceUnsuppressionCannotClearMacOSAppHideFence() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_015, windowId: 880_115, to: workspaceId, controller: controller)
        let entries = [(pid: token.pid, windowId: token.windowId)]

        controller.axManager.setMacOSAppHidden(true, pid: token.pid, entries: entries)
        controller.axManager.unsuppressFrameWrites(entries)

        XCTAssertTrue(controller.axManager.macOSHiddenAppPIDs.contains(token.pid))
        XCTAssertTrue(AppAXContextRegistry.isMacOSAppHidden(pid: token.pid))
        controller.axManager.setMacOSAppHidden(false, pid: token.pid, entries: entries)
        XCTAssertFalse(controller.axManager.macOSHiddenAppPIDs.contains(token.pid))
        XCTAssertFalse(AppAXContextRegistry.isMacOSAppHidden(pid: token.pid))
    }

    func testHiddenParkPlanDoesNotPublishFalseSkyLightPosition() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_019, windowId: 880_119, to: workspaceId, controller: controller)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let plan = LayoutRefreshController.WindowPositionPlan(
            entry: entry,
            frame: CGRect(x: -800, y: 40, width: 400, height: 300)
        )
        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)

        controller.layoutRefreshController.applyParkPositionPlans(
            [plan],
            movablePlans: [plan],
            animationTick: true
        )

        XCTAssertNil(controller.axManager.skyLightLivePosition(for: token.windowId))
        XCTAssertNil(controller.axManager.pendingParkFrameRequest(for: token.windowId))
    }

    func testHideCancelsClosingAnimationAfterWindowLeavesWorld() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = addWindow(pid: 880_023, windowId: 880_123, to: workspaceId, controller: controller)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let monitor = try XCTUnwrap(controller.workspaceManager.monitor(for: workspaceId))
        let reference = try XCTUnwrap(entry.axRef)
        controller.layoutRefreshController.layoutState.closingAnimationsByDisplay[monitor.displayId] = [
            token.windowId: LayoutRefreshState.ClosingAnimation(
                pid: token.pid,
                windowId: token.windowId,
                axRef: reference,
                fromFrame: CGRect(x: 0, y: 0, width: 400, height: 300),
                displacement: CGPoint(x: 0, y: -12),
                animation: SpringAnimation(
                    from: 0,
                    to: 1,
                    startTime: 0,
                    config: .balanced,
                    displayRefreshRate: 60
                )
            )
        ]
        _ = controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)

        controller.axEventHandler.handleAppHidden(pid: token.pid)

        XCTAssertNil(controller.layoutRefreshController.layoutState.closingAnimationsByDisplay[monitor.displayId])
    }

    func testHideCancelsDelayedScratchpadRevealWithoutClearingHiddenState() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        let token = addWindow(pid: 880_025, windowId: 880_125, to: workspaceId, controller: controller)
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: token))
        let hiddenState = HiddenState(
            proportionalPosition: .zero,
            referenceMonitorId: nil,
            reason: .scratchpad
        )
        controller.workspaceManager.setScratchpadMembership(token, to: 1)
        controller.workspaceManager.setHiddenState(hiddenState, for: token)
        let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
        let targetFrame = CGRect(x: 40, y: 40, width: 400, height: 300)
        let transactionId = try XCTUnwrap(
            controller.layoutRefreshController.beginPendingRevealTransaction(
                for: entry,
                hiddenState: hiddenState,
                targetFrame: targetFrame,
                monitor: controller.workspaceManager.monitor(for: workspaceId) ?? Monitor.fallback()
            )
        )
        let reference = try XCTUnwrap(entry.axRef)
        controller.layoutRefreshController.completePendingRevealTransaction(
            with: AXFrameApplyResult(
                requestId: 1,
                pid: token.pid,
                windowId: token.windowId,
                expectedWindow: reference,
                targetFrame: targetFrame,
                currentFrameHint: nil,
                writeResult: AXFrameWriteResult(
                    observedFrame: nil,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: .verificationMismatch
                )
            ),
            transactionId: transactionId
        )
        XCTAssertTrue(controller.layoutRefreshController.hasPendingRevealTransaction(for: token.windowId))

        controller.axEventHandler.handleAppHidden(pid: token.pid)

        XCTAssertFalse(controller.layoutRefreshController.hasPendingRevealTransaction(for: token.windowId))
        XCTAssertEqual(controller.workspaceManager.hiddenState(for: token), hiddenState)
    }

    func testRealLayoutPlanIsRejectedAfterVisibilityTransition() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()
        let token = addWindow(pid: 880_024, windowId: 880_124, to: workspaceId, controller: controller)
        let plan = try XCTUnwrap(controller.workspaceManager.withEngineMutationScope {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspaceId]).first
        })
        XCTAssertNotEqual(plan.sessionPatch.plannedSeq, 0)
        controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .ax)

        XCTAssertFalse(controller.layoutRefreshController.executeLayoutPlan(plan))
    }

    func testNiriDirectionalFocusDoesNotSelectOrFocusMacOSHiddenTargetBeforeRelayout() throws {
        var focusedTokens: [WindowToken] = []
        let controller = makeController(
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { pid, windowId, _ in
                    focusedTokens.append(WindowToken(pid: pid, windowId: Int(windowId)))
                },
                raiseWindow: { _ in }
            )
        )
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let hiddenToken = addWindow(pid: 880_021, windowId: 880_121, to: workspaceId, controller: controller)
        let visibleToken = addWindow(pid: 880_022, windowId: 880_122, to: workspaceId, controller: controller)
        let engine = try XCTUnwrap(controller.niriEngine)
        let hiddenNode = engine.addWindow(token: hiddenToken, to: workspaceId, afterSelection: nil)
        let visibleNode = engine.addWindow(
            token: visibleToken,
            to: workspaceId,
            afterSelection: hiddenNode.id,
            focusedToken: hiddenToken
        )
        _ = controller.workspaceManager.commitWorkspaceSelection(
            nodeId: visibleNode.id,
            focusedToken: visibleToken,
            in: workspaceId,
            onMonitor: controller.workspaceManager.monitorId(for: workspaceId)
        )
        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)

        let didMove = controller.niriLayoutHandler.focusNeighbor(direction: .left)

        XCTAssertFalse(didMove)
        XCTAssertTrue(focusedTokens.isEmpty)
        XCTAssertEqual(controller.workspaceManager.niriViewportState(for: workspaceId).selectedNodeId, visibleNode.id)
    }

    func testNiriMacOSHiddenAppProjectionAndUnhidePreservesPlacement() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.niriLayoutHandler.enableNiriLayout()

        let firstToken = addWindow(pid: 880_031, windowId: 880_131, to: workspaceId, controller: controller)
        let hiddenToken = addWindow(pid: 880_032, windowId: 880_132, to: workspaceId, controller: controller)
        let thirdToken = addWindow(pid: 880_033, windowId: 880_133, to: workspaceId, controller: controller)
        let engine = try XCTUnwrap(controller.niriEngine)
        let firstNode = engine.addWindow(token: firstToken, to: workspaceId, afterSelection: nil)
        let hiddenNode = engine.addWindow(
            token: hiddenToken,
            to: workspaceId,
            afterSelection: firstNode.id,
            focusedToken: firstToken
        )
        let thirdNode = engine.addWindow(
            token: thirdToken,
            to: workspaceId,
            afterSelection: hiddenNode.id,
            focusedToken: hiddenToken
        )
        _ = controller.workspaceManager.commitWorkspaceSelection(
            nodeId: thirdNode.id,
            focusedToken: thirdToken,
            in: workspaceId,
            onMonitor: controller.workspaceManager.monitorId(for: workspaceId)
        )
        controller.workspaceManager.setNiriRestorePlacements(engine.persistedPlacements(in: workspaceId))

        controller.workspaceManager.setAppHidden(true, pid: hiddenToken.pid, source: .ax)
        let hidePlan = try XCTUnwrap(controller.workspaceManager.withEngineMutationScope {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspaceId]).first
        })
        XCTAssertTrue(controller.layoutRefreshController.executeLayoutPlan(hidePlan))
        XCTAssertEqual(
            engine.columns(in: workspaceId).map { $0.windowNodes.map(\.token) },
            [[firstToken], [hiddenToken], [thirdToken]]
        )
        XCTAssertFalse(hidePlan.diff.frameChanges.contains { $0.token == hiddenToken })
        XCTAssertFalse(hidePlan.diff.restoreChanges.contains { $0.token == hiddenToken })
        XCTAssertFalse(hidePlan.diff.visibilityChanges.contains { change in
            switch change {
            case let .show(token),
                 let .hide(token, _):
                token == hiddenToken
            }
        })
        XCTAssertEqual(controller.workspaceManager.restoreIntent(for: thirdToken)?.niriPlacement?.columnIndex, 2)

        controller.workspaceManager.setAppHidden(false, pid: hiddenToken.pid, source: .ax)
        _ = controller.workspaceManager.withEngineMutationScope {
            controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspaceId])
        }

        XCTAssertEqual(
            engine.columns(in: workspaceId).map { $0.windowNodes.map(\.token) },
            [[firstToken], [hiddenToken], [thirdToken]]
        )
    }

    func testIPCWindowVisibilitySkipsUnrequestedFieldsAndRejectedWindows() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_044, windowId: 880_144, to: workspaceId, controller: controller)
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "ordered-in-tests")
        router.windowOrderedInProvider = { windowId in
            XCTFail("Unexpected visibility check for window \(windowId)")
            return true
        }

        let ids = router.windowsResult(IPCQueryRequest(name: .windows, fields: ["window-id"])).windows
        XCTAssertEqual(ids.compactMap(\.windowId), [token.windowId])
        XCTAssertNil(ids.first?.isVisible)
        let frames = router.windowsResult(IPCQueryRequest(name: .windows, fields: ["frame"])).windows
        XCTAssertEqual(frames.count, 1)
        XCTAssertNil(frames.first?.isVisible)
        let apps = router.windowsResult(IPCQueryRequest(name: .windows, fields: ["is-app-hidden"])).windows
        XCTAssertEqual(apps.first?.isAppHidden, false)
        XCTAssertNil(apps.first?.isVisible)

        for selectors in [
            IPCQuerySelectors(visible: true, floating: true),
            IPCQuerySelectors(visible: true, scratchpad: true),
            IPCQuerySelectors(visible: true, app: "Unmatched app"),
            IPCQuerySelectors(visible: true, bundleId: "test.unmatched")
        ] {
            let request = IPCQueryRequest(name: .windows, selectors: selectors, fields: ["is-visible"])
            XCTAssertTrue(router.windowsResult(request).windows.isEmpty)
        }
    }

    func testIPCWindowVisibilityUsesTheSameReadingForSelectionAndOutput() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_045, windowId: 880_145, to: workspaceId, controller: controller)
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "ordered-in-tests")
        var checks = 0
        router.windowOrderedInProvider = { _ in
            checks += 1
            return checks == 1
        }
        let request = IPCQueryRequest(
            name: .windows, selectors: IPCQuerySelectors(visible: true), fields: ["window-id", "is-visible"]
        )
        let windows = router.windowsResult(request).windows
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(windows.compactMap(\.windowId), [token.windowId])
        XCTAssertEqual(windows.first?.isVisible, true)

        XCTAssertTrue(router.windowsResult(request).windows.isEmpty)
        XCTAssertEqual(checks, 2)
    }

    func testIPCWindowVisibilityReportsOrderedOutWindowAsNotVisible() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let orderedOutToken = addWindow(
            pid: 880_041,
            windowId: 880_141,
            to: workspaceId,
            controller: controller
        )
        let orderedInToken = addWindow(
            pid: 880_042,
            windowId: 880_142,
            to: workspaceId,
            controller: controller
        )
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "ordered-in-tests")
        router.windowOrderedInProvider = { $0 != UInt32(orderedOutToken.windowId) }

        let windows = router.windowsResult(IPCQueryRequest(name: .windows)).windows

        XCTAssertEqual(windows.first { $0.pid == orderedOutToken.pid }?.isVisible, false)
        XCTAssertEqual(windows.first { $0.pid == orderedInToken.pid }?.isVisible, true)
        let visibleWindows = router.windowsResult(
            IPCQueryRequest(name: .windows, selectors: IPCQuerySelectors(visible: true))
        ).windows
        XCTAssertEqual(visibleWindows.compactMap(\.pid), [orderedInToken.pid])
    }

    func testIPCWindowVisibilityTreatsUnknownOrderedInStateAsVisible() throws {
        let controller = makeController()
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = addWindow(pid: 880_043, windowId: 880_143, to: workspaceId, controller: controller)
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "ordered-in-tests")
        var checks = 0
        router.windowOrderedInProvider = { _ in
            checks += 1
            return nil
        }

        let windows = router.windowsResult(IPCQueryRequest(name: .windows)).windows

        XCTAssertEqual(windows.first { $0.pid == token.pid }?.isVisible, true)
        XCTAssertEqual(checks, 1)

        let visibleWindows = router.windowsResult(
            IPCQueryRequest(name: .windows, selectors: IPCQuerySelectors(visible: true), fields: ["pid"])
        ).windows
        XCTAssertEqual(visibleWindows.compactMap(\.pid), [token.pid])
        XCTAssertNil(visibleWindows.first?.isVisible)
        XCTAssertEqual(checks, 2)
    }

    private func makeController(
        windowFocusOperations: WindowFocusOperations = WindowFocusOperations(
            activateApp: { _ in },
            focusSpecificWindow: { _, _, _ in },
            raiseWindow: { _ in }
        )
    ) -> WMController {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMMacOSHiddenAppTests-\(UUID().uuidString)", isDirectory: true)
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        return WMController(settings: settings, windowFocusOperations: windowFocusOperations)
    }

    private func addWindow(
        pid: pid_t,
        windowId: Int,
        to workspaceId: WorkspaceDescriptor.ID,
        controller: WMController
    ) -> WindowToken {
        controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId
        )
    }
}
