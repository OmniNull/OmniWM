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
        let scrollView = try XCTUnwrap(panel.contentView as? NSScrollView)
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

    func testRootAndSubmenuHaveNoWindowShadow() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)

        XCTAssertFalse(try XCTUnwrap(fixture.host.panel).hasShadow)
        XCTAssertFalse(try XCTUnwrap(fixture.host.submenuPanel).hasShadow)
    }

    func testBothPanelsSurviveKeyLossAndDismissalReleasesOnlyTheirLease() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.controller.focusPolicyEngine.beginLease(owner: .nativeMenu, reason: "menu_anywhere", duration: nil)
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let root = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)

        for panel in [root, submenu] {
            XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
            XCTAssertEqual(panel.level, .popUpMenu)
            XCTAssertFalse(panel.hidesOnDeactivate)
            XCTAssertTrue(panel.canBecomeKey)
            XCTAssertFalse(panel.canBecomeMain)
            XCTAssertGreaterThan(panel.frame.height, 40)
            XCTAssertTrue(fixture.controller.ownedWindowRegistry.contains(windowNumber: panel.windowNumber))
            XCTAssertFalse(fixture.controller.ownedWindowRegistry.isCaptureEligible(windowNumber: panel.windowNumber))
            panel.resignKey()
        }
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)

        XCTAssertTrue(fixture.host.isVisible)
        XCTAssertTrue(root.isVisible)
        XCTAssertTrue(submenu.isVisible)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
        fixture.host.dismiss()
        fixture.host.dismiss()

        for panel in [root, submenu] {
            XCTAssertFalse(panel.isVisible)
            XCTAssertFalse(fixture.controller.ownedWindowRegistry.contains(windowNumber: panel.windowNumber))
        }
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
        let root = try XCTUnwrap(fixture.host.panel)
        let scrollView = try XCTUnwrap(root.contentView as? NSScrollView)
        let document = try XCTUnwrap(scrollView.documentView)
        XCTAssertGreaterThan(document.frame.height, scrollView.contentSize.height)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: 40))
        fixture.seedSubmenuRows()
        let rootFrame = root.frame
        let scrollOrigin = scrollView.contentView.bounds.origin
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)

        for page: StatusMenuPage in [.diagnostics, .help, .advanced] {
            fixture.host.openSubmenu(page, enterKeyboard: false)
            XCTAssertTrue(fixture.host.panel === root)
            XCTAssertTrue(fixture.host.submenuPanel === submenu)
            XCTAssertTrue(scrollView.documentView === document)
            XCTAssertEqual(root.frame, rootFrame)
            XCTAssertEqual(scrollView.contentView.bounds.origin, scrollOrigin)
            XCTAssertEqual(fixture.host.presentation.expandedPage, page)
            XCTAssertTrue(root.isVisible)
            XCTAssertTrue(submenu.isVisible)
        }
        fixture.host.closeSubmenu(returnKeyboard: false)

        XCTAssertTrue(root.isVisible)
        XCTAssertFalse(submenu.isVisible)
        XCTAssertEqual(root.frame, rootFrame)
        XCTAssertEqual(scrollView.contentView.bounds.origin, scrollOrigin)
        XCTAssertTrue(fixture.controller.ownedWindowRegistry.contains(windowNumber: root.windowNumber))
        XCTAssertFalse(fixture.controller.ownedWindowRegistry.contains(windowNumber: submenu.windowNumber))
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
        fixture.host.dismiss()
        fixture.show()

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertTrue(fixture.host.panel === root)
        XCTAssertFalse(submenu.isVisible)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 3)
    }

    func testRootScrollClosesSubmenuAndKeepsRootOpen() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show(visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 400))
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let root = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        let scrollView = try XCTUnwrap(root.contentView as? NSScrollView)
        let origin = scrollView.contentView.bounds.origin

        scrollView.contentView.scroll(to: CGPoint(x: origin.x, y: origin.y == 0 ? 40 : 0))
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scrollView.contentView)

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertFalse(submenu.isVisible)
        XCTAssertTrue(root.isVisible)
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
        XCTAssertNotEqual(fixture.host.submenuPanel?.isVisible, true)
        fixture.host.hoverSubmenu(.help, hovered: true)
        let dismissedDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(fixture.sleeper.pendingCount, 1)
        fixture.host.dismiss()
        await dismissedDwell.value

        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertNotEqual(fixture.host.submenuPanel?.isVisible, true)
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
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        fixture.host.hoverSubmenu(.help, hovered: true)
        try await fixture.elapseHoverDwell()

        XCTAssertEqual(fixture.host.presentation.expandedPage, .help)
        XCTAssertTrue(fixture.host.submenuPanel === submenu)
        fixture.host.hoverSubmenu(nil, hovered: true)
        try await fixture.elapseHoverDwell()

        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertFalse(submenu.isVisible)
        XCTAssertTrue(fixture.host.isVisible)
        XCTAssertEqual(fixture.model.menuPresentationGeneration, 1)
    }

    func testSupersededHoverCannotOpenAfterItsDwellElapses() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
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
        XCTAssertFalse(submenu.isVisible)
        XCTAssertTrue(fixture.host.isVisible)
    }

    func testEnteringSubmenuCancelsPendingHoverClose() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        fixture.host.hoverSubmenu(nil, hovered: true)
        let closeDwell = try XCTUnwrap(fixture.host.hoverTask)
        await fixture.sleeper.waitForPendingSleeps(1)

        XCTAssertEqual(fixture.sleeper.pendingCount, 1)
        fixture.host.submenuEntered()
        await closeDwell.value

        XCTAssertEqual(fixture.sleeper.pendingCount, 0)
        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
        XCTAssertTrue(submenu.isVisible)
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
        fixture.host.submenuEntered()
        await crossedDwell.value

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
        fixture.show()
        let root = try XCTUnwrap(fixture.host.panel)
        XCTAssertTrue(root.isKeyWindow)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        try fixture.pressDownArrow(in: root)

        XCTAssertTrue(fixture.host.presentation.showsFocusRing)
    }

    func testPointerFocusSwitchesBetweenVisibleMenuPanels() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let root = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        XCTAssertTrue(root.isKeyWindow)
        XCTAssertFalse(submenu.isKeyWindow)

        let presentation = fixture.host.presentation
        try fixture.pressDownArrow(in: root)
        XCTAssertTrue(presentation.showsFocusRing)
        fixture.host.focusHoveredPanel(.help)
        XCTAssertTrue(root.isKeyWindow)
        XCTAssertFalse(submenu.isKeyWindow)
        XCTAssertTrue(presentation.showsFocusRing)

        for (page, window) in [(StatusMenuPage.root, root), (.advanced, submenu)] {
            fixture.host.focusHoveredPanel(page)
            XCTAssertTrue(window.isKeyWindow)
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: false,
                isHovered: true
            ), .highlight)

            try fixture.pressDownArrow(in: window)
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: true,
                isHovered: true
            ), .focusRing)
            XCTAssertEqual(StatusMenuRowCue(
                showsFocusRing: presentation.showsFocusRing,
                isFocused: false,
                isHovered: true
            ), .none)
        }

        fixture.host.focusHoveredPanel(.root)
        XCTAssertTrue(root.isKeyWindow)
        XCTAssertFalse(submenu.isKeyWindow)
        XCTAssertTrue(submenu.isVisible)
        let frontToBack = try XCTUnwrap(NSWindow.windowNumbers(options: []))
        let submenuRank = try XCTUnwrap(frontToBack.firstIndex(of: NSNumber(value: submenu.windowNumber)))
        let rootRank = try XCTUnwrap(frontToBack.firstIndex(of: NSNumber(value: root.windowNumber)))
        XCTAssertLessThan(submenuRank, rootRank)
        XCTAssertEqual(fixture.host.presentation.expandedPage, .advanced)
    }

    func testAnExpandedBranchDrawsOnlyOneCue() {
        let presentation = StatusMenuPresentation()
        let expandedPage = StatusMenuPage.advanced
        presentation.highlightedBranch = expandedPage
        presentation.noteKeyboardUse()

        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: true,
            isHovered: false,
            isBranchHighlighted: presentation.showsBranchHighlight(expandedPage)
        ), .focusRing)
        XCTAssertEqual(StatusMenuRowCue(
            showsFocusRing: presentation.showsFocusRing,
            isFocused: false,
            isHovered: false,
            isBranchHighlighted: presentation.showsBranchHighlight(expandedPage)
        ), .highlight)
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
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        try fixture.pressDownArrow(in: submenu)
        fixture.host.focusHoveredPanel(.advanced)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        try fixture.pressDownArrow(in: submenu)
        XCTAssertTrue(fixture.host.presentation.showsFocusRing)

        try fixture.pressKey(UInt16(kVK_Return), characters: "\r", in: submenu)

        await fulfillment(of: [activated], timeout: failureBound)
    }

    func testEscapeFromAClickedSubmenuShowsTheFocusRing() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        let presentation = fixture.host.presentation
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        XCTAssertTrue(submenu.isKeyWindow)
        XCTAssertFalse(presentation.showsFocusRing)

        fixture.host.handleEscape()

        XCTAssertFalse(submenu.isVisible)
        XCTAssertNil(presentation.expandedPage)
        XCTAssertTrue(presentation.showsFocusRing)
    }

    func testEscapeClosesChildFirstWithoutReclaimingLostKeyFocus() throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: true)
        let root = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        root.resignKey()
        submenu.resignKey()
        let focusGeneration = fixture.host.presentation.rootFocusGeneration

        fixture.host.handleEscape()

        XCTAssertTrue(root.isVisible)
        XCTAssertFalse(submenu.isVisible)
        XCTAssertNil(fixture.host.presentation.expandedPage)
        XCTAssertEqual(fixture.host.presentation.rootFocusGeneration, focusGeneration)
        XCTAssertFalse(fixture.host.presentation.showsFocusRing)
        XCTAssertFalse(root.isKeyWindow)
        XCTAssertFalse(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
        fixture.host.handleEscape()

        XCTAssertFalse(root.isVisible)
        XCTAssertFalse(fixture.host.isVisible)
        XCTAssertTrue(fixture.controller.focusPolicyEngine.evaluate(.managedFocusRecovery).allowsFocusChange)
    }

    func testActionRunsAfterBothPanelsAndFocusProtectionAreDismissed() async throws {
        let fixture = makeFixture()
        defer { fixture.cleanup() }
        fixture.show()
        fixture.seedSubmenuRows()
        fixture.host.openSubmenu(.advanced, enterKeyboard: false)
        let root = try XCTUnwrap(fixture.host.panel)
        let submenu = try XCTUnwrap(fixture.host.submenuPanel)
        let completed = expectation(description: "action ran after group dismissal")
        let dismiss = StatusMenuDismissAction(dismiss: { fixture.host.dismiss() })

        dismiss {
            XCTAssertFalse(fixture.host.isVisible)
            XCTAssertFalse(root.isVisible)
            XCTAssertFalse(submenu.isVisible)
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

    func pressDownArrow(in panel: NSPanel) throws {
        let downArrow = String(Character(try XCTUnwrap(UnicodeScalar(NSDownArrowFunctionKey))))
        try pressKey(UInt16(kVK_DownArrow), characters: downArrow, modifiers: [.function, .numericPad], in: panel)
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

    func seedSubmenuRows() {
        guard let scrollView = host.panel?.contentView as? NSScrollView,
              let document = scrollView.documentView
        else { return }
        let top = document.isFlipped
            ? scrollView.contentView.bounds.minY
            : document.bounds.height - scrollView.contentView.bounds.maxY
        for (index, page) in [StatusMenuPage.advanced, .diagnostics, .help].enumerated() {
            host.updateSubmenuRowFrame(
                page,
                frame: CGRect(x: 0, y: top + 100 + CGFloat(index) * 30, width: 280, height: 30)
            )
        }
    }

    func cleanup() {
        host.dismiss()
        controller.focusPolicyEngine.endLease(owner: .nativeMenu)
        try? FileManager.default.removeItem(at: root)
    }
}

#if OMNIWM_LIVE_CHECKS
    extension StatusMenuPanelTests {
        func testStatusMenuBackgroundStaysStableAcrossKeyPanelChanges() async throws {
            guard CGPreflightScreenCaptureAccess() else {
                throw MissingTestPrerequisite("Screen Recording permission is required")
            }
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else {
                throw MissingTestPrerequisite("The status menu needs to use its translucent background")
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
                let root = try XCTUnwrap(fixture.host.panel)
                fixture.seedSubmenuRows()
                fixture.host.openSubmenu(.advanced, enterKeyboard: false)
                let submenu = try XCTUnwrap(fixture.host.submenuPanel)
                XCTAssertTrue(root.isKeyWindow)
                XCTAssertFalse(submenu.isKeyWindow)
                let rootKey = try await captureMenuPanel(root, label: "\(appearance.rawValue)-root-key")
                let submenuInactive = try await captureMenuPanel(
                    submenu,
                    label: "\(appearance.rawValue)-submenu-inactive"
                )

                fixture.host.focusHoveredPanel(.advanced)
                XCTAssertFalse(root.isKeyWindow)
                XCTAssertTrue(submenu.isKeyWindow)
                let rootInactive = try await captureMenuPanel(root, label: "\(appearance.rawValue)-root-inactive")
                let submenuKey = try await captureMenuPanel(submenu, label: "\(appearance.rawValue)-submenu-key")

                try assertStableBackground(rootKey, rootInactive, label: "\(appearance.rawValue)-root")
                try assertStableBackground(submenuInactive, submenuKey, label: "\(appearance.rawValue)-submenu")
                fixture.host.dismiss()
            }
        }

        private func captureMenuPanel(_ panel: NSPanel, label: String) async throws -> NSBitmapImageRep {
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
            let bitmap = NSBitmapImageRep(cgImage: image)
            if let path = ProcessInfo.processInfo.environment["OMNIWM_STATUS_MENU_SNAPSHOTS"] {
                let url = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("\(label).png")
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: url)
            }
            let inset = Int(scale.rounded(.up))
            let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            XCTAssertGreaterThan(center.alphaComponent, 0, label)
            for x in [inset, bitmap.pixelsWide - inset - 1] {
                for y in [inset, bitmap.pixelsHigh - inset - 1] {
                    let corner = try XCTUnwrap(bitmap.colorAt(x: x, y: y))
                    XCTAssertEqual(corner.alphaComponent, 0, "\(label) at \(x),\(y)")
                }
            }
            return bitmap
        }

        private func assertStableBackground(
            _ first: NSBitmapImageRep, _ second: NSBitmapImageRep, label: String
        ) throws {
            XCTAssertEqual(first.pixelsWide, second.pixelsWide, label)
            XCTAssertEqual(first.pixelsHigh, second.pixelsHigh, label)
            for x in [first.pixelsWide / 16, first.pixelsWide * 15 / 16] {
                for y in [first.pixelsHigh / 5, first.pixelsHigh * 4 / 5] {
                    let before = try XCTUnwrap(first.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    let after = try XCTUnwrap(second.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    let location = "\(label) at \(x),\(y)"
                    XCTAssertEqual(before.redComponent, after.redComponent, accuracy: 2.0 / 255, location)
                    XCTAssertEqual(before.greenComponent, after.greenComponent, accuracy: 2.0 / 255, location)
                    XCTAssertEqual(before.blueComponent, after.blueComponent, accuracy: 2.0 / 255, location)
                    XCTAssertEqual(before.alphaComponent, after.alphaComponent, accuracy: 2.0 / 255, location)
                }
            }
        }
    }
#endif
