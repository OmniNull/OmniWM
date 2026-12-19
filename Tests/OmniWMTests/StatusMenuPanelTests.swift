// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import QuartzCore
import ScreenCaptureKit
import XCTest

@MainActor
final class StatusMenuPanelTests: XCTestCase {
    private final class RelaunchProbe: AppUpdateCoordinating {
        var onRelaunch: () -> Void = {}

        func checkForUpdatesManually() {
            XCTFail("Relaunch must not check for updates")
        }

        func relaunchApp() {
            onRelaunch()
        }
    }

    func testRelaunchPrecedesQuitAndRunsAfterMenuDismissal() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let probe = RelaunchProbe()
        fixture.model.updateCoordinator = probe
        let relaunched = expectation(description: "Relaunch from the footer")
        probe.onRelaunch = { [weak host = fixture.host] in
            XCTAssertEqual(host?.isVisible, false)
            relaunched.fulfill()
        }
        fixture.show()
        fixture.flush()
        let panel = try XCTUnwrap(fixture.host.panel)
        for _ in 0 ..< 2 {
            try fixture.pressArrow(NSUpArrowFunctionKey, keyCode: UInt16(kVK_UpArrow), in: panel)
        }
        try fixture.pressKey(UInt16(kVK_Return), characters: "\r", in: panel)
        await fulfillment(of: [relaunched], timeout: failureBound)
    }

    func testQuitLeavesMenuActionTaskBeforeEnteringAppKitTermination() async {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let terminated = expectation(description: "Quit dispatched from the application run loop")
        let dismiss = StatusMenuDismissAction(dismiss: {})
        var menuActionReturned = false

        dismiss {
            fixture.model.quit {
                XCTAssertTrue(menuActionReturned)
                terminated.fulfill()
            }
            menuActionReturned = true
        }

        await fulfillment(of: [terminated], timeout: failureBound)
    }

    func testContentIsCappedToScreenAndAnchoredAtEdges() {
        let screen = CGRect(x: -1280, y: 100, width: 1280, height: 700)
        let size = StatusMenuGeometry.panelSize(
            contentSize: CGSize(width: 280, height: 1200),
            visibleFrame: screen
        )
        let frame = PopupAttachment(anchor: CGPoint(x: screen.maxX, y: screen.maxY))
            .frame(size: size, visibleFrame: screen)

        XCTAssertEqual(size, CGSize(width: 280, height: 684))
        XCTAssertTrue(screen.contains(frame))
        XCTAssertEqual(frame.maxX, screen.maxX - 8)
    }

    func testBottomMenuScrollsAboveBarOnShortDisplay() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        var visibleFrame = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        visibleFrame.size.height = 200
        let anchor = CGPoint(x: visibleFrame.midX, y: visibleFrame.minY + 32)
        fixture.host.show(attachment: PopupAttachment(anchor: anchor, edge: .above), visibleFrame: visibleFrame)

        let panel = try XCTUnwrap(fixture.host.panel)
        let scrollView = try XCTUnwrap(fixture.host.rootScrollView)
        XCTAssertEqual(panel.frame.minY, anchor.y + 4)
        XCTAssertTrue(visibleFrame.contains(panel.frame))
        XCTAssertGreaterThan(try XCTUnwrap(scrollView.documentView).frame.height, scrollView.contentSize.height)
    }

    func testSubmenuOpensRightWhenSpaceIsAvailable() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let root = CGRect(x: 100, y: 300, width: 280, height: 600)
        let row = CGRect(x: root.minX, y: 620, width: root.width, height: 30)
        let frame = StatusMenuGeometry.submenuFrame(
            rootFrame: root,
            rowFrame: row,
            size: CGSize(width: 280, height: 300),
            visibleFrame: screen
        )

        XCTAssertGreaterThan(frame.minX, root.maxX)
        XCTAssertEqual(frame.maxY, row.maxY)
        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(frame))
    }

    func testSubmenuOpensLeftAtRightScreenEdge() {
        let screen = CGRect(x: -1280, y: 100, width: 1280, height: 900)
        let root = CGRect(x: screen.maxX - 288, y: 350, width: 280, height: 600)
        let row = CGRect(x: root.minX, y: 650, width: root.width, height: 30)
        let frame = StatusMenuGeometry.submenuFrame(
            rootFrame: root,
            rowFrame: row,
            size: CGSize(width: 280, height: 300),
            visibleFrame: screen
        )

        XCTAssertLessThan(frame.maxX, root.minX)
        XCTAssertEqual(frame.maxY, row.maxY)
        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(frame))
    }

    func testSubmenuFallsBackToLeftScreenInset() {
        let screen = CGRect(x: 0, y: 100, width: 500, height: 500)
        let root = CGRect(x: 200, y: 108, width: 280, height: 484)
        let frame = StatusMenuGeometry.submenuFrame(
            rootFrame: root,
            rowFrame: CGRect(x: root.minX, y: 120, width: root.width, height: 30),
            size: CGSize(width: 280, height: 400),
            visibleFrame: screen
        )

        XCTAssertTrue(screen.insetBy(dx: 8, dy: 8).contains(frame))
        XCTAssertEqual(frame.minX, screen.minX + 8)
        XCTAssertEqual(frame.minY, screen.minY + 8)
    }

    func testRootAndSubmenuShareOneShadowlessPanel() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)

        XCTAssertFalse(panel.hasShadow)
        XCTAssertTrue(submenu.window === panel)
        XCTAssertFalse(submenu.isHidden)
        XCTAssertEqual(fixture.controller.ownedWindowRegistry.visibleWindows(kind: .statusPanel), [panel as NSWindow])
    }

    func testPanelSurvivesKeyLossAndDismissalReleasesOnlyItsLease() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.controller.focusPolicyEngine.beginLease(owner: .nativeMenu, reason: "menu_anywhere", duration: nil)
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let panel = try XCTUnwrap(fixture.host.panel)
        let root = try XCTUnwrap(fixture.host.rootScrollView)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)

        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.level, .popUpMenu)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertGreaterThan(root.frame.height, 40)
        XCTAssertGreaterThan(submenu.frame.height, 40)
        XCTAssertTrue(fixture.controller.ownedWindowRegistry.contains(windowNumber: panel.windowNumber))
        XCTAssertFalse(fixture.controller.ownedWindowRegistry.isCaptureEligible(windowNumber: panel.windowNumber))
        panel.resignKey()
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)

        XCTAssertTrue(fixture.host.isVisible)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(submenu.isHidden)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
        fixture.host.dismiss()
        fixture.host.dismiss()

        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(fixture.controller.ownedWindowRegistry.contains(windowNumber: panel.windowNumber))
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.focusFollowsMouse).allowsFocusChange)
        XCTAssertEqual(fixture.controller.focusPolicyEngine.activeLease?.owner, .nativeMenu)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 2)
    }

    func testBranchesReuseSubmenuWithoutChangingRootFrameDocumentOrScroll() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show(visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 400))
        let panel = try XCTUnwrap(fixture.host.panel)
        let scrollView = try XCTUnwrap(fixture.host.rootScrollView)
        let document = try XCTUnwrap(scrollView.documentView)
        XCTAssertGreaterThan(document.frame.height, scrollView.contentSize.height)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: 40))
        fixture.seedSubmenuRows()
        let rootFrame = panel.convertToScreen(scrollView.frame)
        let scrollOrigin = scrollView.contentView.bounds.origin
        XCTAssertEqual(panel.frame, rootFrame)
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        let submenuDocument = try XCTUnwrap(submenu.documentView)

        for page: StatusMenuPage in [.diagnostics, .help, .advanced] {
            fixture.host.openSubmenu(page, enterKeyboard: false)
            XCTAssertTrue(fixture.host.panel === panel)
            XCTAssertTrue(fixture.host.submenuScrollView === submenu)
            XCTAssertTrue(submenu.documentView === submenuDocument)
            XCTAssertTrue(scrollView.documentView === document)
            XCTAssertEqual(panel.convertToScreen(scrollView.frame), rootFrame)
            XCTAssertEqual(panel.frame, rootFrame.union(panel.convertToScreen(submenu.frame)))
            XCTAssertEqual(scrollView.contentView.bounds.origin, scrollOrigin)
            XCTAssertEqual(fixture.host.presentation.expandedPage, page)
            XCTAssertTrue(panel.isVisible)
            XCTAssertFalse(submenu.isHidden)
        }
        fixture.host.closeSubmenu()

        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertEqual(panel.frame, rootFrame)
        XCTAssertEqual(panel.convertToScreen(scrollView.frame), rootFrame)
        XCTAssertEqual(scrollView.contentView.bounds.origin, scrollOrigin)
        XCTAssertTrue(fixture.controller.ownedWindowRegistry.contains(windowNumber: panel.windowNumber))
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
        fixture.host.dismiss()
        fixture.show()

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(fixture.host.panel === panel)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 3)
    }

    func testSubmenuTopMeetsItsRowTopOnBothSidesOfAScrolledRoot() throws {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1920, height: 400)
        let anchors = [(visibleFrame.minX + statusMenuWidth, true), (visibleFrame.maxX - statusMenuWidth / 2, false)]
        for (anchorX, opensRight) in anchors {
            let fixture = makeFixture()
            defer { fixture.cleanup() }
            fixture.host.show(
                attachment: PopupAttachment(anchor: CGPoint(x: anchorX, y: visibleFrame.maxY)),
                visibleFrame: visibleFrame
            )
            let panel = try XCTUnwrap(fixture.host.panel)
            let scrollView = try XCTUnwrap(fixture.host.rootScrollView)
            let document = try XCTUnwrap(scrollView.documentView)
            let scrollRange = document.frame.height - scrollView.contentSize.height
            XCTAssertTrue(document.isFlipped)
            XCTAssertGreaterThan(scrollRange, 0)
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: scrollRange / 2))
            let row = try XCTUnwrap(fixture.seedSubmenuRows()[.advanced])
            fixture.host.openSubmenu(.advanced, enterKeyboard: false)
            let rootFrame = panel.convertToScreen(scrollView.frame)
            let submenuFrame = panel.convertToScreen(try XCTUnwrap(fixture.host.submenuScrollView).frame)
            let rowTop = rootFrame.maxY - (row.minY - scrollView.contentView.bounds.minY)

            XCTAssertGreaterThan(scrollView.contentView.bounds.minY, 0)
            XCTAssertEqual(submenuFrame.maxY, rowTop)
            XCTAssertEqual(submenuFrame.minX > rootFrame.maxX, opensRight)
            XCTAssertEqual(submenuFrame.maxX < rootFrame.minX, !opensRight)
        }
    }

    func testRootScrollClosesSubmenuAndKeepsRootOpen() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show(visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 400))
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        let scrollView = try XCTUnwrap(fixture.host.rootScrollView)
        let rootFrame = panel.convertToScreen(scrollView.frame)
        let origin = scrollView.contentView.bounds.origin

        scrollView.contentView.scroll(to: CGPoint(x: origin.x, y: origin.y == 0 ? 40 : 0))
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame, rootFrame)
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
    }

    func testHoverCancellationPreventsDelayedOpening() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.hoverSubmenu(.advanced, hovered: true)
        let abandonedDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)
        fixture.host.hoverSubmenu(.advanced, hovered: false)
        await abandonedDwell.value

        XCTAssertEqual(fixture.sleeper.requestedDurations, [.milliseconds(150)])
        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertNotEqual(fixture.host.submenuScrollView?.isHidden, false)
        fixture.host.hoverSubmenu(.help, hovered: true)
        let dismissedDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(fixture.sleeper.pendingCount, 1)
        fixture.host.dismiss()
        await dismissedDwell.value

        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertNotEqual(fixture.host.submenuScrollView?.isHidden, false)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 2)
    }

    func testHoverSwitchesBranchesAndUnrelatedControlClosesSubmenu() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.hoverSubmenu(.advanced, hovered: true)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(fixture.sleeper.requestedDurations, [.milliseconds(150)])
        XCTAssertNil(fixture.host.presentation.expandedPage)
        try await fixture.elapseHoverDwell()

        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        fixture.host.hoverSubmenu(.help, hovered: true)
        try await fixture.elapseHoverDwell()

        XCTAssertEqual(fixture.host.presentation.expandedPage, .help)
        XCTAssertTrue(fixture.host.submenuScrollView === submenu)
        XCTAssertFalse(submenu.isHidden)
        fixture.host.hoverSubmenu(nil, hovered: true)
        try await fixture.elapseHoverDwell()

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertTrue(fixture.host.isVisible)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
    }

    func testSupersededHoverCannotOpenAfterItsDwellElapses() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        fixture.host.hoverSubmenu(.help, hovered: true)
        let supersededDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)
        fixture.sleeper.resumeNext()
        fixture.host.hoverSubmenu(nil, hovered: true)
        let closeDwell = try XCTUnwrap(fixture.host.hoverTask)
        await supersededDwell.value

        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
        fixture.sleeper.resumeNext()
        await closeDwell.value

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertTrue(fixture.host.isVisible)
    }

    func testEnteringSubmenuCancelsPendingHoverClose() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        fixture.host.hoverSubmenu(nil, hovered: true)
        let closeDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(fixture.sleeper.pendingCount, 1)
        fixture.host.submenuEntered()
        await closeDwell.value

        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
        XCTAssertFalse(submenu.isHidden)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
    }

    func testOpenBranchHighlightFollowsThePointerAcrossControls() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let presentation = fixture.host.presentation
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)

        XCTAssertTrue(presentation.showsBranchHighlight(.advanced))
        fixture.host.hoverSubmenu(.diagnostics, hovered: true)
        let crossedDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(presentation.expandedPage, .advanced)
        XCTAssertFalse(presentation.showsBranchHighlight(.advanced))
        XCTAssertFalse(presentation.showsBranchHighlight(.diagnostics))
        presentation.noteKeyboardUse()
        fixture.host.submenuEntered()
        await crossedDwell.value

        XCTAssertFalse(presentation.showsFocusRing)
        XCTAssertTrue(presentation.showsBranchHighlight(.advanced))
        fixture.host.hoverSubmenu(.help, hovered: true)
        let helpDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)
        fixture.host.hoverSubmenu(.help, hovered: false)
        await helpDwell.value

        XCTAssertEqual(presentation.expandedPage, .advanced)
        XCTAssertFalse(presentation.showsBranchHighlight(.advanced))
        fixture.host.hoverSubmenu(nil, hovered: true)
        let closeDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertFalse(presentation.showsBranchHighlight(.advanced))
        fixture.host.hoverSubmenu(nil, hovered: false)
        await closeDwell.value

        XCTAssertFalse(presentation.showsBranchHighlight(.advanced))
        fixture.host.hoverSubmenu(.advanced, hovered: true)
        XCTAssertTrue(presentation.showsBranchHighlight(.advanced))
        XCTAssertNil(fixture.host.hoverTask)
        fixture.host.hoverSubmenu(.diagnostics, hovered: true)
        try await fixture.elapseHoverDwell()

        XCTAssertEqual(presentation.expandedPage, .diagnostics)
        XCTAssertTrue(presentation.showsBranchHighlight(.diagnostics))
        XCTAssertFalse(presentation.showsBranchHighlight(.advanced))
        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
    }

    func testFocusRingWaitsForKeyboardUseAndResetsOnReopen() {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let presentation = fixture.host.presentation
        fixture.show()
        XCTAssertFalse(presentation.showsFocusRing)

        presentation.noteKeyboardUse()
        XCTAssertTrue(presentation.showsFocusRing)
        fixture.host.dismiss()
        fixture.show()

        XCTAssertFalse(presentation.showsFocusRing)
    }

    func testHardwareArrowKeyMovesMenuFocus() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let expectsKey = try fixture.sessionAllowsKeyWindow
        fixture.show()
        let root = try XCTUnwrap(fixture.host.panel)
        XCTAssertTrue(root.canBecomeKey)
        XCTAssertTrue(root.isVisible)
        XCTAssertEqual(root.isKeyWindow, expectsKey)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        try fixture.pressDownArrow(in: root)

        XCTAssertTrue(fixture.host.presentation.showsFocusRing)
    }

    func testPointerFocusSwitchesLevelsWithoutMovingKeyStatus() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let expectsKey = try fixture.sessionAllowsKeyWindow
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let root = try XCTUnwrap(fixture.host.rootScrollView)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        fixture.flush()
        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertTrue(fixture.keyboardIsIn(root))

        let presentation = fixture.host.presentation
        try fixture.pressDownArrow(in: panel)
        XCTAssertTrue(presentation.showsFocusRing)
        XCTAssertTrue(fixture.keyboardIsIn(root))
        fixture.host.focusHoveredPanel(.help)
        XCTAssertTrue(presentation.hasKeyboard(.root))
        XCTAssertTrue(presentation.showsFocusRing)

        for page: StatusMenuPage in [.advanced, .root] {
            fixture.host.focusHoveredPanel(page)
            XCTAssertEqual(panel.isKeyWindow, expectsKey)
            XCTAssertTrue(presentation.hasKeyboard(page))
            XCTAssertFalse(presentation.hasKeyboard(page == .root ? .advanced : .root))
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: false,
                isHovered: true
            ), .highlight)

            try fixture.pressDownArrow(in: panel)
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: true,
                isHovered: true
            ), .highlight)
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: false,
                isHovered: true
            ), .none)
        }

        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertFalse(submenu.isHidden)
        let levels = try XCTUnwrap(panel.contentView?.subviews)
        XCTAssertLessThan(
            try XCTUnwrap(levels.firstIndex(of: root)),
            try XCTUnwrap(levels.firstIndex(of: submenu))
        )
        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
    }

    func testArrowKeysMoveTheKeyboardBetweenLevelsOfTheKeyPanel() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let expectsKey = try fixture.sessionAllowsKeyWindow
        let presentation = fixture.host.presentation
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let root = try XCTUnwrap(fixture.host.rootScrollView)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        let rootFrame = panel.convertToScreen(root.frame)
        let statusPanels = { fixture.controller.ownedWindowRegistry.visibleWindows(kind: .statusPanel) }
        fixture.flush()
        XCTAssertTrue(fixture.keyboardIsIn(root))
        presentation.rootFocusRequest = .advanced
        presentation.focusGeneration &+= 1
        fixture.flush()
        XCTAssertTrue(fixture.keyboardIsIn(root))

        try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: UInt16(kVK_RightArrow), in: panel)

        XCTAssertEqual(presentation.expandedPage, .advanced)
        XCTAssertTrue(presentation.hasKeyboard(.advanced))
        XCTAssertTrue(fixture.keyboardIsIn(submenu))
        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertEqual(statusPanels(), [panel as NSWindow])
        try fixture.pressDownArrow(in: panel)
        XCTAssertTrue(fixture.keyboardIsIn(submenu))
        try fixture.pressArrow(NSLeftArrowFunctionKey, keyCode: UInt16(kVK_LeftArrow), in: panel)

        XCTAssertNil(presentation.expandedPage)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertTrue(presentation.hasKeyboard(.root))
        XCTAssertEqual(presentation.rootFocusRequest, .advanced)
        XCTAssertTrue(fixture.keyboardIsIn(root))
        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertEqual(panel.frame, rootFrame)
        XCTAssertEqual(statusPanels(), [panel as NSWindow])
    }

    func testPanelAreaOutsideBothLevelsIsNotPartOfTheMenu() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let rootFrame = panel.convertToScreen(try XCTUnwrap(fixture.host.rootScrollView).frame)
        let submenuFrame = panel.convertToScreen(try XCTUnwrap(fixture.host.submenuScrollView).frame)
        let gapX = submenuFrame.minX >= rootFrame.maxX
            ? (rootFrame.maxX + submenuFrame.minX) / 2
            : (submenuFrame.maxX + rootFrame.minX) / 2
        let gapY = (max(rootFrame.minY, submenuFrame.minY) + min(rootFrame.maxY, submenuFrame.maxY)) / 2
        let gap = CGPoint(x: gapX, y: gapY)
        let registry = fixture.controller.ownedWindowRegistry

        XCTAssertEqual(panel.frame, rootFrame.union(submenuFrame))
        XCTAssertTrue(panel.frame.contains(gap))
        XCTAssertFalse(rootFrame.contains(gap))
        XCTAssertFalse(submenuFrame.contains(gap))
        XCTAssertFalse(registry.contains(point: gap))
        XCTAssertTrue(registry.contains(point: CGPoint(x: rootFrame.midX, y: rootFrame.midY)))
        XCTAssertTrue(registry.contains(point: CGPoint(x: submenuFrame.midX, y: submenuFrame.midY)))
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: panel.convertPoint(fromScreen: gap), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        ))
        NSApp.sendEvent(click)

        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertFalse(panel.isVisible)
    }

    func testOpenBranchYieldsItsHighlightToKeyboardNavigationInTheRootMenu() {
        let presentation = StatusMenuPresentation()
        let expandedPage = StatusMenuPage.advanced
        presentation.highlightedBranch = expandedPage
        presentation.noteKeyboardUse()

        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: true,
            isHovered: false,
            isBranchHighlighted: presentation.showsBranchHighlight(expandedPage)
        ), .highlight)
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: false,
            isHovered: true,
            isBranchHighlighted: presentation.showsBranchHighlight(expandedPage)
        ), .none)

        presentation.moveKeyboard(to: expandedPage)
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: false,
            isHovered: false,
            isBranchHighlighted: presentation.showsBranchHighlight(expandedPage)
        ), .highlight)
    }

    func testKeyboardFocusFillsFullWidthRowsAndRingsToggleTiles() {
        let presentation = StatusMenuPresentation()
        presentation.noteKeyboardUse()

        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: true,
            isHovered: false
        ), .highlight)
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: true,
            isHovered: false,
            ringsFocus: true
        ), .focusRing)
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: false,
            isHovered: true
        ), .none)
        presentation.notePointerUse()

        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: true,
            isHovered: true,
            ringsFocus: true
        ), .highlight)
    }

    func testMenuOpensWithNothingSelectedSoReturnOrSpaceClosesIt() throws {
        for (keyCode, characters) in [(UInt16(kVK_Return), "\r"), (UInt16(kVK_Space), " ")] {
            let fixture = makeFixture()
            defer { fixture.cleanup() }
            fixture.showOnlyBranchRows()
            fixture.show()
            fixture.flush()
            let panel = try XCTUnwrap(fixture.host.panel)
            XCTAssertTrue(fixture.keyboardIsIn(try XCTUnwrap(fixture.host.rootScrollView)))

            try fixture.pressKey(keyCode, characters: characters, in: panel)

            XCTAssertFalse(fixture.host.isVisible)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testFirstDownOrTabSelectsTheFirstItemAndUpOrShiftTabTheLast() throws {
        let down = String(Character(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey))))
        let up = String(Character(try XCTUnwrap(UnicodeScalar(NSUpArrowFunctionKey))))
        let backTab = String(Character(try XCTUnwrap(UnicodeScalar(NSBackTabCharacter))))
        let arrowFlags: NSEvent.ModifierFlags = [.function, .numericPad]
        let keys: [(characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags, fromEnd: Bool)] = [
            (down, UInt16(kVK_DownArrow), arrowFlags, false),
            ("\t", UInt16(kVK_Tab), [], false),
            (up, UInt16(kVK_UpArrow), arrowFlags, true),
            ("\t", UInt16(kVK_Tab), [.shift], true),
            (backTab, UInt16(kVK_Tab), [.shift], true)
        ]
        for key in keys {
            let fixture = makeFixture()
            defer { fixture.cleanup() }
            fixture.showOnlyBranchRows()
            fixture.show()
            fixture.seedSubmenuRows()
            fixture.flush()
            let panel = try XCTUnwrap(fixture.host.panel)
            let presses = key.fromEnd ? fixture.trailingRowCount + 1 : fixture.leadingRowCount + 1
            for _ in 0 ..< presses {
                try fixture.pressKey(key.keyCode, characters: key.characters, modifiers: key.modifiers, in: panel)
                XCTAssertTrue(fixture.host.presentation.showsFocusRing)
            }
            try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: UInt16(kVK_RightArrow), in: panel)

            XCTAssertEqual(fixture.host.presentation.expandedPage, key.fromEnd ? .help : .advanced)
            XCTAssertTrue(fixture.host.isVisible)
        }
    }

    func testKeyboardEntryIntoASubmenuSelectsItsFirstItem() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let performed = expectation(description: "Return performs the submenu's first item")
        fixture.model.settingsFileActionPerformer = { action, _ in
            XCTAssertEqual(action, .reveal)
            performed.fulfill()
            return .revealed
        }
        fixture.showOnlyBranchRows()
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.flush()
        let panel = try XCTUnwrap(fixture.host.panel)
        for _ in 0 ... fixture.leadingRowCount {
            try fixture.pressDownArrow(in: panel)
        }
        try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: UInt16(kVK_RightArrow), in: panel)
        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)

        try fixture.pressKey(UInt16(kVK_Return), characters: "\r", in: panel)

        await fulfillment(of: [performed], timeout: failureBound)
    }

    func testNavigationStartsNeutralAtTheRootAndOnTheFirstItemOfASubmenu() {
        let order: [StatusMenuFocusItem] = [.action("First"), .action("Second"), .action("Last")]

        XCTAssertEqual(StatusMenuFocusNavigation.entryFocus(on: .root, order: order), .menu)
        XCTAssertEqual(StatusMenuFocusNavigation.entryFocus(on: .advanced, order: order), order.first)
        XCTAssertEqual(StatusMenuFocusNavigation.step(from: .menu, in: order, backwards: false), order.first)
        XCTAssertEqual(StatusMenuFocusNavigation.step(from: .menu, in: order, backwards: true), order.last)
        XCTAssertEqual(StatusMenuFocusNavigation.focus(nil, keptIn: order, on: .root), .menu)
        XCTAssertEqual(StatusMenuFocusNavigation.focus(.menu, keptIn: order, on: .advanced), .menu)
        XCTAssertEqual(StatusMenuFocusNavigation.focus(.action("Removed"), keptIn: order, on: .advanced), .menu)
    }

    func testPointerLeavingThePointerSelectionClearsIt() {
        let hovered = StatusMenuFocusItem.action("Settings")
        let other = StatusMenuFocusItem.action("App Rules")

        for (focused, remaining) in [(hovered, StatusMenuFocusItem.menu), (other, other), (.menu, .menu)] {
            XCTAssertEqual(StatusMenuFocusNavigation.focus(
                afterPointerLeaves: hovered,
                focused: focused,
                keyboardOwnsSelection: false
            ), remaining)
        }
    }

    func testPointerMotionSwitchesBackToTheHoveredBranchAfterKeyboardNavigation() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.showOnlyBranchRows()
        fixture.show()
        let row = try XCTUnwrap(fixture.seedSubmenuRows()[.advanced])
        fixture.flush()
        let host = fixture.host
        let panel = try XCTUnwrap(host.panel)
        let presentation = host.presentation
        let hover = { (hovered: Bool) in host.hoverSubmenu(.advanced, hovered: hovered) }
        hover(true)
        try await fixture.elapseHoverDwell()
        XCTAssertEqual(presentation.expandedPage, .advanced)
        for _ in 0 ... (fixture.leadingRowCount + 1) {
            try fixture.pressDownArrow(in: panel)
        }
        try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: UInt16(kVK_RightArrow), in: panel)
        XCTAssertEqual(presentation.expandedPage, .diagnostics)
        XCTAssertTrue(presentation.showsBranchHighlight(.diagnostics))

        let focus = StatusMenuHoverFocusAction { _, _ in host.focusHoveredPanel(.root) }
        let showsFocusRing = presentation.showsFocusRing
        func move(_ x: CGFloat) {
            focus.resumePointerFocus(
                .active(CGPoint(x: x, y: row.height / 2)), over: .action(StatusMenuPage.advanced.title),
                isEnabled: true,
                keyboardOwnsSelection: showsFocusRing, onHover: hover
            )
        }

        move(row.width / 4)
        XCTAssertFalse(presentation.showsFocusRing)
        XCTAssertFalse(presentation.showsBranchHighlight(.diagnostics))
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing, isFocused: false, isHovered: true,
            isBranchHighlighted: presentation.showsBranchHighlight(.advanced)
        ), .highlight)
        let dwell = try XCTUnwrap(host.hoverTask)
        move(row.width / 2)
        XCTAssertEqual(host.hoverTask, dwell)
        try await fixture.elapseHoverDwell()
        XCTAssertEqual(presentation.expandedPage, .advanced)
        XCTAssertTrue(presentation.showsBranchHighlight(.advanced))
        XCTAssertFalse(presentation.showsBranchHighlight(.diagnostics))
    }

    func testMotionWithinAHoveredRowReclaimsKeyboardFocusOnlyOnce() {
        let presentation = StatusMenuPresentation()
        let row = StatusMenuFocusItem.action("App Rules")
        var selections: [StatusMenuFocusItem] = []
        let focus = StatusMenuHoverFocusAction { item, hovered in
            XCTAssertTrue(hovered)
            selections.append(item)
            presentation.notePointerUse()
        }
        var hovers: [Bool] = []
        let hover = { (hovered: Bool) in hovers.append(hovered) }
        presentation.noteKeyboardUse()
        focus.resumePointerFocus(
            .ended, over: row, isEnabled: true, keyboardOwnsSelection: presentation.showsFocusRing, onHover: hover
        )
        focus.resumePointerFocus(
            .active(.zero), over: row, isEnabled: false, keyboardOwnsSelection: presentation.showsFocusRing,
            onHover: hover
        )
        XCTAssertTrue(selections.isEmpty)

        let onePointRight = CGPoint(x: 1, y: 0)
        for point in [CGPoint.zero, onePointRight] {
            focus.resumePointerFocus(
                .active(point), over: row, isEnabled: true,
                keyboardOwnsSelection: presentation.showsFocusRing, onHover: hover
            )
        }
        XCTAssertEqual(selections, [row])
        XCTAssertEqual(hovers, [true])
        XCTAssertFalse(presentation.showsFocusRing)
    }

    func testPointerLeavingAKeyboardSelectionKeepsIt() {
        let presentation = StatusMenuPresentation()
        let row = StatusMenuFocusItem.action("Settings")
        presentation.noteKeyboardUse()

        XCTAssertEqual(StatusMenuFocusNavigation.focus(
            afterPointerLeaves: row,
            focused: row,
            keyboardOwnsSelection: presentation.showsFocusRing
        ), row)
        presentation.notePointerUse()

        XCTAssertEqual(StatusMenuFocusNavigation.focus(
            afterPointerLeaves: row,
            focused: row,
            keyboardOwnsSelection: presentation.showsFocusRing
        ), .menu)
    }

    func testNavigatingOntoTheOnlyItemAgainLeavesFocusAndLayoutAlone() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.model.updateCoordinator = RelaunchProbe()
        fixture.showOnlyBranchRows()
        for item: StatusMenuItem in [.advanced, .diagnostics, .helpLinks] {
            fixture.model.settings.statusMenu.setMenuItem(item, isVisible: false)
        }
        fixture.show()
        fixture.controller.diagnosticsIssues = []
        fixture.flush()
        XCTAssertEqual(fixture.leadingRowCount, 0)
        let panel = try XCTUnwrap(fixture.host.panel)
        var settlements = 0
        let settle = panel.onFocusSettlement
        panel.onFocusSettlement = {
            settlements += 1
            settle?()
        }
        try fixture.pressDownArrow(in: panel)
        XCTAssertEqual(settlements, 1)
        fixture.host.presentation.notePointerUse()

        try fixture.pressDownArrow(in: panel)
        try fixture.pressKey(UInt16(kVK_Tab), characters: "\t", in: panel)

        XCTAssertEqual(settlements, 1)
        XCTAssertTrue(fixture.host.presentation.showsFocusRing)
        XCTAssertTrue(fixture.host.isVisible)
    }

    func testReturnActivatesTheSubmenuAfterPointerUse() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let activated = expectation(description: "Return performs the focused settings file action")
        fixture.model.settingsFileActionPerformer = { [weak host = fixture.host] action, _ in
            XCTAssertFalse(host?.isVisible ?? true)
            activated.fulfill()
            return action == .open ? .opened : .revealed
        }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let panel = try XCTUnwrap(fixture.host.panel)
        XCTAssertTrue(fixture.keyboardIsIn(try XCTUnwrap(fixture.host.submenuScrollView)))
        try fixture.pressDownArrow(in: panel)
        fixture.host.focusHoveredPanel(.advanced)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        try fixture.pressDownArrow(in: panel)
        XCTAssertTrue(fixture.host.presentation.showsFocusRing)

        try fixture.pressKey(UInt16(kVK_Return), characters: "\r", in: panel)

        await fulfillment(of: [activated], timeout: failureBound)
    }

    func testEscapeFromAClickedSubmenuRestoresFocusOnlyWhenKey() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let expectsKey = try fixture.sessionAllowsKeyWindow
        let presentation = fixture.host.presentation
        if !expectsKey { fixture.showOnlyBranchRows() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let panel = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertTrue(presentation.hasKeyboard(.advanced))
        XCTAssertFalse(presentation.showsFocusRing)
        let generation = presentation.focusGeneration

        fixture.host.handleEscape()

        XCTAssertTrue(submenu.isHidden)
        XCTAssertNil(presentation.expandedPage)
        XCTAssertEqual(presentation.showsFocusRing, expectsKey)
        XCTAssertEqual(panel.isKeyWindow, expectsKey)
        XCTAssertEqual(presentation.rootFocusRequest, expectsKey ? .advanced : nil)
        XCTAssertEqual(presentation.focusGeneration, expectsKey ? generation &+ 1 : generation)
        XCTAssertTrue(fixture.keyboardIsIn(try XCTUnwrap(fixture.host.rootScrollView)))
        if !expectsKey {
            for _ in 0 ... fixture.leadingRowCount {
                try fixture.pressDownArrow(in: panel)
            }
            XCTAssertTrue(presentation.showsFocusRing)
        }
        try fixture.pressArrow(NSRightArrowFunctionKey, keyCode: UInt16(kVK_RightArrow), in: panel)

        XCTAssertEqual(presentation.expandedPage, .advanced)
        XCTAssertTrue(fixture.keyboardIsIn(submenu))
        print("Status menu reentry after Escape, session allows key window=\(expectsKey)")
    }

    func testEscapeClosesChildFirstWithoutReclaimingLostKeyFocus() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let panel = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
        panel.resignKey()
        let focusGeneration = fixture.host.presentation.focusGeneration

        fixture.host.handleEscape()

        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(submenu.isHidden)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertEqual(fixture.host.presentation.focusGeneration, focusGeneration)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        fixture.host.handleEscape()

        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertTrue(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
    }

    func testActionRunsAfterTheMenuAndFocusProtectionAreDismissed() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let panel = try XCTUnwrap(fixture.host.panel)
        let completed = expectation(description: "action ran after group dismissal")
        let dismiss = StatusMenuDismissAction(dismiss: { fixture.host.dismiss() })

        dismiss {
            XCTAssertFalse(fixture.host.isVisible)
            XCTAssertFalse(panel.isVisible)
            XCTAssertTrue(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
            completed.fulfill()
        }

        await fulfillment(of: [completed], timeout: failureBound)
    }

    private func makeFixture() -> StatusMenuPanelFixture {
        StatusMenuPanelFixture()
    }
}

@MainActor
private final class StatusMenuPanelFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("OmniWMStatusPanelTests-\(UUID())")
    let sleeper = ManualSleeper()
    let controller: WMController
    let model: StatusMenuModel
    let host: StatusMenuHost

    init() {
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        controller = WMController(
            settings: settings,
            clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics")
        )
        model = StatusMenuModel(settings: settings, controller: controller)
        host = StatusMenuHost(model: model, controller: controller) { [sleeper] in
            try await sleeper.sleep(for: $0)
        }
    }

    func show(visibleFrame: CGRect? = nil) {
        let frame = visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        host.show(attachment: PopupAttachment(anchor: CGPoint(x: frame.maxX - 160, y: frame.maxY)), visibleFrame: frame)
    }

    var sessionAllowsKeyWindow: Bool {
        get throws { try !XCTUnwrap(LockScreenObserver.currentSessionScreenIsLocked()) }
    }

    func pressDownArrow(in panel: NSPanel) throws {
        try pressArrow(NSDownArrowFunctionKey, keyCode: UInt16(kVK_DownArrow), in: panel)
    }

    func pressArrow(_ functionKey: Int, keyCode: UInt16, in panel: NSPanel) throws {
        let arrow = String(Character(try XCTUnwrap(UnicodeScalar(functionKey))))
        try pressKey(keyCode, characters: arrow, modifiers: [.function, .numericPad], in: panel)
    }

    func flush() {
        host.rootScrollView?.documentView?.layoutSubtreeIfNeeded()
        host.submenuScrollView?.documentView?.layoutSubtreeIfNeeded()
    }

    static let footerRowsLeftByShowOnlyBranchRows = ["Quit OmniWM"]

    func showOnlyBranchRows() {
        model.settings.statusMenu.showControls = false
        for item: StatusMenuItem in [
            .hiddenIcons,
            .settings,
            .appRules,
            .openShellFolder,
            .community,
            .checkForUpdates,
            .sponsors,
            .relaunch
        ] {
            model.settings.statusMenu.setMenuItem(item, isVisible: false)
        }
    }

    var leadingRowCount: Int {
        [model.isSecureInputIndicated, model.leaveKeyboardModeTitle != nil, !model.diagnosticsIssues.isEmpty]
            .count { $0 }
    }

    var trailingRowCount: Int {
        StatusMenuPanelFixture.footerRowsLeftByShowOnlyBranchRows.count
    }

    func keyboardIsIn(_ level: NSView) -> Bool {
        (host.panel?.firstResponder as? NSView)?.isDescendant(of: level) == true
    }

    func pressKey(
        _ keyCode: UInt16,
        characters: String,
        modifiers: NSEvent.ModifierFlags = [],
        in panel: NSPanel
    ) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: keyCode
        ))
        panel.sendEvent(event)
    }

    func elapseHoverDwell() async throws {
        let dwell = try XCTUnwrap(host.hoverTask)
        await sleeper.waitForPendingSleeps(1)
        sleeper.resumeNext()
        await dwell.value
    }

    @discardableResult
    func seedSubmenuRows() -> [StatusMenuPage: CGRect] {
        guard let scrollView = host.rootScrollView,
              let document = scrollView.documentView
        else { return [:] }
        let top = document.isFlipped
            ? scrollView.contentView.bounds.minY
            : document.bounds.height - scrollView.contentView.bounds.maxY
        var rows: [StatusMenuPage: CGRect] = [:]
        for (index, page) in [StatusMenuPage.advanced, .diagnostics, .help].enumerated() {
            let frame = CGRect(x: 0, y: top + 100 + CGFloat(index) * 30, width: 280, height: 30)
            rows[page] = frame
            host.updateSubmenuRowFrame(page, frame: frame)
        }
        return rows
    }

    func cleanup() {
        host.dismiss()
        controller.focusPolicyEngine.endLease(owner: .nativeMenu)
        try? FileManager.default.removeItem(at: root)
    }
}

#if OMNIWM_LIVE_CHECKS
    extension StatusMenuPanelTests {
        func testKeyStatusMenuPanelsHaveTransparentGlassCorners() async throws {
            guard CGPreflightScreenCaptureAccess() else {
                throw MissingTestPrerequisite("Screen Recording permission is required")
            }
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else {
                throw MissingTestPrerequisite("The status menu needs to use its glass background")
            }

            let app = NSApplication.shared
            let previousActivationPolicy = app.activationPolicy()
            let previousAppearance = app.appearance
            XCTAssertTrue(app.setActivationPolicy(.accessory))
            if !app.isRunning { app.finishLaunching() }
            let fixture = makeFixture()
            defer {
                fixture.cleanup()
                app.appearance = previousAppearance
                _ = app.setActivationPolicy(previousActivationPolicy)
            }

            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                app.appearance = NSAppearance(named: appearance)
                fixture.show()
                let panel = try XCTUnwrap(fixture.host.panel)
                let root = try XCTUnwrap(fixture.host.rootScrollView)
                try await assertTransparentGlassCorners(panel, levels: [root], label: "\(appearance.rawValue)-root")

                fixture.seedSubmenuRows()
                fixture.host.openSubmenu(.advanced, enterKeyboard: true)
                let submenu = try XCTUnwrap(fixture.host.submenuScrollView)
                try await assertTransparentGlassCorners(
                    panel, levels: [root, submenu], label: "\(appearance.rawValue)-submenu"
                )
                fixture.host.dismiss()
            }
        }

        private func assertTransparentGlassCorners(
            _ panel: NSPanel,
            levels: [NSView],
            label: String
        ) async throws {
            XCTAssertTrue(panel.isKeyWindow, label)
            await withCheckedContinuation { continuation in
                CATransaction.begin()
                CATransaction.setCompletionBlock { continuation.resume() }
                panel.contentView?.layoutSubtreeIfNeeded()
                panel.display()
                CATransaction.commit()
                CATransaction.flush()
            }

            let content = try await SCShareableContent.currentProcess
            let window = try XCTUnwrap(content.windows.first { Int($0.windowID) == panel.windowNumber })
            let capture = SCStreamConfiguration()
            let scale = panel.backingScaleFactor
            capture.width = Int((panel.frame.width * scale).rounded())
            capture.height = Int((panel.frame.height * scale).rounded())
            capture.showsCursor = false
            capture.ignoreShadowsSingleWindow = true
            capture.shouldBeOpaque = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: capture
            )
            XCTAssertTrue(panel.isKeyWindow, label)
            let bitmap = NSBitmapImageRep(cgImage: image)
            if let path = ProcessInfo.processInfo.environment["OMNIWM_STATUS_MENU_SNAPSHOTS"] {
                let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("\(label).png")
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: url)
            }
            let inset = Int(scale.rounded(.up))
            for level in levels {
                let frame = level.frame
                let minX = Int((frame.minX * scale).rounded())
                let maxX = Int((frame.maxX * scale).rounded()) - 1
                let minY = bitmap.pixelsHigh - Int((frame.maxY * scale).rounded())
                let maxY = bitmap.pixelsHigh - Int((frame.minY * scale).rounded()) - 1
                let center = try XCTUnwrap(bitmap.colorAt(x: (minX + maxX) / 2, y: (minY + maxY) / 2))
                XCTAssertGreaterThan(center.alphaComponent, 0, label)
                for x in [minX + inset, maxX - inset] {
                    for y in [minY + inset, maxY - inset] {
                        let corner = try XCTUnwrap(bitmap.colorAt(x: x, y: y))
                        XCTAssertEqual(corner.alphaComponent, 0, "\(label) at \(x),\(y)")
                    }
                }
            }
        }
    }
#endif
