// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ScratchpadRevealTests: XCTestCase {
    func testAssignParksEachWindowAndSlotHoldsThemAll() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_001, windowId: 971_101, to: fixture)
        let second = addFloatingWindow(pid: 971_002, windowId: 971_102, to: fixture)

        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 1, in: fixture), .executed)

        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadMembers(in: 1), [first, second])
        for token in [first, second] {
            XCTAssertEqual(
                fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
                true
            )
        }
    }

    func testAssigningAMemberToItsOwnSlotReturnsItToTheLayout() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_011, windowId: 971_111, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        fixture.controller.workspaceManager.setHiddenState(nil, for: token)

        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)

        XCTAssertNil(fixture.controller.workspaceManager.scratchpadIndex(for: token))
        XCTAssertTrue(fixture.controller.workspaceManager.scratchpadMembers(in: 1).isEmpty)
    }

    func testUnassigningAVisibleMemberReturnsItToTheLayout() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_014, windowId: 971_114, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        XCTAssertEqual(fixture.controller.unassignScratchpadWindows([token], on: fixture.monitor.id), .executed)

        XCTAssertNil(fixture.controller.workspaceManager.scratchpadIndex(for: token))
        XCTAssertEqual(fixture.controller.workspaceManager.manualLayoutOverride(for: token), .forceTile)
    }

    func testUnassigningAHiddenMemberRevealsItBeforeReleasingIt() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_015, windowId: 971_115, to: fixture)
        XCTAssertEqual(assign(token, to: 2, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)

        XCTAssertEqual(fixture.controller.unassignScratchpadWindows([token], on: fixture.monitor.id), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadIndex(for: token), 2)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())

        try completeReveal(token, in: fixture)

        XCTAssertNil(fixture.controller.workspaceManager.scratchpadIndex(for: token))
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        XCTAssertEqual(fixture.controller.workspaceManager.manualLayoutOverride(for: token), .forceTile)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: token), fixture.workspaceId)
    }

    func testFullRescanConfirmsScratchpadUnassignInAppKitCoordinates() throws {
        let monitor = try XCTUnwrap(Monitor.current().first(where: \.isMain))
        let fixture = try makeFixture(monitor: monitor)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        defer { refresh.resetState() }
        let token = addFloatingWindow(pid: 971_023, windowId: 971_123, to: fixture)
        XCTAssertEqual(assign(token, to: 2, in: fixture), .executed)
        XCTAssertEqual(controller.unassignScratchpadWindows([token], on: monitor.id), .executed)
        XCTAssertNotNil(refresh.pendingRevealTransactionId(forWindowId: token.windowId))

        let display = monitor.frame
        let frame = CGRect(
            x: display.minX + display.width / 4, y: display.minY + display.height / 8,
            width: display.width / 4, height: display.height / 4
        )
        let windowServerFrame = ScreenCoordinateSpace.toWindowServer(rect: frame)
        let appKitFrame = ScreenCoordinateSpace.toAppKit(rect: windowServerFrame)
        XCTAssertNotEqual(windowServerFrame, appKitFrame)
        let entry = try XCTUnwrap(manager.entry(for: token))
        var seenKeys: Set<WindowToken> = []
        refresh.preserveScratchpadHiddenWindowsDuringFullRescan(
            [entry],
            windowServerInfoByWindowId: [
                token.windowId: WindowServerInfo(
                    id: UInt32(token.windowId), pid: token.pid, level: 0, frame: windowServerFrame
                )
            ],
            seenKeys: &seenKeys
        )

        XCTAssertEqual(seenKeys, [token])
        XCTAssertNil(manager.scratchpadIndex(for: token))
        XCTAssertNil(manager.hiddenState(for: token))
        XCTAssertEqual(controller.axManager.lastAppliedFrame(for: token.windowId), appKitFrame)
    }

    func testUnassignAllReleasesEveryHiddenMember() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_017, windowId: 971_117, to: fixture)
        let second = addFloatingWindow(pid: 971_018, windowId: 971_118, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        }

        XCTAssertEqual(
            fixture.controller.unassignScratchpadWindows([first, second], on: fixture.monitor.id),
            .executed
        )
        try completeReveal(first, in: fixture)
        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadIndex(for: first), 4)
        try completeReveal(second, in: fixture)

        for token in [first, second] {
            XCTAssertNil(fixture.controller.workspaceManager.scratchpadIndex(for: token))
            XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
            XCTAssertEqual(fixture.controller.workspaceManager.manualLayoutOverride(for: token), .forceTile)
        }
    }

    func testScratchpadMenuOffersHideOnlyWhenTheToggleWouldHide() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_019, windowId: 971_119, to: fixture)
        XCTAssertEqual(assign(token, to: 5, in: fixture), .executed)
        let item = WorkspaceBarScratchpadItem(index: 5, label: nil, windows: [], isVisible: false)

        XCTAssertEqual(
            fixture.controller.workspaceBarScratchpadMenuTarget(for: item, barMonitorId: fixture.monitor.id)?.isVisible,
            false
        )
        XCTAssertEqual(fixture.controller.toggleScratchpad(5, on: fixture.monitor.id), .executed)
        try completeReveal(token, in: fixture)
        XCTAssertEqual(
            fixture.controller.workspaceBarScratchpadMenuTarget(for: item, barMonitorId: fixture.monitor.id)?.isVisible,
            true
        )
        XCTAssertTrue(fixture.controller.canUnassignScratchpadWindow(token))
    }

    private func enableScratchpadAutoHide(in fixture: Fixture) throws {
        var settings = SettingsExport.defaults()
        let source = Data(#"{"labels":{},"autoHide":true}"#.utf8)
        settings.scratchpads = try JSONDecoder().decode(SettingsExport.Scratchpads.self, from: source)
        fixture.controller.settings.applyExport(settings)
    }

    func testScratchpadAutoHideParksTheSlotAndKeepsNewFocus() throws {
        let fixture = try makeFixture()
        try enableScratchpadAutoHide(in: fixture)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let first = addFloatingWindow(pid: 971_201, windowId: 971_301, to: fixture)
        let second = addFloatingWindow(pid: 971_202, windowId: 971_302, to: fixture)
        let outside = addFloatingWindow(pid: 971_203, windowId: 971_303, to: fixture)
        let slot: ScratchpadIndex = 1
        for member in [first, second] {
            XCTAssertEqual(assign(member, to: slot, in: fixture), .executed)
        }
        XCTAssertEqual(controller.toggleScratchpad(slot), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture)
        try focusByUser(first, in: fixture)
        XCTAssertEqual(manager.revealedScratchpadIndex(), slot)
        fixture.focusRecorder.reset()

        controller.axEventHandler.noteMouseFocusIntent(token: outside)
        try focusByUser(outside, in: fixture)

        XCTAssertNil(manager.revealedScratchpadIndex())
        for member in [first, second] {
            XCTAssertEqual(manager.hiddenState(for: member)?.isScratchpad, true)
        }
        XCTAssertEqual(manager.nativeManagedFocusToken, outside)
        XCTAssertNil(manager.pendingFocusedToken)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
    }

    func testRequestForAHiddenWindowOpensItOnTheWorkspaceInUse() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_204, windowId: 971_304, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let otherWorkspaceId = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = manager.focusWorkspace(named: "2")
        let other = addTilingWindow(pid: 971_214, windowId: 971_314, to: fixture, workspaceId: otherWorkspaceId)
        startIntake(in: fixture)
        bringForward(other, in: fixture)

        bringForward(parked, in: fixture)

        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        XCTAssertEqual(manager.workspace(for: parked), otherWorkspaceId)
        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitor.id)?.id, otherWorkspaceId)
        try completeReveal(parked, in: fixture)
        XCTAssertNil(manager.hiddenState(for: parked))
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds.last, UInt32(parked.windowId))
    }

    func testRequestInsideTheFrontAppOpensItsHiddenWindow() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_205, windowId: 971_305, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let sibling = addTilingWindow(pid: parked.pid, windowId: 971_315, to: fixture)
        startIntake(in: fixture)
        bringForward(sibling, in: fixture)

        changeFocusedWindow(to: parked, in: fixture)

        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
    }

    func testRequestOpensAHiddenWindowWhileAFloatingWindowHasFocus() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let parked = addFloatingWindow(pid: 971_209, windowId: 971_309, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let tiled = addTilingWindow(pid: 971_219, windowId: 971_319, to: fixture)
        let floating = addFloatingWindow(pid: 971_229, windowId: 971_329, to: fixture)
        startIntake(in: fixture)
        bringForward(tiled, in: fixture)
        bringForward(floating, in: fixture)

        bringForward(parked, in: fixture)
        let check = try XCTUnwrap(controller.intentLedger.openAppTerminationFocusRecovery()?.intent)
        controller.deadlineWheel.cancel(intentId: check.id)
        controller.axEventHandler.handleIntentExpired(check.id)
        drainIntake(in: fixture)

        XCTAssertEqual(controller.workspaceManager.revealedScratchpadIndex(), 1)
    }

    func testTwoSignalsForOneRequestOpenTheWindowOnce() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_210, windowId: 971_310, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let other = addTilingWindow(pid: 971_220, windowId: 971_320, to: fixture)
        startIntake(in: fixture)
        bringForward(other, in: fixture)

        bringForward(parked, in: fixture)
        changeFocusedWindow(to: parked, in: fixture)
        try completeReveal(parked, in: fixture)

        XCTAssertNil(manager.hiddenState(for: parked))
        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(parked.windowId)])
    }

    func testRequestWhileItsSlotIsOpeningPutsThatWindowInFront() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let requested = addFloatingWindow(pid: 971_241, windowId: 971_341, to: fixture)
        let usedLast = addFloatingWindow(pid: 971_242, windowId: 971_342, to: fixture)
        for token in [requested, usedLast] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        let other = addTilingWindow(pid: 971_243, windowId: 971_343, to: fixture)
        startIntake(in: fixture)
        bringForward(other, in: fixture)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)

        bringForward(requested, in: fixture)
        try completeReveal(requested, in: fixture, completeFronting: false)
        try completeReveal(usedLast, in: fixture)

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds.last, UInt32(requested.windowId))
    }

    func testAppThatEndsAfterClosingItsLastWindowLeavesTheSlotHidden() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_244, windowId: 971_344, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let closed = addTilingWindow(pid: 971_245, windowId: 971_345, to: fixture)
        startIntake(in: fixture)
        bringForward(closed, in: fixture)
        XCTAssertNotNil(manager.removeWindow(pid: closed.pid, windowId: closed.windowId))
        fixture.focusRecorder.endedPIDs = [closed.pid]

        bringForward(parked, in: fixture)

        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertEqual(manager.hiddenState(for: parked)?.isScratchpad, true)
    }

    func testHiddenWindowThatMacOSPickedStaysHiddenAndHandsFocusBack() throws {
        for (offset, ended) in [false, true].enumerated() {
            let fixture = try makeFixture()
            let manager = fixture.controller.workspaceManager
            let parked = addFloatingWindow(pid: pid_t(971_230 + offset), windowId: 971_330 + offset, to: fixture)
            XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
            let otherWorkspaceId = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
            _ = manager.focusWorkspace(named: "2")
            let visible = addTilingWindow(
                pid: pid_t(971_240 + offset), windowId: 971_340 + offset, to: fixture, workspaceId: otherWorkspaceId
            )
            let leaving = addTilingWindow(
                pid: pid_t(971_250 + offset), windowId: 971_350 + offset, to: fixture, workspaceId: otherWorkspaceId
            )
            let alsoLeaving = addTilingWindow(
                pid: leaving.pid, windowId: 971_360 + offset, to: fixture, workspaceId: otherWorkspaceId
            )
            startIntake(in: fixture)
            if ended { bringForward(visible, in: fixture) }
            bringForward(alsoLeaving, in: fixture)
            if !ended { bringForward(visible, in: fixture) }
            bringForward(leaving, in: fixture)
            fixture.focusRecorder.offScreenWindowIds = [leaving.windowId]
            fixture.focusRecorder.endedPIDs = ended ? [leaving.pid] : []

            for isRepeated in [false, true] {
                bringForward(parked, in: fixture)
                verifyQuitApp(in: fixture)

                XCTAssertNil(manager.revealedScratchpadIndex())
                XCTAssertEqual(manager.hiddenState(for: parked)?.isScratchpad, true)
                XCTAssertEqual(manager.activeWorkspace(on: fixture.monitor.id)?.id, otherWorkspaceId)
                XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, visible)
                let keepsOpenRequest = ended && isRepeated
                XCTAssertEqual(
                    fixture.focusRecorder.focusedWindowIds, keepsOpenRequest ? [] : [UInt32(visible.windowId)]
                )
            }
        }
    }

    func testHiddenWindowGivesUpTheKeyboardWhenNothingElseIsVisible() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_212, windowId: 971_312, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let leaving = addTilingWindow(pid: 971_222, windowId: 971_322, to: fixture)
        let alsoLeaving = addTilingWindow(pid: leaving.pid, windowId: 971_332, to: fixture)
        startIntake(in: fixture)
        bringForward(alsoLeaving, in: fixture)
        bringForward(leaving, in: fixture)
        fixture.focusRecorder.offScreenWindowIds = [leaving.windowId, alsoLeaving.windowId]
        fixture.focusRecorder.endedPIDs = [leaving.pid]
        fixture.focusRecorder.omniWMActivations = 0

        bringForward(parked, in: fixture)

        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 1)
        XCTAssertEqual(manager.nativeFocusOwner, .none)
    }

    func testClosedPanelOfTheAppLeavesItsHiddenWindowClosed() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_217, windowId: 971_318, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let panelWindowId = 971_328
        startIntake(in: fixture)
        fixture.controller.axEventHandler.noteNativeActivation(pid: parked.pid)
        manager.recordExternalFocus(pid: parked.pid, windowId: panelWindowId)
        fixture.focusRecorder.offScreenWindowIds = [panelWindowId]
        fixture.focusRecorder.omniWMActivations = 0

        changeFocusedWindow(to: parked, in: fixture)

        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 1)
    }

    func testHidingTheOnlyVisibleSlotMovesTheKeyboardToOmniWM() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let token = addFloatingWindow(pid: 971_213, windowId: 971_313, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)
        fixture.focusRecorder.omniWMActivations = 0

        XCTAssertEqual(controller.toggleScratchpad(1), .executed)

        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 1)
    }

    func testHidingTheOnlyWindowOnAssignmentMovesTheKeyboardToOmniWM() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_218, windowId: 971_319, to: fixture)

        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)

        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 1)
    }

    func testHidingASlotLeavesTheKeyboardWithAnotherAppsWindow() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let token = addFloatingWindow(pid: 971_215, windowId: 971_316, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)
        controller.workspaceManager.recordExternalFocus(pid: 971_225, windowId: 971_326)
        fixture.focusRecorder.omniWMActivations = 0

        controller.parkRevealedScratchpad(controller.scratchpadEntries(in: 1), on: fixture.monitor)

        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 0)
    }

    func testWindowThatCannotBeHiddenKeepsTheKeyboard() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let token = addFloatingWindow(pid: 971_251, windowId: 971_351, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)
        controller.axManager.invalidateAppliedFrame(for: token.windowId)
        controller.layoutRefreshController.fastFrameProvider = { _, _ in nil }
        fixture.focusRecorder.omniWMActivations = 0
        fixture.focusRecorder.reset()

        XCTAssertEqual(controller.toggleScratchpad(1), .executed)

        XCTAssertNil(controller.workspaceManager.hiddenState(for: token))
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertEqual(controller.workspaceManager.nativeManagedFocusToken, token)
        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 0)
    }

    func testSwitchingSlotsNeverActivatesOmniWMInBetween() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let first = addFloatingWindow(pid: 971_216, windowId: 971_317, to: fixture)
        let second = addFloatingWindow(pid: 971_226, windowId: 971_327, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 2, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        fixture.focusRecorder.omniWMActivations = 0

        XCTAssertEqual(controller.toggleScratchpad(2), .executed)

        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 0)
        XCTAssertEqual(controller.workspaceManager.revealedScratchpadIndex(), 2)
    }

    func testQuitShortcutNeedsAnOmniWMWindowInFront() throws {
        let bootstrap = AppBootstrapState()
        var quits = 0
        bootstrap.quitFromShortcut { quits += 1 }
        XCTAssertEqual(quits, 1)

        bootstrap.controller = try makeFixture().controller
        bootstrap.quitFromShortcut { quits += 1 }

        XCTAssertEqual(quits, 1)
    }

    func testWindowHiddenAMomentAgoOpensAgainOnRequest() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let token = addFloatingWindow(pid: 971_246, windowId: 971_346, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        let other = addTilingWindow(pid: 971_247, windowId: 971_347, to: fixture)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)
        startIntake(in: fixture)
        bringForward(other, in: fixture)
        controller.parkRevealedScratchpad(controller.scratchpadEntries(in: 1), on: fixture.monitor)

        bringForward(token, in: fixture)

        XCTAssertEqual(controller.workspaceManager.revealedScratchpadIndex(), 1)
    }

    func testRequestedWindowThatCannotBeShownGivesTheKeyboardBack() throws {
        let fixture = try makeFixture()
        let parked = addFloatingWindow(pid: 971_248, windowId: 971_348, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let other = addTilingWindow(pid: 971_249, windowId: 971_349, to: fixture)
        startIntake(in: fixture)
        bringForward(other, in: fixture)
        bringForward(parked, in: fixture)

        try completeReveal(parked, in: fixture, failureReason: .contextUnavailable, completeFronting: false)

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(other.windowId)])
    }

    func testFailedRequestInsideTheFrontAppReturnsFocusToItsVisibleWindow() throws {
        let fixture = try makeFixture()
        let parked = addFloatingWindow(pid: 971_252, windowId: 971_352, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let sibling = addTilingWindow(pid: parked.pid, windowId: 971_353, to: fixture)
        startIntake(in: fixture)
        bringForward(sibling, in: fixture)
        changeFocusedWindow(to: parked, in: fixture)

        try completeReveal(parked, in: fixture, failureReason: .contextUnavailable, completeFronting: false)

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(sibling.windowId)])
    }

    func testFailedRequestLeavesNewerFocusAlone() throws {
        let fixture = try makeFixture()
        let parked = addFloatingWindow(pid: 971_254, windowId: 971_354, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let other = addTilingWindow(pid: 971_255, windowId: 971_355, to: fixture)
        let newer = addTilingWindow(pid: 971_256, windowId: 971_356, to: fixture)
        startIntake(in: fixture)
        bringForward(other, in: fixture)
        bringForward(parked, in: fixture)
        bringForward(newer, in: fixture)

        try completeReveal(parked, in: fixture, failureReason: .contextUnavailable, completeFronting: false)

        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, newer)
    }

    func testFailedShortcutRevealNeverActivatesOmniWM() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let token = addFloatingWindow(pid: 971_257, windowId: 971_357, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        controller.workspaceManager.clearNativeFocusOwner()
        fixture.focusRecorder.omniWMActivations = 0
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)

        try completeReveal(token, in: fixture, failureReason: .contextUnavailable, completeFronting: false)

        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 0)
    }

    func testHidingBeforeTheRequestedFocusArrivesDropsThatFocus() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let token = addFloatingWindow(pid: 971_258, windowId: 971_358, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        startIntake(in: fixture)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture, completeFronting: false)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, token)
        fixture.focusRecorder.omniWMActivations = 0

        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        fixture.focusRecorder.focusedTokenByPID[token.pid] = token
        XCTAssertTrue(controller.axEventHandler.handleAppActivation(
            pid: token.pid, source: .focusedWindowChanged, origin: .probe
        ))
        drainIntake(in: fixture)

        XCTAssertEqual(manager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(fixture.focusRecorder.omniWMActivations, 1)
        XCTAssertNotEqual(manager.nativeManagedFocusToken, token)
    }

    func testLateAnswerToOwnFocusRequestLeavesTheWindowHidden() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let parked = addFloatingWindow(pid: 971_211, windowId: 971_311, to: fixture)
        XCTAssertEqual(assign(parked, to: 1, in: fixture), .executed)
        let otherWorkspaceId = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = manager.focusWorkspace(named: "2")
        let other = addTilingWindow(pid: 971_221, windowId: 971_321, to: fixture, workspaceId: otherWorkspaceId)
        startIntake(in: fixture)
        bringForward(other, in: fixture)
        let request = controller.intentLedger.beginManagedRequest(token: parked, workspaceId: fixture.workspaceId)
        XCTAssertTrue(manager.beginManagedFocusRequest(
            parked, in: fixture.workspaceId, onMonitor: fixture.monitor.id, requestId: request.requestId
        ))

        changeFocusedWindow(to: parked, in: fixture)

        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitor.id)?.id, otherWorkspaceId)
    }

    func testEndedProcessCountsAsTerminated() throws {
        let isTerminated = WindowAdmissionTestSupport.controller().axEventHandler.applicationIsTerminatedProvider
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()

        XCTAssertTrue(isTerminated(process.processIdentifier))
        XCTAssertFalse(isTerminated(getpid()))
    }

    private func makeAutoHideFixture() throws -> (Fixture, WindowToken, WindowToken) {
        let fixture = try makeFixture()
        fixture.controller.settings.scratchpadAutoHide = true
        let member = addFloatingWindow(pid: 971_211, windowId: 971_311, to: fixture)
        let outside = addFloatingWindow(pid: 971_212, windowId: 971_312, to: fixture)
        XCTAssertEqual(assign(member, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(member, in: fixture)
        fixture.focusRecorder.reset()
        return (fixture, member, outside)
    }

    func testScratchpadAutoHideDistinguishesSelectionFromHoverAndScroll() throws {
        let scenarios: [(ManagedFocusOrigin, Bool)] = [
            (.pointerSelection, true), (.keyboardOrProgrammatic, true), (.primaryNavigation, true),
            (.pointerHover, false), (.focusFollowsMouse, false), (.viewportGesture, false)
        ]
        for (origin, hides) in scenarios {
            let (fixture, member, outside) = try makeAutoHideFixture()
            let controller = fixture.controller
            controller.setFocusFollowsMouse(true)
            controller.settings.focus.raiseOnMouseFocus = true
            _ = try XCTUnwrap(controller.focusWindow(outside, origin: origin))
            try confirmScratchpadFrontingStage(outside, source: .focusedWindowChanged, in: fixture)
            try focusByUser(outside, in: fixture)

            XCTAssertEqual(controller.workspaceManager.revealedScratchpadIndex(), hides ? nil : 1, "\(origin)")
            XCTAssertEqual(
                controller.workspaceManager.hiddenState(for: member)?.isScratchpad == true,
                hides,
                "\(origin)"
            )
            XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(outside.windowId)], "\(origin)")
        }
    }

    func testScratchpadAutoHideWaitsForConfirmedNonmodalWindow() throws {
        let (fixture, member, outside) = try makeAutoHideFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        controller.axEventHandler.handleManagedAppActivation(
            entry: try XCTUnwrap(manager.entry(for: outside)),
            isWorkspaceActive: true,
            appFullscreen: false,
            confirmRequest: false
        )
        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        manager.setSystemModalFocus(outside)
        try focusByUser(outside, in: fixture)
        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        manager.setSystemModalFocus(nil)
        try focusByUser(member, in: fixture)
        try focusByUser(outside, in: fixture)
        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertEqual(manager.hiddenState(for: member)?.isScratchpad, true)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
    }

    func testScratchpadAutoHideWhenAppActivationChangesWorkspace() throws {
        let (fixture, member, outside) = try makeAutoHideFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let destination = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        controller.reassignManagedWindow(outside, to: destination)
        fixture.focusRecorder.frontmostPID = outside.pid
        controller.axEventHandler.handleManagedAppActivation(
            entry: try XCTUnwrap(manager.entry(for: outside)),
            isWorkspaceActive: false,
            appFullscreen: false,
            source: .workspaceDidActivateApplication
        )

        XCTAssertEqual(manager.activeWorkspace(on: fixture.monitor.id)?.id, destination)
        XCTAssertEqual(manager.nativeManagedFocusToken, outside)
        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertEqual(manager.hiddenState(for: member)?.isScratchpad, true)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
    }

    func testScratchpadAutoHideKeepsSlotDuringDwindleRecovery() throws {
        let (fixture, member, _) = try makeAutoHideFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        controller.settings.workspaces.configurations = controller.settings.workspaces.configurations.map {
            $0.name == "1" ? $0.with(layoutType: .dwindle) : $0
        }
        manager.applySettings()
        controller.dwindleLayoutHandler.enableDwindleLayout()
        let engine = try XCTUnwrap(controller.dwindleEngine)
        let tile = addTilingWindow(pid: 971_213, windowId: 971_313, to: fixture)
        manager.withEngineMutationScope {
            _ = engine.addWindow(token: tile, to: fixture.workspaceId, activeWindowFrame: nil)
            _ = engine.calculateLayout(for: fixture.workspaceId, screen: fixture.monitor.visibleFrame)
        }
        XCTAssertEqual(manager.activeLayoutKind(for: fixture.workspaceId), .dwindle)
        XCTAssertEqual(manager.nativeManagedFocusToken, member)
        controller.ensureFocusedTokenValid(in: fixture.workspaceId, preferredRecoveryToken: tile)
        try confirmScratchpadFrontingStage(tile, in: fixture)

        XCTAssertEqual(manager.nativeManagedFocusToken, tile)
        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        XCTAssertNil(manager.hiddenState(for: member))
    }

    func testScratchpadAutoHideKeepsRehomedSlotThroughWorkspaceHandoff() throws {
        let (fixture, member, outside) = try makeAutoHideFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let destination = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        controller.reassignManagedWindow(outside, to: destination)
        _ = manager.focusWorkspace(named: "2")
        controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [destination])
        _ = try XCTUnwrap(controller.focusWindow(outside, isFocusRestoration: true))
        controller.scratchpadStacking.resumeRehomedScratchpadStackingAfterFocusHandoff()
        try confirmScratchpadFrontingStage(outside, in: fixture)
        try completeScratchpadFronting(in: fixture)

        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        XCTAssertEqual(manager.nativeManagedFocusToken, member)
        XCTAssertNil(manager.hiddenState(for: member))
        controller.axEventHandler.noteMouseFocusIntent(token: outside)
        try focusByUser(outside, in: fixture)
        XCTAssertNil(manager.revealedScratchpadIndex())
    }

    func testToggleBringsCoveredScratchpadForwardBeforeParkingIt() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_191, windowId: 971_291, to: fixture)
        let covering = addFloatingWindow(pid: 971_192, windowId: 971_292, to: fixture)
        XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        try completeReveal(token, in: fixture)
        try focusByUser(covering, in: fixture)
        fixture.focusRecorder.reset()
        let item = WorkspaceBarScratchpadItem(index: 4, label: nil, windows: [], isVisible: true)
        XCTAssertEqual(
            fixture.controller.workspaceBarScratchpadMenuTarget(for: item, barMonitorId: fixture.monitor.id)?.isVisible,
            false
        )

        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(token.windowId)])
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 4)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        try confirmScratchpadFrontingStage(token, in: fixture)
        XCTAssertEqual(
            fixture.controller.workspaceBarScratchpadMenuTarget(for: item, barMonitorId: fixture.monitor.id)?.isVisible,
            true
        )

        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)

        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testToggleParksCoveredScratchpadWhenNoMemberCanComeForward() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_193, windowId: 971_293, to: fixture)
        let covering = addFloatingWindow(pid: 971_194, windowId: 971_294, to: fixture)
        XCTAssertEqual(assign(token, to: 6, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)
        try completeReveal(token, in: fixture)
        try focusByUser(covering, in: fixture)
        fixture.controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .service)
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)

        XCTAssertFalse(fixture.focusRecorder.focusedWindowIds.contains(UInt32(token.windowId)))
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testBarScratchpadRevealsRequestFocusWithoutPointerWarp() throws {
        for revealsSingleWindow in [false, true] {
            let fixture = try makeFixture()
            let token = addFloatingWindow(pid: 971_016, windowId: 971_116, to: fixture)
            XCTAssertEqual(assign(token, to: 3, in: fixture), .executed)
            fixture.focusRecorder.reset()

            if revealsSingleWindow {
                let handle = try XCTUnwrap(fixture.controller.workspaceManager.handle(for: token))
                XCTAssertTrue(fixture.controller.windowActionHandler.revealScratchpadWindowFromBar(
                    handle: handle,
                    index: 3,
                    monitorId: fixture.monitor.id
                ))
            } else {
                XCTAssertEqual(
                    fixture.controller.activateScratchpadFromBar(index: 3, on: fixture.monitor.id),
                    .executed
                )
            }
            try completeReveal(token, in: fixture, completeFronting: false)

            let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
            XCTAssertEqual(request.token, token)
            XCTAssertEqual(request.origin, .pointerSelection)
        }
    }

    func testShellScratchpadMoveRequestTogglesItsScratchpad() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_031, windowId: 971_131, to: fixture)
        XCTAssertEqual(assign(token, to: 3, in: fixture), .executed)
        let manager = fixture.controller.workspaceBarManager
        manager.setup(controller: fixture.controller, settings: fixture.controller.settings)
        defer { manager.cleanup() }
        manager.apply([DesiredBarSurface(
            monitor: fixture.monitor,
            visible: true,
            snapshot: WorkspaceBarSnapshot(
                projection: WorkspaceBarProjection(items: [], scratchpads: []),
                backgroundOpacity: 0.5,
                barHeight: 24
            )
        )])
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())

        manager.performShellRequest(
            .moveFocusedWindow(target: "scratchpad 3"),
            origin: ShellCommandOrigin(monitor: fixture.monitor.id)
        )
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 3)
    }

    func testAssigningToAnotherSlotMovesTheWindow() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_021, windowId: 971_121, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)

        XCTAssertEqual(assign(token, to: 8, in: fixture), .executed)

        XCTAssertTrue(fixture.controller.workspaceManager.scratchpadMembers(in: 1).isEmpty)
        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadMembers(in: 8), [token])
    }

    func testEmptySlotToggleIsNotFound() throws {
        let fixture = try makeFixture()

        XCTAssertEqual(fixture.controller.toggleScratchpad(9), .notFound)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")
        XCTAssertEqual(router.handle(.init(.scratchpad(.toggle(index: 1)))), .notFound)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testRevealingASlotParksTheSlotThatWasShowing() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_031, windowId: 971_131, to: fixture)
        let second = addFloatingWindow(pid: 971_032, windowId: 971_132, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 2, in: fixture), .executed)

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 1)
        try completeReveal(first, in: fixture)

        XCTAssertEqual(fixture.controller.toggleScratchpad(2), .executed)

        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 2)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: first)?.isScratchpad,
            true
        )
    }

    func testTogglingTheRevealedSlotParksItAgain() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_041, windowId: 971_141, to: fixture)
        XCTAssertEqual(assign(token, to: 3, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        try completeReveal(token, in: fixture)

        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
    }

    func testReleasingTheLastRevealedMemberClearsTheReveal() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 972_021, windowId: 972_121, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        XCTAssertEqual(fixture.controller.unassignScratchpadWindows([token], on: fixture.monitor.id), .executed)

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .notFound)
    }

    func testMovingTheLastRevealedMemberToAnotherSlotClearsTheReveal() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 972_022, windowId: 972_122, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        XCTAssertEqual(
            fixture.controller.assignWindowToScratchpad(token, to: 4, preferredMonitor: fixture.monitor),
            .executed
        )

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .notFound)
    }

    func testDestroyingTheLastRevealedMemberClearsTheReveal() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 972_023, windowId: 972_123, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        fixture.controller.axEventHandler.handleRemoved(token: token)

        XCTAssertNil(fixture.controller.workspaceManager.entry(for: token))
        XCTAssertTrue(fixture.controller.workspaceManager.scratchpadMembers(in: 1).isEmpty)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testDestroyingTheLastMemberWhileItsRevealIsPendingClearsTheReveal() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 972_031, windowId: 972_131, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        XCTAssertNotNil(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(forWindowId: token.windowId)
        )

        fixture.controller.axEventHandler.handleRemoved(token: token)

        XCTAssertNil(fixture.controller.layoutRefreshController.pendingRevealTransactionId(forWindowId: token.windowId))
        XCTAssertTrue(fixture.controller.workspaceManager.scratchpadMembers(in: 1).isEmpty)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testAppQuitOfTheLastRevealedMemberClearsTheReveal() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 972_024, windowId: 972_124, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        fixture.controller.axEventHandler.handleAppTerminated(pid: token.pid)

        XCTAssertNil(fixture.controller.workspaceManager.entry(for: token))
        XCTAssertTrue(fixture.controller.workspaceManager.scratchpadMembers(in: 1).isEmpty)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
    }

    func testBarToggleOffDoesNotRequestUnhideForHiddenMember() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_042, windowId: 971_142, to: fixture)
        XCTAssertEqual(assign(token, to: 3, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        try completeReveal(token, in: fixture)
        fixture.controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .service)
        AppVisibilityTrace.shared.beginCapture()
        defer { AppVisibilityTrace.shared.endCapture() }

        XCTAssertEqual(
            fixture.controller.activateScratchpadFromBar(index: 3, on: fixture.monitor.id),
            .executed
        )

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertTrue(fixture.controller.workspaceManager.isAppHidden(pid: token.pid))
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
        XCTAssertNil(fixture.controller.intentLedger.openAppRevealFocusIntent(pid: token.pid))
        XCTAssertFalse(
            AppVisibilityTrace.shared.dump().contains("event=reveal pid=\(token.pid)")
        )
    }

    func testRevealedMembersFollowTheActiveWorkspace() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_051, windowId: 971_151, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)

        let second = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")
        fixture.controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [second])

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: token), second)
    }

    func testParkedMembersDoNotFollowTheActiveWorkspace() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_061, windowId: 971_161, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        let parkedWorkspace = fixture.controller.workspaceManager.workspace(for: token)

        let second = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")
        fixture.controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [second])

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: token), parkedWorkspace)
    }

    func testThreeMemberRevealCompletesAsOneGroupOutOfOrder() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_071, windowId: 971_171, to: fixture)
        let second = addFloatingWindow(pid: 971_072, windowId: 971_172, to: fixture)
        let third = addFloatingWindow(pid: 971_073, windowId: 971_173, to: fixture)
        for token in [first, second, third] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)

        try completeReveal(third, in: fixture)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        try completeReveal(first, in: fixture)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        try completeReveal(second, in: fixture, completeFronting: false)

        for token in [first, second, third] {
            XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        }
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        XCTAssertTrue(fixture.focusRecorder.orderedWindowIds.isEmpty)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
        try confirmScratchpadFrontingStage(
            first,
            source: .focusedWindowChanged,
            in: fixture
        )
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        fixture.controller.scratchpadStacking.noteScratchpadStackingAppActivation(
            pid: second.pid,
            source: .workspaceDidActivateApplication
        )
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        fixture.controller.scratchpadStacking.noteScratchpadStackingAppActivation(
            pid: first.pid,
            source: .workspaceDidActivateApplication
        )
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.origin, .pointerHover)
        fixture.controller.scratchpadStacking.noteScratchpadStackingAppActivation(
            pid: second.pid,
            source: .workspaceDidActivateApplication
        )
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
        try confirmScratchpadFrontingStage(
            second,
            source: .focusedWindowChanged,
            in: fixture
        )
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId), UInt32(third.windowId)]
        )
        XCTAssertEqual(
            fixture.controller.intentLedger.activeManagedRequest?.origin,
            .keyboardOrProgrammatic
        )
        try confirmScratchpadFrontingStage(third, in: fixture)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testStackingContinuationAbortsWhenAnotherAppBecomesFrontmost() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_074, windowId: 971_174, to: fixture)
        let second = addFloatingWindow(pid: 971_075, windowId: 971_175, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        var continuations: [@MainActor () -> Void] = []
        fixture.controller.scheduleScratchpadStackingContinuation = { continuation in
            continuations.append(continuation)
        }
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])

        try confirmScratchpadFrontingStage(first, in: fixture)
        XCTAssertEqual(continuations.count, 1)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])

        fixture.focusRecorder.frontmostPID = 971_999
        continuations.removeFirst()()

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testStackingAdvancesWhenFrontmostLagsActivationNotification() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_091, windowId: 971_191, to: fixture)
        let second = addFloatingWindow(pid: 971_092, windowId: 971_192, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.frontmostPID = 971_999
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])

        fixture.focusRecorder.frontmostPID = 971_999
        fixture.controller.scratchpadStacking.noteScratchpadStackingAppActivation(
            pid: first.pid,
            source: .workspaceDidActivateApplication
        )
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])

        fixture.focusRecorder.frontmostPID = first.pid
        try confirmScratchpadFrontingStage(first, source: .focusedWindowChanged, in: fixture)

        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
    }

    func testRevealStacksMembersByFocusRecencyAndFocusesTheLastUsedMember() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let first = addFloatingWindow(pid: 971_093, windowId: 971_193, to: fixture)
        let second = addFloatingWindow(pid: 971_094, windowId: 971_194, to: fixture)
        let third = addFloatingWindow(pid: 971_095, windowId: 971_195, to: fixture)
        for token in [first, second, third] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        for token in [first, second, third] {
            try completeReveal(token, in: fixture)
        }
        XCTAssertTrue(manager.setManagedFocus(first, in: fixture.workspaceId, onMonitor: fixture.monitor.id))
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        _ = manager.cancelCurrentManagedFocusRequest()
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        for token in [first, second, third] {
            try completeReveal(token, in: fixture)
        }

        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [second, third, first].map { UInt32($0.windowId) }
        )
    }

    func testRehomeRestacksMembersByFocusRecencyWhenAnotherWindowHasFocus() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let first = addFloatingWindow(pid: 971_096, windowId: 971_196, to: fixture)
        let second = addFloatingWindow(pid: 971_097, windowId: 971_197, to: fixture)
        let third = addFloatingWindow(pid: 971_098, windowId: 971_198, to: fixture)
        let workspaceFocus = addFloatingWindow(pid: 971_099, windowId: 971_199, to: fixture)
        for token in [first, second, third] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        for token in [first, second, third] {
            try completeReveal(token, in: fixture)
        }
        for token in [first, workspaceFocus] {
            XCTAssertTrue(manager.setManagedFocus(token, in: fixture.workspaceId, onMonitor: fixture.monitor.id))
        }

        let secondWorkspace = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        fixture.controller.reassignManagedWindow(workspaceFocus, to: secondWorkspace)
        _ = manager.focusWorkspace(named: "2")
        fixture.controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [secondWorkspace])
        fixture.focusRecorder.reset()

        fixture.controller.focusWindow(workspaceFocus)
        fixture.controller.scratchpadStacking.resumeRehomedScratchpadStackingAfterFocusHandoff()
        try completeScratchpadFronting(in: fixture)

        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [workspaceFocus, second, third, first].map { UInt32($0.windowId) }
        )
    }

    func testStackingOrderKeepsNeverFocusedMembersFirstAndThePreferredMemberLast() throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let neverFocused = [971_291, 971_292].map { addFloatingWindow(pid: 971_191, windowId: $0, to: fixture) }
        let usedEarlier = addFloatingWindow(pid: 971_192, windowId: 971_293, to: fixture)
        let usedLast = addFloatingWindow(pid: 971_193, windowId: 971_294, to: fixture)
        for token in [usedEarlier, usedLast] {
            XCTAssertTrue(manager.setManagedFocus(token, in: fixture.workspaceId, onMonitor: fixture.monitor.id))
        }
        let members = [usedLast, neverFocused[0], usedEarlier, neverFocused[1]]

        XCTAssertEqual(
            manager.scratchpadStackingOrder(members, preferring: nil),
            neverFocused + [usedEarlier, usedLast]
        )
        XCTAssertEqual(
            manager.scratchpadStackingOrder(members, preferring: usedEarlier),
            neverFocused + [usedLast, usedEarlier]
        )
    }

    func testStackingContinuationAbortsForSameAppDifferentWindowFocus() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_074, windowId: 971_181, to: fixture)
        let second = addFloatingWindow(pid: 971_075, windowId: 971_182, to: fixture)
        let external = addFloatingWindow(pid: 971_074, windowId: 971_183, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        var continuations: [@MainActor () -> Void] = []
        fixture.controller.scheduleScratchpadStackingContinuation = { continuation in
            continuations.append(continuation)
        }
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        try confirmScratchpadFrontingStage(first, in: fixture)
        XCTAssertEqual(continuations.count, 1)

        XCTAssertTrue(
            fixture.controller.workspaceManager.setManagedFocus(
                external,
                in: fixture.workspaceId,
                onMonitor: fixture.monitor.id
            )
        )
        fixture.focusRecorder.frontmostPID = external.pid
        continuations.removeFirst()()

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testSameAppMembersAreFrontedIndividually() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_076, windowId: 971_176, to: fixture)
        let second = addFloatingWindow(pid: 971_076, windowId: 971_177, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])

        try confirmScratchpadFrontingStage(first, in: fixture)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
        try confirmScratchpadFrontingStage(
            second,
            source: .focusedWindowChanged,
            in: fixture
        )

        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testStackingRetryExhaustionAdvancesToNextMember() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_077, windowId: 971_178, to: fixture)
        let second = addFloatingWindow(pid: 971_078, windowId: 971_179, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        let exhaustedRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
        fixture.controller.hasStartedServices = true
        defer { fixture.controller.hasStartedServices = false }

        for _ in 0 ... AXEventHandler.activationRetryLimit {
            fixture.controller.axEventHandler.handleActivationFactsResolved(
                ActivationFacts(
                    pid: first.pid,
                    source: .focusedWindowChanged,
                    origin: .retry,
                    observationGeneration: 0,
                    requestedAtSeq: UInt64.max,
                    focusedWindow: nil
                )
            )
        }

        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
        XCTAssertEqual(fixture.controller.intentLedger.intent(id: exhaustedRequestId)?.phase, .cancelled)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, second)
    }

    func testStackingSupersessionKeepsReplacementFocusAuthoritative() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_079, windowId: 971_180, to: fixture)
        let second = addFloatingWindow(pid: 971_080, windowId: 971_181, to: fixture)
        let replacement = addFloatingWindow(pid: 971_081, windowId: 971_182, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        let stackingRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )

        let replacementRequest = try XCTUnwrap(fixture.controller.focusWindow(replacement))

        XCTAssertEqual(fixture.controller.intentLedger.intent(id: stackingRequestId)?.phase, .superseded)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.requestId, replacementRequest.requestId)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(replacement.windowId)]
        )
        try confirmScratchpadFrontingStage(replacement, in: fixture)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(replacement.windowId)]
        )
    }

    func testStackingSameTokenRefocusKeepsExplicitFocusAuthoritative() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_083, windowId: 971_183, to: fixture)
        let second = addFloatingWindow(pid: 971_084, windowId: 971_184, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        let stackingRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )

        let explicitRequest = try XCTUnwrap(fixture.controller.focusWindow(first))

        XCTAssertEqual(explicitRequest.requestId, stackingRequestId)
        try confirmScratchpadFrontingStage(first, in: fixture)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(first.windowId)]
        )
    }

    func testNativeFullscreenPlaceholderFocusAbortsStacking() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_085, windowId: 971_185, to: fixture)
        let second = addFloatingWindow(pid: 971_086, windowId: 971_186, to: fixture)
        let fullscreen = addFloatingWindow(pid: 971_087, windowId: 971_187, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        let stackingRequest = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertTrue(
            fixture.controller.workspaceManager.markNativeFullscreenSuspended(
                fullscreen,
                ownsNativeFocus: false
            )
        )

        XCTAssertNil(fixture.controller.focusWindow(fullscreen))

        XCTAssertEqual(fixture.controller.workspaceManager.externalFocusToken, fullscreen)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(
            fixture.controller.intentLedger.intent(id: stackingRequest.requestId)?.phase,
            .cancelled
        )
        fixture.controller.axEventHandler.handleIntentExpired(stackingRequest.requestId)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(first.windowId)])
    }

    func testDeferredDwindleGroupFocusAbortsStacking() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.workspaces.configurations = fixture.controller.settings.workspaces.configurations
            .map {
                $0.name == "1" ? $0.with(layoutType: .dwindle) : $0
            }
        fixture.controller.workspaceManager.applySettings()
        fixture.controller.dwindleLayoutHandler.enableDwindleLayout()
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        let inactive = addTilingWindow(pid: 971_088, windowId: 971_188, to: fixture)
        let active = addTilingWindow(pid: 971_089, windowId: 971_189, to: fixture)
        fixture.controller.workspaceManager.withEngineMutationScope {
            _ = engine.addWindow(token: inactive, to: fixture.workspaceId, activeWindowFrame: nil)
            _ = engine.addWindow(token: active, to: fixture.workspaceId, activeWindowFrame: nil)
            _ = engine.calculateLayout(for: fixture.workspaceId, screen: fixture.monitor.visibleFrame)
            XCTAssertTrue(engine.groupWindow(direction: .left, in: fixture.workspaceId))
            _ = engine.calculateLayout(for: fixture.workspaceId, screen: fixture.monitor.visibleFrame)
        }
        fixture.controller.layoutRefreshController.resetState()
        XCTAssertEqual(engine.activeToken(in: fixture.workspaceId), active)

        let first = addFloatingWindow(pid: 971_090, windowId: 971_190, to: fixture)
        let second = addFloatingWindow(pid: 971_091, windowId: 971_191, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        fixture.controller.layoutRefreshController.resetState()
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture, completeFronting: false)
        let stackingRequestId = try XCTUnwrap(
            fixture.controller.intentLedger.activeManagedRequest?.requestId
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.withEngineMutationScope {
                engine.activateWindowOutcome(active, in: fixture.workspaceId)
            },
            .activated
        )
        let inactiveEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: inactive))
        let group = try XCTUnwrap(engine.tileSnapshot(for: inactive, in: fixture.workspaceId))
        XCTAssertEqual(inactiveEntry.mode, .tiling)
        XCTAssertEqual(inactiveEntry.layoutReason, .standard)
        XCTAssertEqual(fixture.controller.workspaceManager.activeLayoutKind(for: fixture.workspaceId), .dwindle)
        XCTAssertEqual(
            fixture.controller.workspaceManager.activeWorkspace(on: fixture.monitor.id)?.id,
            fixture.workspaceId
        )
        XCTAssertEqual(group.members.count, 2)
        XCTAssertEqual(group.activeToken, active)
        let blocker = try blockLayoutRefresh(fixture)
        defer { unblockLayoutRefresh(fixture, blocker: blocker) }

        XCTAssertNil(fixture.controller.focusWindow(inactive))

        XCTAssertEqual(engine.activeToken(in: fixture.workspaceId), inactive)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(fixture.controller.intentLedger.intent(id: stackingRequestId)?.phase, .cancelled)
        let postLayout = try XCTUnwrap(
            fixture.controller.layoutRefreshController.layoutState.pendingRefresh?.postLayoutActions.first
        )
        postLayout.runIfCurrent(using: fixture.controller.workspaceManager)
        XCTAssertEqual(fixture.controller.intentLedger.activeManagedRequest?.token, inactive)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds.last, UInt32(inactive.windowId))
        XCTAssertFalse(fixture.focusRecorder.focusedWindowIds.contains(UInt32(second.windowId)))
    }

    func testRehomeWaitsForWorkspaceFocusHandoffBeforeRestacking() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_077, windowId: 971_178, to: fixture)
        let second = addFloatingWindow(pid: 971_078, windowId: 971_179, to: fixture)
        let workspaceFocus = addFloatingWindow(pid: 971_079, windowId: 971_180, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture)

        let secondWorkspace = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        fixture.controller.reassignManagedWindow(workspaceFocus, to: secondWorkspace)
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")
        fixture.controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [secondWorkspace])
        fixture.focusRecorder.reset()

        fixture.controller.focusWindow(workspaceFocus)
        fixture.focusRecorder.frontmostPID = nil
        fixture.controller.scratchpadStacking.resumeRehomedScratchpadStackingAfterFocusHandoff()
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(workspaceFocus.windowId)]
        )

        try confirmScratchpadFrontingStage(
            workspaceFocus,
            source: .focusedWindowChanged,
            in: fixture
        )
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(workspaceFocus.windowId)]
        )

        fixture.focusRecorder.frontmostPID = workspaceFocus.pid
        fixture.controller.scratchpadStacking.noteScratchpadStackingAppActivation(
            pid: workspaceFocus.pid,
            source: .workspaceDidActivateApplication
        )
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(workspaceFocus.windowId), UInt32(first.windowId)]
        )

        try confirmScratchpadFrontingStage(first, in: fixture)
        try confirmScratchpadFrontingStage(second, in: fixture)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [
                UInt32(workspaceFocus.windowId),
                UInt32(first.windowId),
                UInt32(second.windowId)
            ]
        )
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testExternalInvalidationStillReparksEveryGroupMember() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_081, windowId: 971_181, to: fixture)
        let second = addFloatingWindow(pid: 971_082, windowId: 971_182, to: fixture)
        let third = addFloatingWindow(pid: 971_083, windowId: 971_183, to: fixture)
        for token in [first, second, third] {
            XCTAssertEqual(assign(token, to: 2, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(2), .executed)
        let transactionIds = try Dictionary(
            uniqueKeysWithValues: [first, second, third].map { token in
                (
                    token,
                    try XCTUnwrap(
                        fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                            forWindowId: token.windowId
                        )
                    )
                )
            }
        )
        _ = fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")

        for token in [third, first, second] {
            try completeReveal(
                token,
                in: fixture,
                transactionId: XCTUnwrap(transactionIds[token])
            )
        }

        for token in [first, second, third] {
            XCTAssertEqual(
                fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
                true
            )
        }
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertTrue(fixture.focusRecorder.orderedWindowIds.isEmpty)
    }

    func testCancellationDiscardsGroupCompletion() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_091, windowId: 971_191, to: fixture)
        let second = addFloatingWindow(pid: 971_092, windowId: 971_192, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)

        fixture.controller.layoutRefreshController.cancelPendingScratchpadReveal(for: first)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        try completeReveal(second, in: fixture)

        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertTrue(fixture.focusRecorder.orderedWindowIds.isEmpty)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: first)?.isScratchpad,
            true
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: second)?.isScratchpad,
            true
        )
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 4)
    }

    func testResetClearsRevealedSlotWhenEveryMemberIsStillPending() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_093, windowId: 971_193, to: fixture)
        let second = addFloatingWindow(pid: 971_094, windowId: 971_194, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)

        fixture.controller.layoutRefreshController.resetState()

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        for token in [first, second] {
            XCTAssertNil(
                fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                    forWindowId: token.windowId
                )
            )
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 4)
    }

    func testResetKeepsRevealedSlotWhenAVisibleMemberSurvives() throws {
        let fixture = try makeFixture()
        let visible = addFloatingWindow(pid: 971_095, windowId: 971_195, to: fixture)
        let pending = addFloatingWindow(pid: 971_096, windowId: 971_196, to: fixture)
        for token in [visible, pending] {
            XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        try completeReveal(visible, in: fixture, completeFronting: false)

        fixture.controller.layoutRefreshController.resetState()

        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 4)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: visible))
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: pending)?.isScratchpad,
            true
        )
    }

    func testPartialFailureFocusesOnlyTheSurvivingMember() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_101, windowId: 971_201, to: fixture)
        let second = addFloatingWindow(pid: 971_102, windowId: 971_202, to: fixture)
        let third = addFloatingWindow(pid: 971_103, windowId: 971_203, to: fixture)
        for token in [first, second, third] {
            XCTAssertEqual(assign(token, to: 5, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(5), .executed)

        try completeReveal(third, in: fixture, failureReason: .contextUnavailable)
        try completeReveal(first, in: fixture, failureReason: .contextUnavailable)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        try completeReveal(second, in: fixture)

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(second.windowId)])
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: first)?.isScratchpad,
            true
        )
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: second))
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: third)?.isScratchpad,
            true
        )
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 5)
    }

    func testTotalFailureClearsOptimisticRevealedSlot() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_111, windowId: 971_211, to: fixture)
        let second = addFloatingWindow(pid: 971_112, windowId: 971_212, to: fixture)
        for token in [first, second] {
            XCTAssertEqual(assign(token, to: 6, in: fixture), .executed)
        }
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)

        try completeReveal(first, in: fixture, failureReason: .contextUnavailable)
        try completeReveal(second, in: fixture, failureReason: .contextUnavailable)

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        for token in [first, second] {
            XCTAssertEqual(
                fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
                true
            )
        }
    }

    func testUnavailableParkingLeavesFailedMemberRevealableAndRetryable() throws {
        let fixture = try makeFixture()
        let parked = addFloatingWindow(pid: 971_116, windowId: 971_216, to: fixture)
        let unavailable = addFloatingWindow(pid: 971_117, windowId: 971_217, to: fixture)
        for token in [parked, unavailable] {
            XCTAssertEqual(assign(token, to: 6, in: fixture), .executed)
        }
        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)
        try completeReveal(parked, in: fixture)
        try completeReveal(unavailable, in: fixture)
        fixture.controller.axManager.invalidateAppliedFrame(for: unavailable.windowId)
        fixture.controller.axManager.markParkPending(
            for: unavailable.windowId,
            pid: unavailable.pid
        )
        XCTAssertTrue(
            fixture.controller.axManager.pendingParkWindowIds.contains(unavailable.windowId)
        )
        fixture.controller.layoutRefreshController.fastFrameProvider = { token, _ in
            token == unavailable ? nil : CGRect(x: 120, y: 80, width: 900, height: 620)
        }

        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)

        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: parked)?.isScratchpad,
            true
        )
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: unavailable))
        XCTAssertFalse(
            fixture.controller.axManager.pendingParkWindowIds.contains(unavailable.windowId)
        )
        fixture.controller.layoutRefreshController.fastFrameProvider = { _, _ in
            CGRect(x: 120, y: 80, width: 900, height: 620)
        }

        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)
        try completeReveal(parked, in: fixture)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 6)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: unavailable))
        XCTAssertEqual(fixture.controller.toggleScratchpad(6), .executed)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        for token in [parked, unavailable] {
            XCTAssertEqual(
                fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
                true
            )
        }
    }

    func testAdoptionDetachesExistingTransactionFromPriorGroup() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_121, windowId: 971_221, to: fixture)
        XCTAssertEqual(assign(token, to: 7, in: fixture), .executed)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        let hiddenState = try XCTUnwrap(fixture.controller.workspaceManager.hiddenState(for: token))
        var priorGroupCompletions = 0
        let priorGroupId = fixture.controller.layoutRefreshController.revealGroups.begin(index: 7) { _ in
            priorGroupCompletions += 1
        }
        let transactionId = try XCTUnwrap(
            fixture.controller.layoutRefreshController.beginPendingRevealTransaction(
                for: entry,
                hiddenState: hiddenState,
                targetFrame: CGRect(x: 120, y: 80, width: 900, height: 620),
                monitor: fixture.monitor,
                revealGroupId: priorGroupId
            )
        )
        fixture.controller.layoutRefreshController.revealGroups.seal(priorGroupId)
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(7), .executed)
        XCTAssertEqual(priorGroupCompletions, 1)
        XCTAssertEqual(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: token.windowId
            ),
            transactionId
        )
        try completeReveal(token, in: fixture, transactionId: transactionId)

        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(token.windowId)])
    }

    func testRekeyedTransactionStillCompletesItsGroup() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_131, windowId: 971_231, to: fixture)
        XCTAssertEqual(assign(token, to: 8, in: fixture), .executed)
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(8), .executed)
        let transactionId = try XCTUnwrap(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: token.windowId
            )
        )
        let rekeyed = WindowToken(pid: token.pid, windowId: 971_232)
        let newAXRef = AXWindowRef(
            element: AXUIElementCreateApplication(rekeyed.pid),
            windowId: rekeyed.windowId
        )
        let entry = try XCTUnwrap(
            fixture.controller.workspaceManager.rekeyWindow(
                from: token,
                to: rekeyed,
                newAXRef: newAXRef
            )
        )
        fixture.controller.layoutRefreshController.rekeyPendingRevealTransaction(
            from: token,
            to: rekeyed,
            entry: entry
        )

        try completeReveal(rekeyed, in: fixture, transactionId: transactionId)

        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: rekeyed))
        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadMembers(in: 8), [rekeyed])
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(rekeyed.windowId)])
    }

    func testSupersededGroupCannotStealFocusFromNewSlot() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_141, windowId: 971_241, to: fixture)
        let second = addFloatingWindow(pid: 971_142, windowId: 971_242, to: fixture)
        let replacement = addFloatingWindow(pid: 971_143, windowId: 971_243, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(replacement, to: 2, in: fixture), .executed)
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        let firstTransactionId = try XCTUnwrap(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: first.windowId
            )
        )
        let secondTransactionId = try XCTUnwrap(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: second.windowId
            )
        )

        XCTAssertEqual(fixture.controller.toggleScratchpad(2), .executed)
        try completeReveal(replacement, in: fixture)
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(replacement.windowId)])
        try completeReveal(first, in: fixture, transactionId: firstTransactionId)
        try completeReveal(second, in: fixture, transactionId: secondTransactionId)

        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(replacement.windowId)])
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 2)
        for token in [first, second] {
            XCTAssertEqual(
                fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
                true
            )
        }
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: replacement))
    }

    func testSameSlotToggleCancelsPendingGroupWithoutLateFocus() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_151, windowId: 971_251, to: fixture)
        XCTAssertEqual(assign(token, to: 3, in: fixture), .executed)
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        let transactionId = try XCTUnwrap(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: token.windowId
            )
        )

        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        try completeReveal(token, in: fixture, transactionId: transactionId)

        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
    }

    func testAppHiddenLogicalParkPreservesGeometryAndReparksOnUnhide() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_161, windowId: 971_261, to: fixture)
        XCTAssertEqual(assign(token, to: 9, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(9), .executed)
        try completeReveal(token, in: fixture)
        let storedFrame = CGRect(x: 380, y: 240, width: 720, height: 540)
        fixture.controller.workspaceManager.setFloatingState(
            FloatingState(
                lastFrame: storedFrame,
                normalizedOrigin: CGPoint(x: 0.15, y: 0.12),
                referenceMonitorId: fixture.monitor.id,
                restoreToFloating: true
            ),
            for: token
        )
        fixture.controller.workspaceManager.setAppHidden(true, pid: token.pid, source: .service)

        XCTAssertEqual(fixture.controller.toggleScratchpad(9), .executed)

        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.floatingState(for: token)?.lastFrame,
            storedFrame
        )
        fixture.controller.workspaceManager.setAppHidden(false, pid: token.pid, source: .service)
        fixture.controller.reconcileScratchpadMembersAfterAppUnhide(pid: token.pid)

        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.floatingState(for: token)?.lastFrame,
            storedFrame
        )
    }

    func testExplicitSelectionAdoptsInFlightGroupAndKeepsSlotRevealed() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_181, windowId: 971_281, to: fixture)
        let selected = addFloatingWindow(pid: 971_182, windowId: 971_282, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(selected, to: 1, in: fixture), .executed)
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        let initialTransactionIds = try Dictionary(
            uniqueKeysWithValues: [first, selected].map { token in
                (
                    token,
                    try XCTUnwrap(
                        fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                            forWindowId: token.windowId
                        )
                    )
                )
            }
        )

        XCTAssertEqual(
            fixture.controller.revealScratchpadWindow(selected, index: 1, on: nil),
            .executed
        )
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 1)
        for token in [first, selected] {
            XCTAssertEqual(
                fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                    forWindowId: token.windowId
                ),
                initialTransactionIds[token]
            )
        }

        try completeReveal(selected, in: fixture)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 1)
        try completeReveal(first, in: fixture)

        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 1)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(selected.windowId)]
        )
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: first))
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: selected))
    }

    func testExplicitSelectionRelocationCancelsAndReissuesInFlightGroup() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 971_191, windowId: 971_291, to: fixture)
        let selected = addFloatingWindow(pid: 971_192, windowId: 971_292, to: fixture)
        XCTAssertEqual(assign(first, to: 2, in: fixture), .executed)
        XCTAssertEqual(assign(selected, to: 2, in: fixture), .executed)
        fixture.focusRecorder.reset()
        XCTAssertEqual(fixture.controller.toggleScratchpad(2), .executed)
        let oldTransactionIds = try Dictionary(
            uniqueKeysWithValues: [first, selected].map { token in
                (
                    token,
                    try XCTUnwrap(
                        fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                            forWindowId: token.windowId
                        )
                    )
                )
            }
        )
        let secondWorkspace = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")

        XCTAssertEqual(
            fixture.controller.revealScratchpadWindow(selected, index: 2, on: nil),
            .executed
        )
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 2)
        for token in [first, selected] {
            XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: token), secondWorkspace)
            XCTAssertNotEqual(
                fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                    forWindowId: token.windowId
                ),
                oldTransactionIds[token]
            )
        }

        for token in [first, selected] {
            try completeReveal(
                token,
                in: fixture,
                transactionId: XCTUnwrap(oldTransactionIds[token])
            )
        }
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        try completeReveal(first, in: fixture)
        try completeReveal(selected, in: fixture)

        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 2)
        XCTAssertEqual(
            fixture.focusRecorder.focusedWindowIds,
            [UInt32(first.windowId), UInt32(selected.windowId)]
        )
    }

    func testLogicalParkedMemberRelocatesAndRehomesWithVisibleSibling() throws {
        let fixture = try makeFixture()
        let visible = addFloatingWindow(pid: 971_201, windowId: 971_301, to: fixture)
        let appHidden = addFloatingWindow(pid: 971_202, windowId: 971_302, to: fixture)
        XCTAssertEqual(assign(visible, to: 3, in: fixture), .executed)
        XCTAssertEqual(assign(appHidden, to: 3, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        try completeReveal(visible, in: fixture)
        try completeReveal(appHidden, in: fixture)
        fixture.controller.workspaceManager.setAppHidden(
            true,
            pid: appHidden.pid,
            source: .service
        )
        try focusByUser(visible, in: fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: appHidden)?.isScratchpad,
            true
        )
        let secondWorkspace = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "2", createIfMissing: true)
        )
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "2")

        XCTAssertEqual(fixture.controller.toggleScratchpad(3), .executed)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: visible), secondWorkspace)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: appHidden), secondWorkspace)
        try completeReveal(visible, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: visible))
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: appHidden)?.isScratchpad,
            true
        )

        let thirdWorkspace = try XCTUnwrap(
            fixture.controller.workspaceManager.workspaceId(for: "3", createIfMissing: true)
        )
        _ = fixture.controller.workspaceManager.focusWorkspace(named: "3")
        fixture.controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [thirdWorkspace])

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: visible), thirdWorkspace)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: appHidden), thirdWorkspace)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: appHidden)?.isScratchpad,
            true
        )
        fixture.controller.workspaceManager.setAppHidden(
            false,
            pid: appHidden.pid,
            source: .service
        )
        fixture.controller.reconcileScratchpadMembersAfterAppUnhide(pid: appHidden.pid)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: appHidden)?.isScratchpad,
            true
        )
        try completeReveal(appHidden, in: fixture)

        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: appHidden))
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: appHidden), thirdWorkspace)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 3)
    }

    func testNativeFullscreenExitReparksHiddenScratchpadMemberWithoutFocusing() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 971_211, windowId: 971_311, to: fixture)
        XCTAssertEqual(assign(token, to: 4, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        try completeReveal(token, in: fixture)
        XCTAssertTrue(
            fixture.controller.workspaceManager.markNativeFullscreenSuspended(
                token,
                ownsNativeFocus: false
            )
        )
        XCTAssertEqual(fixture.controller.toggleScratchpad(4), .executed)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
        XCTAssertFalse(fixture.controller.axManager.pendingParkWindowIds.contains(token.windowId))
        fixture.focusRecorder.reset()
        let suspendedEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: suspendedEntry,
            isWorkspaceActive: true,
            appFullscreen: false,
            confirmRequest: false,
            bindCurrentPidRequest: false
        )

        XCTAssertEqual(fixture.controller.workspaceManager.layoutReason(for: token), .standard)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad,
            true
        )
        XCTAssertTrue(fixture.controller.axManager.pendingParkWindowIds.contains(token.windowId))
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
    }

    func testNativeFullscreenExitRestoresMemberIntoRevealedScratchpadSlot() throws {
        let fixture = try makeFixture()
        let visible = addFloatingWindow(pid: 971_221, windowId: 971_321, to: fixture)
        let fullscreen = addFloatingWindow(pid: 971_222, windowId: 971_322, to: fixture)
        XCTAssertEqual(assign(visible, to: 5, in: fixture), .executed)
        XCTAssertEqual(assign(fullscreen, to: 5, in: fixture), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(5), .executed)
        try completeReveal(visible, in: fixture)
        try completeReveal(fullscreen, in: fixture)
        XCTAssertTrue(
            fixture.controller.workspaceManager.markNativeFullscreenSuspended(
                fullscreen,
                ownsNativeFocus: false
            )
        )
        XCTAssertEqual(fixture.controller.toggleScratchpad(5), .executed)
        XCTAssertEqual(fixture.controller.toggleScratchpad(5), .executed)
        try completeReveal(visible, in: fixture)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 5)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fullscreen)?.isScratchpad,
            true
        )
        let suspendedEntry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: fullscreen))

        fixture.controller.reconcileScratchpadMembersAfterAppUnhide(pid: fullscreen.pid)

        XCTAssertEqual(fixture.controller.workspaceManager.layoutReason(for: fullscreen), .nativeFullscreen)
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fullscreen)?.isScratchpad,
            true
        )
        XCTAssertNil(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: fullscreen.windowId
            )
        )

        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: suspendedEntry,
            isWorkspaceActive: true,
            appFullscreen: false,
            confirmRequest: false,
            bindCurrentPidRequest: false
        )

        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 5)
        XCTAssertNotNil(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(
                forWindowId: fullscreen.windowId
            )
        )
        XCTAssertEqual(
            fixture.controller.workspaceManager.hiddenState(for: fullscreen)?.isScratchpad,
            true
        )
        try completeReveal(fullscreen, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: fullscreen))
        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadIndex(for: fullscreen), 5)
    }

    func testReturningScratchpadMemberToEitherLayoutReleasesOnlyThatMember() throws {
        for dwindle in [false, true] {
            try verifyReturningScratchpadMemberToLayout(dwindle ? .dwindle : .niri)
        }
    }

    func testReturningLastScratchpadMemberClearsRevealedSlotBeforeOrAfterParking() throws {
        for parked in [false, true] {
            try verifyReturningLastScratchpadMemberToTiling(parkBeforeTransition: parked)
        }
    }

    private func verifyReturningScratchpadMemberToLayout(_ layout: LayoutType) throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        defer {
            controller.layoutRefreshController.resetState()
            controller.surfaceReconciler.cleanup()
            controller.axManager.cleanup()
        }
        controller.settings.workspaces.configurations = controller.settings.workspaces.configurations.map {
            $0.name == "1" ? $0.with(layoutType: layout) : $0
        }
        manager.applySettings()
        if layout == .niri {
            controller.niriLayoutHandler.enableNiriLayout()
        } else {
            controller.dwindleLayoutHandler.enableDwindleLayout()
        }
        controller.layoutRefreshController.resetState()
        let first = addFloatingWindow(pid: 972_001, windowId: 972_101, to: fixture)
        let second = addFloatingWindow(pid: 972_002, windowId: 972_102, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(first, in: fixture)
        try completeReveal(second, in: fixture)
        _ = manager.cancelCurrentManagedFocusRequest()
        _ = manager.setManagedFocus(first, in: fixture.workspaceId, onMonitor: fixture.monitor.id)

        XCTAssertEqual(controller.toggleFocusedWindowFloating(), .executed)
        XCTAssertNil(manager.manualLayoutOverride(for: first))
        XCTAssertEqual(manager.entry(for: first)?.mode, .floating)
        XCTAssertEqual(manager.scratchpadIndex(for: first), 1)
        XCTAssertTrue(controller.transitionWindowMode(
            for: first,
            to: .tiling,
            preferredMonitor: fixture.monitor,
            observedFrame: CGRect(x: 120, y: 80, width: 900, height: 620),
            allowLiveFrameFallback: false
        ))

        XCTAssertEqual(manager.entry(for: first)?.mode, .tiling)
        XCTAssertNil(manager.scratchpadIndex(for: first))
        XCTAssertNil(manager.hiddenState(for: first))
        XCTAssertEqual(manager.scratchpadMembers(in: 1), [second])
        XCTAssertEqual(manager.revealedScratchpadIndex(), 1)
        if layout == .niri {
            _ = manager.withBatchedLayoutBuild {
                controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [fixture.workspaceId])
            }
            let engine = try XCTUnwrap(controller.niriEngine)
            let handle = try XCTUnwrap(manager.handle(for: first))
            XCTAssertNotNil(engine.findNode(for: handle, in: fixture.workspaceId))
        } else {
            _ = manager.withBatchedLayoutBuild {
                controller.dwindleLayoutHandler.layoutWithDwindleEngine(activeWorkspaces: [fixture.workspaceId])
            }
            let engine = try XCTUnwrap(controller.dwindleEngine)
            XCTAssertNotNil(engine.findNode(for: first, in: fixture.workspaceId))
        }

        try focusByUser(second, in: fixture)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        XCTAssertNil(manager.hiddenState(for: first))
        XCTAssertEqual(manager.hiddenState(for: second)?.isScratchpad, true)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(second, in: fixture)
        XCTAssertNil(manager.hiddenState(for: first))
        let destination = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        _ = manager.focusWorkspace(named: "2")
        controller.scratchpadStacking.rehomeRevealedScratchpad(activeWorkspaceIds: [destination])
        XCTAssertEqual(manager.workspace(for: first), fixture.workspaceId)
        XCTAssertEqual(manager.workspace(for: second), destination)
    }

    private func verifyReturningLastScratchpadMemberToTiling(parkBeforeTransition: Bool) throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        defer {
            controller.layoutRefreshController.resetState()
            controller.surfaceReconciler.cleanup()
            controller.axManager.cleanup()
        }
        let token = addFloatingWindow(pid: 972_011, windowId: 972_111, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(token, in: fixture)
        _ = manager.cancelCurrentManagedFocusRequest()
        _ = manager.setManagedFocus(token, in: fixture.workspaceId, onMonitor: fixture.monitor.id)
        XCTAssertEqual(controller.toggleFocusedWindowFloating(), .executed)
        if parkBeforeTransition {
            XCTAssertEqual(controller.toggleScratchpad(1), .executed)
            XCTAssertEqual(manager.hiddenState(for: token)?.isScratchpad, true)
        }

        XCTAssertTrue(controller.transitionWindowMode(
            for: token,
            to: .tiling,
            preferredMonitor: fixture.monitor,
            observedFrame: CGRect(x: 120, y: 80, width: 900, height: 620),
            allowLiveFrameFallback: false
        ))

        XCTAssertNil(manager.scratchpadIndex(for: token))
        XCTAssertNil(manager.revealedScratchpadIndex())
        XCTAssertNil(manager.hiddenState(for: token))
        XCTAssertTrue(manager.scratchpadMembers(in: 1).isEmpty)
        XCTAssertEqual(controller.toggleScratchpad(1), .notFound)
    }

    func testBackdropFollowsTheRevealedSlotAndAClickPutsItAway() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let world = WorldView(controller: controller)
        let token = addFloatingWindow(pid: 971_901, windowId: 971_951, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        XCTAssertTrue(world.scratchpadBackdrops().isEmpty)
        try completeReveal(token, in: fixture)
        XCTAssertTrue(world.scratchpadBackdrops().isEmpty)

        controller.settings.scratchpadBackdrop.enabled = true

        let look = ScratchpadBackdropSettings.default
        XCTAssertEqual(world.scratchpadBackdrops(), [
            DesiredScratchpadBackdrop(
                monitorId: fixture.monitor.id, frame: fixture.monitor.frame, members: [token],
                blurRadius: Int(look.blur), dim: look.dim
            )
        ])

        controller.dismissScratchpad(on: fixture.monitor.id)

        XCTAssertNil(controller.workspaceManager.revealedScratchpadIndex())
        XCTAssertEqual(controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertTrue(world.scratchpadBackdrops().isEmpty)
    }

    func testWindowJoiningAnOpenSlotComesForwardOverTheBackdropWithoutFocus() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let recorder = fixture.focusRecorder
        let tokens = (0 ..< 4).map {
            addFloatingWindow(pid: 971_905 + pid_t($0), windowId: 971_955 + $0, to: fixture)
        }
        XCTAssertEqual(assign(tokens[0], to: 1, in: fixture), .executed)
        XCTAssertEqual(controller.toggleScratchpad(1), .executed)
        try completeReveal(tokens[0], in: fixture)
        recorder.reset()

        func join(_ token: WindowToken) {
            XCTAssertEqual(
                controller.assignWindowToScratchpad(token, to: 1, preferredMonitor: fixture.monitor), .executed
            )
        }
        join(tokens[1])
        XCTAssertEqual(recorder.raisedPIDs, [])

        controller.settings.scratchpadBackdrop.enabled = true
        join(tokens[2])
        XCTAssertTrue(controller.ensureScratchpadMembership(tokens[3], in: 1))

        XCTAssertEqual(recorder.raisedPIDs, tokens[2...].map(\.pid))
        XCTAssertEqual(recorder.focusedWindowIds, [])
        XCTAssertEqual(controller.workspaceManager.selectedManagedToken, tokens[0])
    }

    func testBackdropBlocksPointerInputOnlyWhereItIsOnTop() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let registry = controller.ownedWindowRegistry
        let backdropNumber = 971_960
        let area = fixture.monitor.frame
        let removeBackdrop = addBackdrop(numbered: backdropNumber, over: area, to: controller)
        defer { removeBackdrop() }
        let above = addTilingWindow(pid: 971_909, windowId: 971_961, to: fixture)
        let point = CGPoint(x: area.midX, y: area.midY)
        let handler = controller.mouseEventHandler

        XCTAssertFalse(handler.shouldBlockOwnWindowInput(at: point, windowIdUnderPointer: above.windowId))
        XCTAssertTrue(handler.shouldBlockOwnWindowInput(at: point, windowIdUnderPointer: backdropNumber))

        let (pictureId, pictureNumber) = ("picture-over-backdrop-test", 971_963)
        registry.registerWindowNumber(
            surfaceId: pictureId,
            policy: SurfacePolicy(
                kind: .niriEdgePicture, hitTestPolicy: .passthrough, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ),
            windowNumber: pictureNumber, frameProvider: { area }, visibilityProvider: { true }
        )
        defer { registry.unregister(surfaceId: pictureId) }
        let onTop = [(backdropNumber, true), (0, true), (above.windowId, false), (pictureNumber, false)]
        for (windowOnTop, blocks) in onTop {
            handler.mouseWindowIdProvider = { _ in windowOnTop }
            XCTAssertEqual(handler.shouldBlockOwnWindowInput(at: point), blocks, "\(windowOnTop)")
            XCTAssertEqual(handler.shouldBlockOwnWindowGestureInput(at: point), blocks, "\(windowOnTop)")
            XCTAssertFalse(handler.isParkingEdgePress(at: point, windowId: nil) && blocks, "\(windowOnTop)")
            let elsewhere = CGPoint(x: area.maxX + area.width, y: area.midY)
            XCTAssertFalse(handler.shouldBlockOwnWindowInput(at: elsewhere), "\(windowOnTop)")
            XCTAssertFalse(handler.shouldBlockOwnWindowGestureInput(at: elsewhere), "\(windowOnTop)")
        }

        let panelId = "scratchpad-backdrop-panel-test"
        registry.registerWindowNumber(
            surfaceId: panelId,
            policy: SurfacePolicy(
                kind: .utility, hitTestPolicy: .interactive, capturePolicy: .excluded,
                suppressesManagedFocusRecovery: false
            ),
            windowNumber: 971_962, frameProvider: { area }, visibilityProvider: { true }
        )
        defer { registry.unregister(surfaceId: panelId) }
        XCTAssertTrue(handler.shouldBlockOwnWindowInput(at: point))
        XCTAssertTrue(handler.shouldBlockOwnWindowGestureInput(at: point))
    }

    private struct Fixture {
        let controller: WMController
        let monitor: Monitor
        let workspaceId: WorkspaceDescriptor.ID
        let focusRecorder: FocusRecorder
    }

    private final class FocusRecorder {
        var focusedWindowIds: [UInt32] = []
        var orderedWindowIds: [UInt32] = []
        var raisedPIDs: [pid_t] = []
        var omniWMActivations = 0
        var frontmostPID: pid_t?
        var focusedTokenByPID: [pid_t: WindowToken] = [:]
        var offScreenWindowIds: Set<Int> = []
        var endedPIDs: Set<pid_t> = []

        func reset() {
            focusedWindowIds.removeAll()
            orderedWindowIds.removeAll()
            raisedPIDs.removeAll()
        }
    }

    private func makeFixture(monitor testMonitor: Monitor? = nil) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMScratchpadRevealTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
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
        let focusRecorder = FocusRecorder()
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                activateOmniWM: { focusRecorder.omniWMActivations += 1 },
                focusSpecificWindow: { pid, windowId, _ in
                    focusRecorder.frontmostPID = pid
                    focusRecorder.focusedWindowIds.append(windowId)
                },
                raiseWindow: { element in
                    var pid: pid_t = 0
                    if AXUIElementGetPid(element, &pid) == .success { focusRecorder.raisedPIDs.append(pid) }
                },
                orderWindow: { windowId in
                    focusRecorder.orderedWindowIds.append(windowId)
                }
            )
        )
        controller.scheduleScratchpadStackingContinuation = { $0() }
        controller.axEventHandler.frontmostApplicationPIDProvider = { focusRecorder.frontmostPID }
        let monitor = testMonitor ?? Monitor(
            id: .init(displayId: 971_901),
            displayId: 971_901,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false,
            name: "ScratchpadReveal"
        )
        controller.layoutRefreshController.fastFrameProvider = { _, _ in
            CGRect(x: 120, y: 80, width: 900, height: 620)
        }
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        return Fixture(
            controller: controller,
            monitor: monitor,
            workspaceId: workspaceId,
            focusRecorder: focusRecorder
        )
    }

    @discardableResult
    private func addFloatingWindow(
        pid: pid_t,
        windowId: Int,
        to fixture: Fixture
    ) -> WindowToken {
        let token = fixture.controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: fixture.workspaceId,
            mode: .floating
        )
        fixture.controller.workspaceManager.setFloatingState(
            FloatingState(
                lastFrame: CGRect(x: 120, y: 80, width: 900, height: 620),
                normalizedOrigin: CGPoint(x: 0.05, y: 0.05),
                referenceMonitorId: fixture.monitor.id,
                restoreToFloating: true
            ),
            for: token
        )
        return token
    }

    private func addTilingWindow(
        pid: pid_t,
        windowId: Int,
        to fixture: Fixture,
        workspaceId: WorkspaceDescriptor.ID? = nil
    ) -> WindowToken {
        fixture.controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId ?? fixture.workspaceId,
            mode: .tiling
        )
    }

    private func startIntake(in fixture: Fixture) {
        let controller = fixture.controller
        let recorder = fixture.focusRecorder
        controller.factResolver.factProvider = { [weak controller] pid in
            recorder.focusedTokenByPID[pid]
                .flatMap { controller?.workspaceManager.entry(for: $0)?.axRef }
                .map { FocusedWindowFact(axRef: $0, isFullscreen: false, isSystemModalSurface: false) }
        }
        controller.axEventHandler.windowIsOnScreenProvider = { !recorder.offScreenWindowIds.contains($0) }
        controller.axEventHandler.applicationIsTerminatedProvider = { recorder.endedPIDs.contains($0) }
        controller.hasStartedServices = true
        controller.eventIntake.open(sink: controller.eventInterpreter)
        addTeardownBlock { @MainActor in
            controller.eventIntake.close()
            controller.deadlineWheel.stop()
            controller.layoutRefreshController.resetState()
            controller.hasStartedServices = false
        }
    }

    private func verifyQuitApp(in fixture: Fixture) {
        guard let recovery = fixture.controller.intentLedger.openAppTerminationFocusRecovery(),
              case .verifying = recovery.payload.phase
        else { return }
        fixture.controller.deadlineWheel.cancel(intentId: recovery.intent.id)
        fixture.controller.axEventHandler.handleIntentExpired(recovery.intent.id)
        fixture.controller.eventIntake.drainNow()
    }

    private func bringForward(_ token: WindowToken, in fixture: Fixture) {
        fixture.focusRecorder.frontmostPID = token.pid
        fixture.focusRecorder.focusedTokenByPID[token.pid] = token
        fixture.focusRecorder.focusedWindowIds.removeAll()
        XCTAssertTrue(fixture.controller.eventIntake.enqueue(.application(.activated(pid: token.pid))))
        drainIntake(in: fixture)
    }

    private func changeFocusedWindow(to token: WindowToken, in fixture: Fixture) {
        fixture.focusRecorder.frontmostPID = token.pid
        fixture.focusRecorder.focusedTokenByPID[token.pid] = token
        XCTAssertTrue(fixture.controller.eventIntake.enqueue(
            .axWindow(.focusedWindowChanged(pid: token.pid, callbackGeneration: nil))
        ))
        drainIntake(in: fixture)
    }

    private func drainIntake(in fixture: Fixture) {
        while fixture.controller.eventIntake.hasPendingEvents {
            fixture.controller.eventIntake.drainNow()
        }
    }

    private func blockLayoutRefresh(_ fixture: Fixture) throws -> Task<Void, Never> {
        try LayoutRefreshTestSupport.block(fixture.controller, in: fixture.workspaceId, reason: .layoutCommand)
    }

    private func unblockLayoutRefresh(
        _ fixture: Fixture,
        blocker: Task<Void, Never>
    ) {
        LayoutRefreshTestSupport.unblock(fixture.controller, blocker: blocker)
    }

    private func assign(
        _ token: WindowToken,
        to index: ScratchpadIndex,
        in fixture: Fixture
    ) -> ExternalCommandResult {
        let manager = fixture.controller.workspaceManager
        _ = manager.cancelCurrentManagedFocusRequest()
        XCTAssertTrue(
            manager.setManagedFocus(
                token,
                in: manager.workspace(for: token) ?? fixture.workspaceId,
                onMonitor: fixture.monitor.id
            )
        )
        return fixture.controller.assignFocusedWindowToScratchpad(index)
    }

    private func completeReveal(
        _ token: WindowToken,
        in fixture: Fixture,
        transactionId explicitTransactionId: UInt64? = nil,
        failureReason: AXFrameWriteFailureReason? = nil,
        completeFronting: Bool = true
    ) throws {
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        let reference = try XCTUnwrap(entry.axRef)
        let transactionId = try explicitTransactionId ?? XCTUnwrap(
            fixture.controller.layoutRefreshController.pendingRevealTransactionId(forWindowId: token.windowId)
        )
        let targetFrame = CGRect(x: 120, y: 80, width: 900, height: 620)
        fixture.controller.layoutRefreshController.completePendingRevealTransaction(
            with: AXFrameApplyResult(
                pid: entry.pid,
                windowId: entry.windowId,
                expectedWindow: reference,
                targetFrame: targetFrame,
                currentFrameHint: nil,
                writeResult: AXFrameWriteResult(
                    observedFrame: failureReason == nil ? targetFrame : nil,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: failureReason
                )
            ),
            transactionId: transactionId
        )
        if completeFronting {
            try completeScratchpadFronting(in: fixture)
        }
    }

    private func confirmScratchpadFrontingStage(
        _ token: WindowToken,
        source: ActivationEventSource = .workspaceDidActivateApplication,
        in fixture: Fixture
    ) throws {
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, token)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry,
            isWorkspaceActive: true,
            appFullscreen: false,
            source: source,
            activeRequestId: request.requestId
        )
    }

    private func focusByUser(_ token: WindowToken, in fixture: Fixture) throws {
        fixture.focusRecorder.frontmostPID = token.pid
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry,
            isWorkspaceActive: true,
            appFullscreen: false,
            source: .focusedWindowChanged,
            origin: .external
        )
        XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, token)
    }

    private func completeScratchpadFronting(in fixture: Fixture) throws {
        var awaitingActivation = Set(fixture.controller.workspaceManager.allEntries().map(\.token))
        while let request = fixture.controller.intentLedger.activeManagedRequest {
            guard awaitingActivation.remove(request.token) != nil else {
                return XCTFail("Scratchpad fronting asked for \(request.token) again after its activation")
            }
            try confirmScratchpadFrontingStage(request.token, in: fixture)
        }
    }
}

@MainActor
func addBackdrop(numbered number: Int, over area: CGRect, to controller: WMController) -> () -> Void {
    let surfaceId = "scratchpad-backdrop-test"
    controller.ownedWindowRegistry.registerWindowNumber(
        surfaceId: surfaceId,
        policy: SurfacePolicy(
            kind: .scratchpadBackdrop, hitTestPolicy: .passthrough, capturePolicy: .excluded,
            suppressesManagedFocusRecovery: false
        ),
        windowNumber: number, frameProvider: { area }, visibilityProvider: { true }
    )
    controller.surfaceReconciler.scratchpadBackdropAreas = [.init(frame: area, windowNumber: number)]
    return {
        controller.ownedWindowRegistry.unregister(surfaceId: surfaceId)
        controller.surfaceReconciler.scratchpadBackdropAreas = []
    }
}
