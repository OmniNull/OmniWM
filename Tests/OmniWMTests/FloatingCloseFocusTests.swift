// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class FloatingCloseFocusTests: XCTestCase {
    private enum Destination: CaseIterable {
        case local
        case otherNiri
        case otherDwindle
    }

    private enum Intent {
        case nativeSwitch
        case click
        case managed
    }

    func testCloseAndFocusNotificationsInEitherOrderKeepThePreviousTile() async throws {
        for destination in Destination.allCases {
            for focusFirst in [false, true] {
                let test = try await Popup(destination)
                defer { test.stop() }
                if focusFirst { test.postFocus() }
                test.postClose()
                if !focusFirst { test.postFocus() }
                test.controller.eventIntake.drainNow()
                XCTAssertTrue(test.handler.hasPendingLifecycleDestruction(test.popup))
                test.controller.eventIntake.drainNow()
                let probe = try XCTUnwrap(test.controller.intentLedger.openSameAppCloseProbe())
                XCTAssertEqual(test.handler.lifecycleQueries.deferredCloseProbeExpiration, probe.intent.id)
                await test.assertRecovered()
            }
        }
    }

    func testFocusDuringReplacementHoldKeepsThePreviousTile() async throws {
        for destination in Destination.allCases {
            let test = try await Popup(destination)
            defer { test.stop() }
            test.postClose()
            test.controller.eventIntake.drainNow()
            await test.handler.lifecycleQueries.task?.value
            XCTAssertTrue(test.handler.hasPendingManagedReplacementDestroy(test.popup))
            test.observeFocus()
            await test.assertRecovered()
        }
    }

    func testFocusReadCompletesAfterCloseArrives() async throws {
        let test = try await Popup(.otherNiri)
        defer { test.stop() }
        let fact = test.fact
        test.controller.factResolver.factProvider = nil
        test.controller.factResolver.deferredFactProvider = { _ in fact }
        await WindowAdmissionTestSupport.awaitActivationFactsDelivery(to: test.controller) {
            test.postFocus()
            test.controller.eventIntake.drainNow()
            test.postClose()
            test.controller.eventIntake.drainNow()
        }
        await test.assertRecovered()
    }

    func testReturnToSameBrowserTileIsImmediateWhilePopupCloses() async throws {
        enum Order: CaseIterable {
            case closeThenFocus, focusThenClose, confirmedClose
        }
        for order in Order.allCases {
            let test = try await Popup(.local)
            defer { test.stop() }
            let manager = test.controller.workspaceManager
            let node = try XCTUnwrap(test.controller.niriEngine?.findNode(for: test.browser, in: test.local))
            manager.commitWorkspaceSelection(nodeId: node.id, focusedToken: test.browser, in: test.local)
            XCTAssertTrue(manager.setManagedFocus(test.browser, in: test.local))
            XCTAssertTrue(manager.setManagedFocus(test.popup, in: test.local))
            XCTAssertEqual(manager.lastFocusedToken(in: test.local), test.browser)
            if order == .focusThenClose { test.postFocus() }
            test.postClose()
            if order == .closeThenFocus { test.postFocus() }
            test.controller.eventIntake.drainNow()
            if order == .confirmedClose {
                await test.handler.lifecycleQueries.task?.value
                test.observeFocus()
            } else {
                test.controller.eventIntake.drainNow()
            }
            test.assertBrowserFocused()
            await test.settle()
            XCTAssertNil(manager.entry(for: test.popup))
            XCTAssertTrue(test.focusedWindows().isEmpty)
            test.assertBrowserFocused()
        }
    }

    func testNativeSwitchAndExplicitFocusStayImmediate() async throws {
        for intent in [Intent.nativeSwitch, .click, .managed] {
            let test = try await Popup(.otherNiri)
            defer { test.stop() }
            let controller = test.controller
            if intent != .nativeSwitch {
                test.postClose()
                controller.eventIntake.drainNow()
            }
            switch intent {
            case .nativeSwitch:
                break
            case .click:
                test.handler.noteMouseFocusIntent(token: test.browser)
            case .managed:
                let request = controller.intentLedger.beginManagedRequest(
                    token: test.browser,
                    workspaceId: test.destination
                )
                _ = controller.workspaceManager.beginManagedFocusRequest(
                    test.browser,
                    in: test.destination,
                    requestId: request.requestId
                )
            }
            test.observeFocus()
            test.assertBrowserFocused()
            if intent == .nativeSwitch {
                test.postClose()
                controller.eventIntake.drainNow()
            }
            await test.settle()
            XCTAssertNil(controller.workspaceManager.entry(for: test.popup))
            test.assertBrowserFocused()
        }
    }

    func testFailedCloseReleasesFocusAndSpaceChangeDoesNotHoldIt() async throws {
        for closed in [false, true] {
            let test = try await Popup(.otherNiri)
            defer { test.stop() }
            let id = UInt32(test.popup.windowId)
            test.handler.lifecycleQueries.query = { _ in throw AXEventHandler.LifecycleQueryError.unavailable }
            test.handler.enqueueLifecycleQuery(windowId: id, kind: closed ? .closed : .spaceDestroyed)
            test.observeFocus()
            if closed {
                XCTAssertEqual(test.controller.workspaceManager.selectedManagedToken, test.popup)
            } else {
                test.assertBrowserFocused()
            }
            await test.handler.lifecycleQueries.task?.value
            test.controller.eventIntake.drainNow()
            XCTAssertNotNil(test.controller.workspaceManager.entry(for: test.popup))
            test.assertBrowserFocused()
        }
    }

    @MainActor
    private final class Popup {
        let controller: WMController
        let local: WorkspaceDescriptor.ID
        let destination: WorkspaceDescriptor.ID
        let prior = WindowToken(pid: 953_001, windowId: 953_101)
        let browser = WindowToken(pid: 953_002, windowId: 953_102)
        let popup: WindowToken
        let priorNode: NiriWindow
        let fact: FocusedWindowFact
        let focusedWindows: () -> [WindowToken]
        var handler: AXEventHandler {
            controller.axEventHandler
        }

        init(_ target: Destination) async throws {
            popup = WindowToken(pid: browser.pid, windowId: 953_103)
            var requests: [WindowToken] = []
            focusedWindows = { requests }
            let controller = WindowAdmissionTestSupport.controller(windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { pid, id, _ in requests.append(WindowToken(pid: pid, windowId: Int(id))) },
                raiseWindow: { _ in }
            ))
            self.controller = controller
            controller.motionPolicy.animationsEnabled = false
            let manager = controller.workspaceManager
            local = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
            switch target {
            case .local: destination = local
            case .otherNiri: destination = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
            case .otherDwindle:
                destination = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
                    named: "92",
                    layoutType: .dwindle,
                    controller: controller
                ))
                controller.dwindleLayoutHandler.enableDwindleLayout()
            }
            _ = manager.focusWorkspace(named: "1")
            controller.niriLayoutHandler.enableNiriLayout()
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            let engine = try XCTUnwrap(controller.niriEngine)
            let browserRef = WindowAdmissionTestSupport.track(browser, in: destination, controller: controller)
            _ = WindowAdmissionTestSupport.track(prior, in: local, controller: controller)
            if target == .otherDwindle {
                let dwindle = try XCTUnwrap(controller.dwindleEngine)
                _ = dwindle.addWindow(token: browser, to: destination, activeWindowFrame: nil)
            } else {
                _ = engine.addWindow(token: browser, to: destination, afterSelection: nil)
            }
            priorNode = engine.addWindow(token: prior, to: local, afterSelection: nil)
            let metadata = ManagedReplacementMetadata(
                bundleId: "com.omniwm.tests.popup", workspaceId: local, mode: .floating,
                role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String,
                title: "popup", windowLevel: 0, parentWindowId: nil, frame: CGRect(
                    x: 100,
                    y: 100,
                    width: 600,
                    height: 400
                )
            )
            manager.addWindow(
                WindowAdmissionTestSupport.axRef(for: popup), pid: popup.pid, windowId: popup.windowId,
                to: local, mode: .floating, managedReplacementMetadata: metadata
            )
            fact = FocusedWindowFact(axRef: browserRef, isFullscreen: false, isSystemModalSurface: false)
            manager.commitWorkspaceSelection(nodeId: priorNode.id, focusedToken: prior, in: local)
            XCTAssertTrue(manager.setManagedFocus(prior, in: local))
            XCTAssertTrue(manager.setManagedFocus(popup, in: local))
            XCTAssertEqual(manager.nativeManagedFocusToken, popup)
            controller.axEventHandler.windowInfoProvider = { _ in nil }
            controller.factResolver.factProvider = { [fact, browser] in $0 == browser.pid ? fact : nil }
            controller.hasStartedServices = true
            controller.eventIntake.open(sink: controller.eventInterpreter)
        }

        func postFocus() {
            XCTAssertTrue(EventIntake.post(.axWindow(.focusedWindowChanged(pid: browser.pid, callbackGeneration: nil))))
        }

        func postClose() {
            XCTAssertTrue(EventIntake.post(.cgs(.closed(windowId: UInt32(popup.windowId)))))
        }

        func observeFocus() {
            XCTAssertTrue(handler.handleAppActivation(pid: browser.pid, source: .focusedWindowChanged))
            controller.eventIntake.drainNow()
        }

        func settle() async {
            await handler.lifecycleQueries.task?.value
            await handler.awaitPendingManagedReplacementBursts(for: [popup.pid])
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        }

        func assertRecovered() async {
            XCTAssertEqual(controller.activeWorkspace()?.id, local)
            await settle()
            let manager = controller.workspaceManager
            XCTAssertNil(manager.entry(for: popup))
            XCTAssertEqual(controller.activeWorkspace()?.id, local)
            XCTAssertEqual(manager.niriViewportState(for: local).selectedNodeId, priorNode.id)
            XCTAssertEqual(focusedWindows(), [prior])
            XCTAssertNil(controller.intentLedger.openSameAppCloseProbe())
            XCTAssertNil(handler.lifecycleQueries.deferredCloseProbeExpiration)
            XCTAssertEqual(manager.invariantViolationCountsDump(), "clean")
        }

        func assertBrowserFocused() {
            XCTAssertEqual(controller.workspaceManager.selectedManagedToken, browser)
            XCTAssertEqual(controller.activeWorkspace()?.id, destination)
            XCTAssertNil(controller.intentLedger.openSameAppCloseProbe())
            XCTAssertNil(handler.lifecycleQueries.deferredCloseProbeExpiration)
        }

        func stop() {
            handler.resetManagedReplacementState()
            controller.eventIntake.close()
            controller.deadlineWheel.stop()
        }
    }
}
