// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class HostedSettingsWindowTests: XCTestCase {
    func testAdmittedSettingsWindowFloatsOnTheActiveWorkspace() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        XCTAssertNotNil(fixture.controller.workspaceManager.focusWorkspace(named: "2"))
        XCTAssertEqual(fixture.controller.activeWorkspace()?.id, fixture.second)
        let window = fixture.makeWindow()

        let token = try XCTUnwrap(fixture.admit(window))

        XCTAssertEqual(token, WindowToken(ownWindow: window))
        XCTAssertTrue(fixture.manager.windows[token] === window)
        XCTAssertTrue(window.delegate === fixture.manager)
        XCTAssertNil(fixture.manager.runtime(for: token))
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        XCTAssertEqual(entry.mode, .floating)
        XCTAssertEqual(entry.workspaceId, fixture.second)
        XCTAssertNil(entry.axRef)
        let metadata = try XCTUnwrap(entry.target.hostedMetadata)
        XCTAssertTrue(metadata.admitsFloating)
        XCTAssertEqual(metadata.role, .main)
        XCTAssertEqual(metadata.title, fixture.title)
        XCTAssertEqual(metadata.minimumSize, fixture.minimumSize)
        XCTAssertEqual(metadata.appId, HostedWindowMetadata.settingsAppID)
        XCTAssertEqual(metadata.icon, HostedWindowMetadata.settingsIcon)
    }

    func testSettingsCanOpenTiledAndKeepTheirModeUntilReopened() throws {
        for layout in [LayoutType.niri, .dwindle] {
            let fixture = try HostedSettingsWindowFixture(layout: layout)
            defer { fixture.close() }
            let controller = fixture.controller
            controller.settings.tileSettingsWindow = true
            let window = fixture.makeWindow()
            let token = try XCTUnwrap(fixture.admit(window))
            let entry = try XCTUnwrap(controller.workspaceManager.entry(for: token))
            XCTAssertEqual(entry.mode, .tiling)
            XCTAssertEqual(entry.workspaceId, fixture.first)
            XCTAssertNil(entry.floatingState)
            XCTAssertEqual(entry.target.hostedMetadata?.admitsFloating, false)
            XCTAssertEqual(entry.target.hostedMetadata?.minimumSize, fixture.minimumSize)

            controller.settings.tileSettingsWindow = false
            fixture.manager.showSettingsWindow(window)
            XCTAssertEqual(controller.workspaceManager.entry(for: token)?.mode, .tiling)
            XCTAssertTrue(fixture.manager.close(token))
            XCTAssertNil(controller.workspaceManager.entry(for: token))
            let reopened = try XCTUnwrap(fixture.admit(fixture.makeWindow()))
            XCTAssertEqual(controller.workspaceManager.entry(for: reopened)?.mode, .floating)
        }
    }

    func testSettingsOpenedBeforeStartupUseTiledAdmissionWhenServicesStart() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let controller = fixture.controller
        controller.settings.tileSettingsWindow = true
        controller.hasStartedServices = false
        let settings = fixture.makeSettingsController()
        settings.show(settings: controller.settings, controller: controller)
        let window = try XCTUnwrap(settings.window)
        let token = WindowToken(ownWindow: window)
        XCTAssertNil(controller.workspaceManager.entry(for: token))
        controller.hasStartedServices = true
        fixture.manager.admitPendingSettingsWindow()
        XCTAssertEqual(controller.workspaceManager.entry(for: token)?.mode, .tiling)
    }

    func testClosingTheSettingsWindowRemovesItsEntry() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let commanded = fixture.makeWindow()
        let commandedToken = try XCTUnwrap(fixture.admit(commanded))

        XCTAssertTrue(fixture.manager.close(commandedToken))

        XCTAssertNil(fixture.manager.windows[commandedToken])
        XCTAssertNil(fixture.controller.workspaceManager.entry(for: commandedToken))

        let direct = fixture.makeWindow()
        let directToken = try XCTUnwrap(fixture.admit(direct))

        direct.close()

        XCTAssertNil(fixture.manager.windows[directToken])
        XCTAssertNil(fixture.controller.workspaceManager.entry(for: directToken))
    }

    func testSwitcherListsTheAdmittedSettingsWindowWithItsTitle() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let controller = fixture.controller
        let token = try XCTUnwrap(fixture.admit(fixture.makeWindow()))
        let external = WindowToken(pid: 114_001, windowId: 114_101)
        _ = WindowAdmissionTestSupport.track(external, in: fixture.first, controller: controller)
        controller.settings.windowSwitcher.enabled = true
        _ = controller.workspaceManager.setManagedFocus(token, in: fixture.first)
        controller.commandHandler.frontmostAppPidProvider = { token.pid }
        controller.commandHandler.frontmostFocusedWindowTokenProvider = { token }
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .windowSwitcher, hasCaptureAccess: { false })
        let switcher = WindowSwitcherController(controller: controller, previewCapture: capture, marker: .unseen())
        defer {
            switcher.shutdown()
            driver.finish()
        }

        switcher.handle(.begin(reverse: false, scope: .activeWorkspace))

        let panel = try XCTUnwrap(
            fixture.registry.visibleWindows().compactMap { $0 as? WindowSwitcherPanel }.first
        )
        let cards = presentationSubviews(WindowSwitcherTile.self, in: try XCTUnwrap(panel.contentView))
        XCTAssertEqual(Set(cards.map(\.handle.id)), [token, external])
        let card = try XCTUnwrap(cards.first { $0.handle.id == token })
        XCTAssertTrue(card.handle === controller.workspaceManager.handle(for: token))
        XCTAssertEqual(card.toolTip, fixture.title)
        XCTAssertEqual(card.name.text, fixture.title)
        switcher.handle(.cancel)
    }

    func testOwnedSettingsWindowStaysRefusedByTheAXPathAndIsAdmittedOnce() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let window = fixture.makeWindow()
        let token = try XCTUnwrap(fixture.admit(window))

        XCTAssertNil(fixture.admit(window))

        XCTAssertEqual(fixture.manager.windows.count, 1)
        XCTAssertEqual(
            fixture.controller.workspaceManager.allEntries().filter { $0.windowId == token.windowId }.count, 1
        )
        XCTAssertTrue(fixture.registry.contains(windowNumber: window.windowNumber))
        let axRef = WindowAdmissionTestSupport.axRef(for: token)
        let evaluation = fixture.controller.evaluateWindowDisposition(axRef: axRef, pid: token.pid)
        XCTAssertEqual(evaluation.decision.disposition, .unmanaged)
        XCTAssertEqual(evaluation.decision.source, .builtInRule(WindowRuleEngine.ownedWindowRuleName))
        guard case let .ignored(ignoredToken, reason) = fixture.controller.axEventHandler.prepareCreateCandidate(
            windowId: UInt32(token.windowId), windowInfo: nil, fallbackToken: token, fallbackAXRef: axRef
        ) else {
            return XCTFail("Expected the AX create path to ignore the owned Settings window")
        }
        XCTAssertEqual(ignoredToken, token)
        XCTAssertEqual(reason, .ownedWindow)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        XCTAssertNil(entry.axRef)
        XCTAssertEqual(entry.target.hostedMetadata?.admitsFloating, true)
    }

    func testSettingsWindowIsQueriedVisibleAgainAfterAWorkspaceRoundTrip() async throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let window = fixture.makeWindow()
        let token = try XCTUnwrap(fixture.admit(window))
        window.orderFront(nil)
        let world = fixture.controller.workspaceManager
        XCTAssertNotNil(world.floatingState(for: token))
        XCTAssertEqual(fixture.queriedVisibility(of: token), true)

        await fixture.activate(fixture.second)

        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(world.hiddenState(for: token)?.reason, .workspaceInactive)
        XCTAssertEqual(fixture.queriedVisibility(of: token), false)

        await fixture.activate(fixture.first)

        XCTAssertTrue(window.isVisible)
        XCTAssertNil(world.hiddenState(for: token))
        XCTAssertEqual(fixture.queriedVisibility(of: token), true)
    }

    func testManagedSettingsWindowNoLongerSuppressesManagedFocusRecovery() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let settings = fixture.makeWindow()
        settings.orderFront(nil)
        XCTAssertTrue(fixture.controller.hasVisibleOwnedWindow)

        _ = try XCTUnwrap(fixture.admit(settings))

        XCTAssertTrue(fixture.registry.contains(windowNumber: settings.windowNumber))
        XCTAssertFalse(fixture.controller.hasVisibleOwnedWindow)
        let unmanaged = fixture.makeWindow()
        unmanaged.orderFront(nil)
        XCTAssertTrue(fixture.controller.hasVisibleOwnedWindow)
    }

    func testHoveringManagedSettingsIgnoresEdgePictureButRespectsOtherOwnedSurfaces() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let controller = fixture.controller
        let window = fixture.makeWindow()
        window.reportsMain = true
        window.orderFront(nil)
        let token = try XCTUnwrap(fixture.admit(window))
        let frame = window.frame
        let mouse = controller.mouseEventHandler
        controller.setFocusFollowsMouse(true)

        let edgePictureWindowId = token.windowId + 1
        fixture.registry.registerWindowNumber(
            surfaceId: "edge-picture",
            policy: SurfacePolicy(
                kind: .niriEdgePicture, hitTestPolicy: .interactive,
                capturePolicy: .excluded, suppressesManagedFocusRecovery: false
            ),
            windowNumber: edgePictureWindowId,
            frameProvider: { frame },
            visibilityProvider: { true }
        )
        mouse.dispatchMouseMoved(at: frame.center, windowIdUnderPointer: edgePictureWindowId)
        XCTAssertTrue(fixture.nativelyFocused.isEmpty)

        fixture.registry.registerWindowNumber(
            surfaceId: "covering-overlay",
            policy: SurfacePolicy(
                kind: .utility, hitTestPolicy: .interactive,
                capturePolicy: .excluded, suppressesManagedFocusRecovery: false
            ),
            windowNumber: token.windowId + 2,
            frameProvider: { frame },
            visibilityProvider: { true }
        )
        mouse.dispatchMouseMoved(at: frame.center, windowIdUnderPointer: token.windowId)
        XCTAssertTrue(fixture.nativelyFocused.isEmpty)

        fixture.registry.unregister(surfaceId: "covering-overlay")
        mouse.dispatchMouseMoved(at: frame.center, windowIdUnderPointer: token.windowId)
        XCTAssertEqual(fixture.nativelyFocused, [token])
        XCTAssertTrue(mouse.shouldBlockOwnWindowInput(at: frame.center, windowIdUnderPointer: token.windowId))
    }

    func testClosingFocusedSettingsRestoresTopmostFloatingWindow() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let controller = fixture.controller
        controller.scriptFocusPolicies = [ConfigFocusPolicy(topmost: true)]
        let window = fixture.makeWindow()
        let settings = try XCTUnwrap(fixture.admit(window))
        let tiled = WindowToken(pid: 114_001, windowId: 114_101)
        let floating = WindowToken(pid: 114_002, windowId: 114_102)
        _ = WindowAdmissionTestSupport.track(tiled, in: fixture.first, controller: controller)
        _ = WindowAdmissionTestSupport.track(floating, in: fixture.first, controller: controller)
        XCTAssertTrue(controller.workspaceManager.setWindowMode(.floating, for: floating))
        XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
            settings, in: fixture.first, onMonitor: fixture.monitor.id, activateWorkspaceOnMonitor: true
        ))
        controller.axEventHandler.frontmostApplicationPIDProvider = { getpid() }
        controller.axEventHandler.frontToBackWindowProvider = { [settings, floating, tiled] }
        controller.axEventHandler.noteMouseFocusIntent(token: settings)

        window.close()

        XCTAssertNil(controller.workspaceManager.entry(for: settings))
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, floating)
    }

    func testATiledSettingsWindowTakesOnlyPressesOnItsOwnTitleBar() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        fixture.controller.settings.tileSettingsWindow = true
        let window = fixture.makeWindow()
        window.reportsMain = true
        window.orderFront(nil)
        let token = try XCTUnwrap(fixture.admit(window))
        let mouse = fixture.controller.mouseEventHandler
        let content = window.convertToScreen(window.contentLayoutRect)
        let titleBar = CGPoint(x: content.midX, y: (content.maxY + window.frame.maxY) / 2)
        for (reached, blocks) in [(token.windowId, false), (token.windowId + 1, true)] {
            mouse.mouseWindowIdProvider = { _ in reached }
            XCTAssertEqual(mouse.shouldBlockOwnWindowInput(at: titleBar), blocks)
        }
        mouse.mouseWindowIdProvider = { _ in
            XCTFail("macOS was asked although the answer is known")
            return token.windowId
        }
        XCTAssertFalse(mouse.shouldBlockOwnWindowInput(at: titleBar, windowIdUnderPointer: token.windowId))
        XCTAssertTrue(mouse.shouldBlockOwnWindowInput(at: content.center))
        XCTAssertTrue(mouse.shouldBlockOwnWindowInput(at: CGPoint(x: window.frame.minX + 1, y: content.midY)))
    }

    func testOwnActivationLeavesTheFocusedSettingsWindowToKeyConfirmation() throws {
        let fixture = try HostedSettingsWindowFixture()
        defer { fixture.close() }
        let controller = fixture.controller
        let token = try XCTUnwrap(fixture.admit(fixture.makeWindow()))
        XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
            token, in: fixture.first, onMonitor: fixture.monitor.id, activateWorkspaceOnMonitor: true
        ))
        var reads = 0
        controller.factResolver.factProvider = { _ in
            reads += 1
            return nil
        }
        controller.axEventHandler.frontmostApplicationPIDProvider = { getpid() }

        controller.axEventHandler.handleAppActivation(pid: getpid(), source: .workspaceDidActivateApplication)

        XCTAssertEqual(reads, 0)
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, token)
        XCTAssertNil(controller.workspaceManager.externalFocusIdentity)
    }
}
