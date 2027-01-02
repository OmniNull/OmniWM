// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import OmniWMScriptHost
import OmniWMShellCore
import XCTest

@MainActor
final class WorkspaceBarActionsTests: XCTestCase {
    struct Fixture {
        let controller: WMController
        let mainMonitor: Monitor
        let sideMonitor: Monitor
        let ws1: WorkspaceDescriptor.ID
        let ws2: WorkspaceDescriptor.ID
        let ws3: WorkspaceDescriptor.ID
    }

    func testMoveAllWindowsExplainsAConflictWithoutMovingAnyWindows() throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let available = try addWindow(pid: 700_001, windowId: 1, to: fixture.ws1, fixture: fixture)
        let minimized = try addWindow(pid: 700_002, windowId: 2, to: fixture.ws1, fixture: fixture)
        XCTAssertTrue(manager.setWindowMinimized(true, token: minimized.id))
        let bounds = NSScreen.screens.reduce(CGRect.zero) { $0.union($1.frame) }
        controller.currentMouseLocation = {
            CGPoint(x: bounds.maxX + bounds.width, y: bounds.minY - bounds.height)
        }
        let notice = controller.commandHandler.scriptNotice
        defer { notice.dismissalTimer?.fire() }
        XCTAssertNil(notice.text)

        controller.performWorkspaceBarMenuAction(
            .moveAllWindows(from: fixture.ws1, to: fixture.ws2), barMonitorId: fixture.mainMonitor.id
        )

        XCTAssertEqual(
            notice.text,
            "No windows moved. Check for hidden, minimized or full-screen windows and finish any drag."
        )
        XCTAssertNotNil(notice.dismissalTimer)
        XCTAssertEqual(manager.workspace(for: available.id), fixture.ws1)
        XCTAssertEqual(manager.workspace(for: minimized.id), fixture.ws1)
        XCTAssertTrue(manager.entries(in: fixture.ws2).isEmpty)
    }

    func testShellLogoAndWorkspacesRouteWheelStepsToTheirDisplayWithoutANativeIcon() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let bar = controller.workspaceBarManager
        bar.controller = controller
        controller.settings.statusBar.enabled = false
        controller.settings.hiddenBar.enabled = false
        controller.settings.workspaceBar.hideEmptyWorkspaces = false
        controller.settings.workspaces.switchWrapAround = false
        let statusBar = try makeShellStatusBar(controller)
        defer { statusBar.cleanup() }
        let logo = try ShellRenderedWidget("omniwm")
        let strip = try ShellRenderedWidget("workspaces")
        let key = ShellBarKey(monitor: fixture.mainMonitor.id)
        let data = ShellBarData(workspaces: [
            ShellBarWorkspace(id: "1", name: "1", focused: true, windows: []),
            ShellBarWorkspace(id: "2", name: "2", focused: false, windows: [])
        ])
        logo.render(data)
        strip.render(data)
        bar.connectWorkspaceScroll(to: logo.surface.view, widget: "omniwm", key: key)
        bar.connectWorkspaceScroll(to: strip.surface.view, widget: "workspaces", key: key)
        controller.statusBarController = statusBar
        statusBar.setup()
        XCTAssertNil(statusBar.statusButton)
        XCTAssertTrue(manager.setInteractionMonitor(fixture.sideMonitor.id))
        let actions = controller.userActionCount
        let event = StatusWheelEvent()
        event.y = -1
        logo.surface.view.scrollWheel(with: event)
        XCTAssertEqual(manager.activeWorkspace(on: key.monitor)?.id, fixture.ws2)
        event.inverted = true
        strip.surface.view.scrollWheel(with: event)
        XCTAssertEqual(manager.activeWorkspace(on: key.monitor)?.id, fixture.ws1)
        XCTAssertEqual(manager.activeWorkspace(on: fixture.sideMonitor.id)?.id, fixture.ws3)
        XCTAssertEqual(controller.userActionCount, actions + 2)
        event.inverted = false
        event.precise = true
        event.y = -niriWheelScrollTickAmount / 2
        strip.surface.view.scrollWheel(with: event)
        XCTAssertEqual(manager.activeWorkspace(on: key.monitor)?.id, fixture.ws1)
        strip.surface.view.scrollWheel(with: event)
        XCTAssertEqual(manager.activeWorkspace(on: key.monitor)?.id, fixture.ws2)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
    }

    private func makeShellStatusBar(_ controller: WMController) throws -> StatusBarController {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return StatusBarController(
            settings: controller.settings, controller: controller, hiddenBarController: controller.hiddenBarController,
            statusItemDefaults: defaults, communityService: CommunityCatalogService()
        )
    }

    func testShellWorkspaceWheelLeavesOtherInputAndWidgetActionsAlone() throws {
        let fixture = try makeFixture(followsFocus: false)
        let bar = fixture.controller.workspaceBarManager
        let key = ShellBarKey(monitor: fixture.mainMonitor.id)
        let volume = try ShellRenderedWidget("volume")
        volume.set("volume") { $0.number(40) }
        volume.render(ShellBarData())
        let surface = volume.surface
        bar.connectWorkspaceScroll(to: surface.view, widget: "volume", key: key)
        XCTAssertNil(surface.onWorkspaceScroll)
        bar.connectWorkspaceScroll(
            to: surface.view, widget: "omniwm", key: ShellBarKey(monitor: key.monitor, placement: .island)
        )
        XCTAssertNil(surface.onWorkspaceScroll)
        surface.onWorkspaceScroll = { _, _ in
            XCTFail("The widget's own scroll handler takes precedence")
            return false
        }
        let center = CGPoint(x: surface.size.width / 2, y: surface.size.height / 2)
        var event = ShellEvent(button: .none)
        event.dy = -1
        XCTAssertTrue(surface.scroll(at: center, event: event))
        XCTAssertEqual(volume.actions.count, 1)

        let logo = try ShellRenderedWidget("omniwm")
        logo.render(ShellBarData())
        var steps = [CGFloat]()
        logo.surface.onWorkspaceScroll = { delta, _ in
            steps.append(delta)
            return true
        }
        event.phase = .changed
        _ = logo.surface.scroll(at: .zero, event: event)
        event.phase = nil
        event.momentum = .changed
        _ = logo.surface.scroll(at: .zero, event: event)
        event.momentum = .none
        event.option = true
        _ = logo.surface.scroll(at: .zero, event: event)
        event.option = false
        event.dx = event.dy
        _ = logo.surface.scroll(at: .zero, event: event)
        XCTAssertTrue(steps.isEmpty)
        event.dx = 0
        XCTAssertTrue(logo.surface.scroll(at: .zero, event: event))
        XCTAssertEqual(steps, [-event.dy])
    }

    func testStatusItemScrollOnlyCountsSuccessfulStepsAndClearsFocusOnEmptyWorkspaces() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let navigation = controller.workspaceNavigationHandler
        controller.settings.workspaces.switchWrapAround = false
        controller.settings.workspaceBar.hideEmptyWorkspaces = false
        let first = try addWindow(pid: 700_093, windowId: 93, to: fixture.ws1, fixture: fixture)
        try select(first, in: fixture.ws1, fixture: fixture)
        XCTAssertNotNil(controller.focusWindow(first.id))
        let actions = controller.userActionCount

        XCTAssertFalse(navigation.scrollStatusItem(by: -1, on: fixture.mainMonitor.id))
        XCTAssertEqual(controller.userActionCount, actions)
        XCTAssertEqual(manager.selectedManagedToken, first.id)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, first.id)
        XCTAssertTrue(navigation.scrollStatusItem(by: 1, on: fixture.mainMonitor.id))
        XCTAssertEqual(controller.userActionCount, actions + 1)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        XCTAssertEqual(manager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws2)
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
        XCTAssertNil(manager.nativeManagedFocusToken)
        XCTAssertNil(manager.selectedManagedToken)
        XCTAssertEqual(manager.lastFocusedToken(in: fixture.ws1), first.id)
    }

    func testStatusItemScrollDoesNotOverrideANewerFocusOnAnotherDisplay() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let first = try addWindow(pid: 700_094, windowId: 94, to: fixture.ws1, fixture: fixture)
        _ = try addWindow(pid: 700_095, windowId: 95, to: fixture.ws2, fixture: fixture)
        let newer = try addWindow(pid: 700_096, windowId: 96, to: fixture.ws3, fixture: fixture)
        try select(first, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(controller.workspaceNavigationHandler.scrollStatusItem(by: 1, on: fixture.mainMonitor.id))
        _ = controller.workspaceManager.setInteractionMonitor(fixture.sideMonitor.id)
        XCTAssertNotNil(controller.focusWindow(newer.id))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        XCTAssertEqual(controller.workspaceManager.interactionMonitorId, fixture.sideMonitor.id)
        XCTAssertEqual(controller.intentLedger.activeManagedRequest?.token, newer.id)
    }

    func testStatusItemScrollKeepsThePointerOverTheButtonWhenFocusChanges() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        controller.setMoveMouseToFocusedWindow(true)
        let first = try addWindow(pid: 700_091, windowId: 91, to: fixture.ws1, fixture: fixture)
        let second = try addWindow(pid: 700_092, windowId: 92, to: fixture.ws2, fixture: fixture)
        try select(first, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(controller.workspaceNavigationHandler.scrollStatusItem(by: 1, on: fixture.mainMonitor.id))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)

        let request = try XCTUnwrap(controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, second.id)
        XCTAssertFalse(controller.intentLedger.allowsMouseToFocusedWarp(for: second.id))
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: fixture.sideMonitor.id)?.id, fixture.ws3)
    }

    func testMenuMoveOfAnUnfocusedWindowHonorsTheFollowSettingWithoutWarping() async throws {
        for followsFocus in [false, true] {
            let fixture = try makeFixture(followsFocus: followsFocus)
            let manager = fixture.controller.workspaceManager
            let neighbor = try addWindow(pid: 700_003, windowId: 3, to: fixture.ws1, fixture: fixture)
            let moved = try addWindow(pid: 700_002, windowId: 2, to: fixture.ws1, fixture: fixture)
            let focused = try addWindow(pid: 700_001, windowId: 1, to: fixture.ws1, fixture: fixture)
            try select(focused, in: fixture.ws1, fixture: fixture)
            let focusedNode = try XCTUnwrap(fixture.controller.niriEngine?.findNode(for: focused, in: fixture.ws1))

            fixture.controller.performWorkspaceBarMenuAction(
                .moveWindowsToWorkspace([moved.id], fixture.ws2),
                barMonitorId: fixture.mainMonitor.id
            )
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

            XCTAssertEqual(manager.workspace(for: moved.id), fixture.ws2)
            XCTAssertEqual(manager.workspace(for: neighbor.id), fixture.ws1)
            if followsFocus {
                XCTAssertEqual(manager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws2)
                let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(request.token, moved.id)
                XCTAssertEqual(request.origin, .pointerSelection)
            } else {
                XCTAssertEqual(manager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws1)
                XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
                XCTAssertEqual(manager.selectedManagedToken, focused.id)
                XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, focusedNode.id)
            }
        }
    }

    func testMovingAnInactiveWorkspaceIntoTheCurrentOneKeepsTheResidentFocused() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let manager = fixture.controller.workspaceManager
        let resident = try addWindow(pid: 700_051, windowId: 51, to: fixture.ws1, fixture: fixture)
        let moved = try addWindow(pid: 700_052, windowId: 52, to: fixture.ws2, fixture: fixture)
        try select(resident, in: fixture.ws1, fixture: fixture)
        let selection = manager.niriViewportState(for: fixture.ws1).selectedNodeId

        fixture.controller.performWorkspaceBarMenuAction(
            .moveAllWindows(from: fixture.ws2, to: fixture.ws1), barMonitorId: fixture.mainMonitor.id
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(manager.workspace(for: moved.id), fixture.ws1)
        XCTAssertEqual(manager.selectedManagedToken, resident.id)
        XCTAssertEqual(manager.niriViewportState(for: fixture.ws1).selectedNodeId, selection)
        XCTAssertNil(fixture.controller.intentLedger.activeManagedRequest)
    }

    func testMenuMoveOfTheFocusedWindowRefocusesTheSourceWithoutWarping() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let neighbor = try addWindow(pid: 700_004, windowId: 4, to: fixture.ws1, fixture: fixture)
        let focused = try addWindow(pid: 700_005, windowId: 5, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)

        fixture.controller.performWorkspaceBarMenuAction(
            .moveWindowsToWorkspace([focused.id], fixture.ws2),
            barMonitorId: fixture.mainMonitor.id
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: focused.id), fixture.ws2)
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, neighbor.id)
        XCTAssertEqual(request.origin, .pointerSelection)
    }

    func testShiftClickMovesTheSelectedWindow() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let focused = try addWindow(pid: 700_011, windowId: 1, to: fixture.ws1, fixture: fixture)
        let other = try addWindow(pid: 700_012, windowId: 2, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(
            fixture.controller.workspaceNavigationHandler
                .moveFocusedWindowFromBar(toWorkspaceId: fixture.ws2)
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: focused.id), fixture.ws2)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: other.id), fixture.ws1)
    }

    func testMoveToMonitorTargetsThatMonitorsActiveWorkspace() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let focused = try addWindow(pid: 700_021, windowId: 1, to: fixture.ws1, fixture: fixture)
        let moved = try addWindow(pid: 700_022, windowId: 2, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)

        fixture.controller.performWorkspaceBarMenuAction(
            .moveWindowsToMonitor([moved.id], fixture.sideMonitor.id),
            barMonitorId: fixture.mainMonitor.id
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: moved.id), fixture.ws3)
    }

    func testMenuAndDropMoveEveryGroupedWindow() async throws {
        for drop in [false, true] {
            let fixture = try makeFixture(followsFocus: false)
            let first = try addWindow(
                pid: drop ? 700_078 : 700_031,
                windowId: drop ? 8 : 1,
                to: fixture.ws1,
                fixture: fixture
            )
            let second = try addWindow(
                pid: drop ? 700_078 : 700_031,
                windowId: drop ? 9 : 2,
                to: fixture.ws1,
                fixture: fixture
            )
            let anchor = try addWindow(pid: 700_032, windowId: 3, to: fixture.ws1, fixture: fixture)
            try select(anchor, in: fixture.ws1, fixture: fixture)
            let destination = drop ? fixture.ws3 : fixture.ws2
            if drop {
                XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
                    .moveToWorkspace(fixture.ws3),
                    source: .init(
                        tokens: [first.id, second.id],
                        workspaceId: fixture.ws1,
                        isFloating: false
                    )
                ))
            } else {
                fixture.controller.performWorkspaceBarMenuAction(
                    .moveWindowsToWorkspace([first.id, second.id], fixture.ws2),
                    barMonitorId: fixture.mainMonitor.id
                )
            }
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            let manager = fixture.controller.workspaceManager
            XCTAssertEqual(manager.workspace(for: first.id), destination)
            XCTAssertEqual(manager.workspace(for: second.id), destination)
            XCTAssertEqual(manager.workspace(for: anchor.id), fixture.ws1)
        }
    }

    func testMoveWorkspaceToMonitorByIdentifier() async throws {
        let fixture = try makeFixture(followsFocus: false)

        fixture.controller.performWorkspaceBarMenuAction(
            .moveWorkspaceToMonitor(fixture.ws2, fixture.sideMonitor.id),
            barMonitorId: fixture.mainMonitor.id
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(fixture.controller.workspaceManager.monitorId(for: fixture.ws2), fixture.sideMonitor.id)
    }

    func testRenameAndLayoutApplyOnlyToConfiguredWorkspaces() throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller

        XCTAssertEqual(controller.setWorkspaceDisplayName("Mail", forWorkspaceNamed: "2"), .executed)
        XCTAssertEqual(controller.settings.workspaces.displayName(for: "2"), "Mail")
        XCTAssertEqual(controller.setWorkspaceDisplayName("Mail", forWorkspaceNamed: "2"), .noChange)
        XCTAssertEqual(controller.setWorkspaceDisplayName("", forWorkspaceNamed: "2"), .executed)
        XCTAssertEqual(controller.settings.workspaces.displayName(for: "2"), "2")
        XCTAssertEqual(controller.setWorkspaceDisplayName("Mail", forWorkspaceNamed: "9"), .notFound)

        controller.performWorkspaceBarMenuAction(
            .setLayout(fixture.ws2, .dwindle),
            barMonitorId: fixture.mainMonitor.id
        )
        XCTAssertEqual(controller.workspaceManager.activeLayoutKind(for: fixture.ws2), .dwindle)

        let dynamic = try XCTUnwrap(controller.workspaceManager.createDynamicWorkspace(
            named: "8",
            on: fixture.mainMonitor.id
        ))
        XCTAssertEqual(controller.workspaceBarWorkspaceMenuTarget(for: dynamic.id)?.isConfigured, false)
        XCTAssertEqual(controller.workspaceBarWorkspaceMenuTarget(for: fixture.ws2)?.isConfigured, true)

        _ = controller.workspaceManager.focusWorkspace(id: dynamic.id)
        XCTAssertEqual(controller.activeWorkspace()?.id, dynamic.id)
        XCTAssertEqual(controller.renameActiveWorkspace(), .notFound)
    }

    func testToggleFloatingAndScratchpadAssignmentTargetTheClickedWindow() throws {
        let fixture = try makeFixture(followsFocus: false)
        let manager = fixture.controller.workspaceManager
        let focused = try addWindow(pid: 700_041, windowId: 700_141, to: fixture.ws1, fixture: fixture)
        let floated = try addWindow(pid: 700_042, windowId: 700_142, to: fixture.ws1, fixture: fixture)
        let assigned = try addWindow(pid: 700_043, windowId: 700_143, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)
        fixture.controller.axManager.confirmFrameWrite(
            for: assigned.id.windowId,
            frame: CGRect(x: 100, y: 100, width: 600, height: 400)
        )

        fixture.controller.performWorkspaceBarMenuAction(
            .toggleFloating(floated.id),
            barMonitorId: fixture.mainMonitor.id
        )
        XCTAssertEqual(manager.manualLayoutOverride(for: floated.id), .forceFloat)
        XCTAssertNil(manager.manualLayoutOverride(for: focused.id))

        fixture.controller.performWorkspaceBarMenuAction(
            .assignToScratchpad(assigned.id, 3),
            barMonitorId: fixture.mainMonitor.id
        )
        XCTAssertEqual(manager.scratchpadIndex(for: assigned.id), 3)
        XCTAssertNil(manager.scratchpadIndex(for: focused.id))
    }

    func testMarkActionsTargetTheClickedWindowAndRemoveOnlyTheChosenMark() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let focused = try addWindow(pid: 700_046, windowId: 700_146, to: fixture.ws1, fixture: fixture)
        let clicked = try addWindow(pid: 700_047, windowId: 700_147, to: fixture.ws2, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        let initialTarget = try XCTUnwrap(controller.workspaceBarWindowMenuTarget(for: clicked.id, title: "Clicked"))
        XCTAssertTrue(initialTarget.canMark)
        XCTAssertFalse(initialTarget.hasMarks)

        controller.commandHandler.requestWindowMarkName = { "work" }
        controller.performWorkspaceBarMenuAction(.windowMark(clicked.id, .set), barMonitorId: fixture.mainMonitor.id)
        controller.commandHandler.requestWindowMarkName = { "later" }
        controller.performWorkspaceBarMenuAction(.windowMark(clicked.id, .set), barMonitorId: fixture.mainMonitor.id)

        XCTAssertEqual(controller.windowMarkRegistry.names(for: clicked.id), ["later", "work"])
        XCTAssertTrue(controller.windowMarkRegistry.names(for: focused.id).isEmpty)
        XCTAssertEqual(controller.workspaceBarWindowMenuTarget(for: clicked.id, title: "Clicked")?.hasMarks, true)

        controller.commandHandler.chooseWindowMarkNameToRemove = { names in
            XCTAssertEqual(names, ["later", "work"])
            return "work"
        }
        controller.performWorkspaceBarMenuAction(.windowMark(clicked.id, .remove), barMonitorId: fixture.mainMonitor.id)

        XCTAssertEqual(controller.windowMarkRegistry.names(for: clicked.id), ["later"])
        XCTAssertEqual(controller.workspaceManager.selectedManagedToken, focused.id)
        XCTAssertEqual(controller.workspaceManager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws1)
        XCTAssertNil(controller.intentLedger.activeManagedRequest)
    }

    func testAssigningTheFocusedWindowToAScratchpadRecoversFocusWithoutWarping() throws {
        let fixture = try makeFixture(followsFocus: false)
        let neighbor = try addWindow(pid: 700_044, windowId: 700_144, to: fixture.ws1, fixture: fixture)
        let focused = try addWindow(pid: 700_045, windowId: 700_145, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)
        fixture.controller.axManager.confirmFrameWrite(
            for: focused.id.windowId,
            frame: CGRect(x: 100, y: 100, width: 600, height: 400)
        )

        fixture.controller.performWorkspaceBarMenuAction(
            .assignToScratchpad(focused.id, 2),
            barMonitorId: fixture.mainMonitor.id
        )

        XCTAssertEqual(fixture.controller.workspaceManager.scratchpadIndex(for: focused.id), 2)
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, neighbor.id)
        XCTAssertEqual(request.origin, .pointerSelection)
    }

    func testSummonAnchorPrefersTheFocusedWindowThenTheRememberedOne() throws {
        let fixture = try makeFixture(followsFocus: false)
        let focused = try addWindow(pid: 700_051, windowId: 1, to: fixture.ws1, fixture: fixture)
        let other = try addWindow(pid: 700_052, windowId: 2, to: fixture.ws2, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)

        XCTAssertEqual(fixture.controller.summonAnchorToken(in: fixture.ws1), focused.id)
        XCTAssertNil(fixture.controller.summonAnchorToken(in: fixture.ws2))
        _ = fixture.controller.workspaceManager.rememberFocus(other.id, in: fixture.ws2)
        XCTAssertEqual(fixture.controller.summonAnchorToken(in: fixture.ws2), other.id)

        let target = try XCTUnwrap(fixture.controller.workspaceBarWindowMenuTarget(for: other.id, title: "Other"))
        XCTAssertTrue(target.canSummon)
        let anchorTarget = try XCTUnwrap(
            fixture.controller.workspaceBarWindowMenuTarget(for: focused.id, title: "Focused")
        )
        XCTAssertFalse(anchorTarget.canSummon)
    }

    func testMenuFactsListEveryMonitorsWorkspacesAndScratchpadSlots() throws {
        let fixture = try makeFixture(followsFocus: false)
        let focused = try addWindow(pid: 700_061, windowId: 1, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)

        let facts = fixture.controller.workspaceBarMenuFacts()

        XCTAssertEqual(facts.displays.map(\.id), [fixture.mainMonitor.id, fixture.sideMonitor.id])
        XCTAssertEqual(facts.displays.first?.workspaces.map(\.id), [fixture.ws1, fixture.ws2])
        XCTAssertEqual(facts.displays.last?.workspaces.map(\.id), [fixture.ws3])
        XCTAssertEqual(facts.focusedWindowWorkspaceId, fixture.ws1)
        XCTAssertEqual(facts.scratchpadSlots.map(\.index.rawValue), Array(ScratchpadIndex.range))
    }

    func testDroppingASingleColumnInAGapReordersTheColumnAndFocusesIt() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let first = try addWindow(pid: 700_071, windowId: 1, to: fixture.ws1, fixture: fixture)
        let second = try addWindow(pid: 700_072, windowId: 2, to: fixture.ws1, fixture: fixture)
        let third = try addWindow(pid: 700_073, windowId: 3, to: fixture.ws1, fixture: fixture)
        try select(second, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriMoveColumn(fixture.ws1, oneBasedIndex: 3),
            source: .init(tokens: [first.id], workspaceId: fixture.ws1, isFloating: false)
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[second.id], [third.id], [first.id]])
        let request = try XCTUnwrap(fixture.controller.intentLedger.activeManagedRequest)
        XCTAssertEqual(request.token, first.id)
        XCTAssertEqual(request.origin, .pointerSelection)
    }

    func testColumnMoveUsesProjectedIndicesAroundExcludedColumns() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let first = try addWindow(pid: 700_081, windowId: 12, to: fixture.ws1, fixture: fixture)
        let excluded = try addWindow(pid: 700_082, windowId: 13, to: fixture.ws1, fixture: fixture)
        let last = try addWindow(pid: 700_083, windowId: 14, to: fixture.ws1, fixture: fixture)
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        fixture.controller.workspaceManager.withEngineMutationScope(in: fixture.ws1) {
            engine.setProjectionExclusions([excluded.id], in: fixture.ws1)
        }
        let layout = fixture.controller.workspaceBarDropLayout(for: fixture.ws1)
        XCTAssertEqual(layout.columnCount, 2)
        XCTAssertEqual(layout.placements[last.id]?.column, 1)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriMoveColumn(fixture.ws1, oneBasedIndex: 2),
            source: .init(tokens: [first.id], workspaceId: fixture.ws1, isFloating: false)
        ))

        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[excluded.id], [last.id], [first.id]])
    }

    func testDroppingOntoAnIconStacksAndAGapSplitsTheStackAgain() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let first = try addWindow(pid: 700_074, windowId: 4, to: fixture.ws1, fixture: fixture)
        let second = try addWindow(pid: 700_075, windowId: 5, to: fixture.ws1, fixture: fixture)
        try select(second, in: fixture.ws1, fixture: fixture)
        let source = WorkspaceBarDragSource(tokens: [first.id], workspaceId: fixture.ws1, isFloating: false)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriStack(fixture.ws1, target: second.id, position: .after),
            source: source
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[first.id, second.id]])

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(.niriNewColumn(fixture.ws1, gap: 0), source: source))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[first.id], [second.id]])
    }

    func testDwindleDropSwapsTheTwoTiles() async throws {
        let fixture = try makeFixture(followsFocus: false)
        fixture.controller.performWorkspaceBarMenuAction(
            .setLayout(fixture.ws2, .dwindle),
            barMonitorId: fixture.mainMonitor.id
        )
        let first = try addWindow(pid: 700_076, windowId: 6, to: fixture.ws2, fixture: fixture)
        let second = try addWindow(pid: 700_077, windowId: 7, to: fixture.ws2, fixture: fixture)
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        let before = try XCTUnwrap(engine.root(for: fixture.ws2)).collectAllWindows()

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .dwindleSwap(fixture.ws2, target: second.id),
            source: .init(tokens: [first.id], workspaceId: fixture.ws2, isFloating: false)
        ))

        XCTAssertEqual(try XCTUnwrap(engine.root(for: fixture.ws2)).collectAllWindows(), before.reversed())
    }

    func testDroppingIntoAnotherNiriRowInsertsAtThatPosition() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let moved = try addWindow(pid: 700_084, windowId: 15, to: fixture.ws1, fixture: fixture)
        let stayed = try addWindow(pid: 700_085, windowId: 16, to: fixture.ws1, fixture: fixture)
        let target = try addWindow(pid: 700_086, windowId: 17, to: fixture.ws2, fixture: fixture)
        try select(stayed, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriStack(fixture.ws2, target: target.id, position: .before),
            source: .init(tokens: [moved.id], workspaceId: fixture.ws1, isFloating: false)
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(try columnTokens(in: fixture.ws2, fixture: fixture), [[target.id, moved.id]])
        XCTAssertEqual(fixture.controller.workspaceManager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws1)
        XCTAssertEqual(fixture.controller.workspaceManager.selectedManagedToken, stayed.id)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriNewColumn(fixture.ws1, gap: 0),
            source: .init(tokens: [moved.id], workspaceId: fixture.ws2, isFloating: false)
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[moved.id], [stayed.id]])
    }

    func testDroppingADwindleWindowIntoANiriRowWaitsForAdmission() async throws {
        let fixture = try makeFixture(followsFocus: false)
        fixture.controller.performWorkspaceBarMenuAction(
            .setLayout(fixture.ws2, .dwindle),
            barMonitorId: fixture.mainMonitor.id
        )
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        let niriWindow = try addWindow(pid: 700_087, windowId: 18, to: fixture.ws1, fixture: fixture)
        let dwindleWindow = try addWindow(pid: 700_088, windowId: 19, to: fixture.ws2, fixture: fixture)
        try select(niriWindow, in: fixture.ws1, fixture: fixture)

        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriNewColumn(fixture.ws1, gap: 0),
            source: .init(tokens: [dwindleWindow.id], workspaceId: fixture.ws2, isFloating: false)
        ))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)

        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: dwindleWindow.id), fixture.ws1)
        XCTAssertEqual(try columnTokens(in: fixture.ws1, fixture: fixture), [[dwindleWindow.id], [niriWindow.id]])
    }

    func testDropLayoutUsesScreenRowsToRecognizeAnUnchangedStack() throws {
        let fixture = try makeFixture(followsFocus: false)
        let first = try addWindow(pid: 700_079, windowId: 10, to: fixture.ws1, fixture: fixture)
        let second = try addWindow(pid: 700_080, windowId: 11, to: fixture.ws1, fixture: fixture)
        XCTAssertTrue(fixture.controller.commitWorkspaceBarDrop(
            .niriStack(fixture.ws1, target: first.id, position: .after),
            source: .init(tokens: [second.id], workspaceId: fixture.ws1, isFloating: false)
        ))

        let layout = fixture.controller.workspaceBarDropLayout(for: fixture.ws1)

        let members = [first.id, second.id]
        XCTAssertEqual(layout.layout, .niri)
        XCTAssertEqual(layout.columnCount, 1)
        for (row, token) in members.enumerated() {
            XCTAssertEqual(layout.placements[token], .init(column: 0, row: row, columnTileCount: members.count))
        }

        let firstFrame = CGRect(origin: .zero, size: CGSize(width: 32, height: 32))
        let secondFrame = firstFrame.offsetBy(dx: firstFrame.width, dy: 0)
        let icons = zip(members, [firstFrame, secondFrame]).map { token, frame in
            WorkspaceBarDropGeometry.Icon(
                tokens: [token], frame: frame, appName: "Fixture", placement: layout.placements[token]
            )
        }
        let geometry = WorkspaceBarDropGeometry(workspaces: [
            .init(
                id: fixture.ws1, name: "Fixture", layout: layout.layout, hitFrame: firstFrame.union(secondFrame),
                icons: icons, columnCount: layout.columnCount
            )
        ])
        let source = WorkspaceBarDragSource(tokens: [first.id], workspaceId: fixture.ws1, isFloating: false)
        let justBeforeSecond = CGPoint(x: secondFrame.midX.nextDown, y: secondFrame.midY)
        let midpointOfSecond = CGPoint(x: secondFrame.midX, y: secondFrame.midY)
        XCTAssertEqual(
            WorkspaceBarDropResolver.resolve(source: source, at: justBeforeSecond, in: geometry).action,
            .noOp
        )
        XCTAssertEqual(
            WorkspaceBarDropResolver.resolve(source: source, at: midpointOfSecond, in: geometry).action,
            .niriStack(fixture.ws1, target: second.id, position: .after)
        )
    }

    func testConfiguredNiriColumnGroupsRenderAndSelectAnExactTab() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let bars = controller.workspaceBarManager
        let settings = controller.settings
        settings.workspaceBar.enabled = true
        settings.workspaceBar.deduplicateAppIcons = true
        settings.workspaceBar.hoverPreviewsEnabled = false
        controller.surfaceReconciler.controller = nil
        bars.setup(controller: controller, settings: settings)
        defer {
            bars.cleanup()
            controller.layoutRefreshController.resetState()
        }

        let workspaceId = fixture.ws2
        let firstTab = try addWindow(pid: 700_101, windowId: 101, to: workspaceId, fixture: fixture)
        let secondTab = try addWindow(pid: 700_101, windowId: 102, to: workspaceId, fixture: fixture)
        let firstStacked = try addWindow(pid: 700_102, windowId: 103, to: workspaceId, fixture: fixture)
        let secondStacked = try addWindow(pid: 700_103, windowId: 104, to: workspaceId, fixture: fixture)
        let firstStandalone = try addWindow(pid: 700_101, windowId: 105, to: workspaceId, fixture: fixture)
        let secondStandalone = try addWindow(pid: 700_101, windowId: 106, to: workspaceId, fixture: fixture)
        for (first, second) in [(firstTab, secondTab), (firstStacked, secondStacked)] {
            XCTAssertTrue(controller.commitWorkspaceBarDrop(
                .niriStack(workspaceId, target: first.id, position: .after),
                source: .init(tokens: [second.id], workspaceId: workspaceId, isFloating: false)
            ))
        }
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        let engine = try XCTUnwrap(controller.niriEngine)
        let firstNode = try XCTUnwrap(engine.findNode(for: firstTab, in: workspaceId))
        let column = try XCTUnwrap(engine.findColumn(containing: firstNode, in: workspaceId))
        manager.withEngineMutationScope(in: workspaceId) {
            engine.activateWindow(firstNode.id, in: workspaceId)
            XCTAssertTrue(engine.setColumnDisplay(
                .tabbed, for: column, in: workspaceId, motion: .disabled, orientation: .horizontal
            ))
        }
        XCTAssertEqual(manager.activeWorkspace(on: fixture.mainMonitor.id)?.id, fixture.ws1)

        let configuration = bars.shellConfiguration
        try await configuration.ensureLoaded()
        let option = "showColumnGroups"
        XCTAssertEqual(configuration.widgetSchemas["workspaces"]?.options[option]?.defaultValue, .bool(false))
        let widget = try ShellRenderedWidget("workspaces")
        bars.prepareShell(for: WorldView(controller: controller).barSurfaces(), settings: settings)
        let host = try XCTUnwrap(bars.shellHost)
        await waitForWidgetReport(of: host, "the Workspaces widget renders") {
            host.failures.isEmpty && host.slots(for: fixture.mainMonitor.id).contains { $0.id == "workspaces" }
        }
        XCTAssertFalse(host.demandsBarWindowLayout)
        let (demandChanges, demandChanged) = boundedChanges()
        let publishDemand = host.onBarWindowLayoutDemandChange
        host.onBarWindowLayoutDemandChange = { demanded in
            publishDemand?(demanded)
            demandChanged.yield()
        }

        let workspaceName = try XCTUnwrap(manager.descriptor(for: workspaceId)).name
        let standaloneIds = [firstStandalone, secondStandalone].map { id(for: $0, bars: bars) }
        let appWindowIds = [firstTab, secondTab].map { id(for: $0, bars: bars) } + standaloneIds
        let ungrouped = try renderedBarData(fixture)
        widget.render(ungrouped)
        XCTAssertTrue(renderedColumnGroups(widget).isEmpty)
        let originalApp = try XCTUnwrap(
            ungrouped.workspaces.first { $0.id == workspaceName }?
                .windows.first { $0.count == appWindowIds.count }
        )
        XCTAssertEqual(Set(originalApp.windows.map(\.id)), Set(appWindowIds))
        XCTAssertFalse(ungrouped.layoutWindowTargets)

        try await configuration.setWidgetValue(.bool(true), widget: "workspaces", key: option)
        await demandChanges.wait("the Workspaces widget requests layout window targets") { host.demandsBarWindowLayout }
        let widgetSettings = try XCTUnwrap(configuration.config.widgetSettings["workspaces"])
        XCTAssertEqual(widgetSettings.withUnsafeBufferPointer {
            omni_instance_set_value(widget.instance, "settings", $0.baseAddress, $0.count)
        }, OMNI_OK)
        var data = try renderedBarData(fixture)
        XCTAssertTrue(data.layoutWindowTargets)
        widget.set("barWindowLayout") { $0.bool(data.layoutWindowTargets) }
        let grouped = try XCTUnwrap(data.workspaces.first { $0.id == workspaceName }?.windows)
        let expectedGroups = [[firstTab, secondTab], [firstStacked, secondStacked]].map { group in
            group.map { "window \(id(for: $0, bars: bars))" }
        }
        let standalone = try XCTUnwrap(grouped.first { $0.count == standaloneIds.count })
        XCTAssertEqual(standalone.windows.map(\.id), standaloneIds)
        let secondTabId = id(for: secondTab, bars: bars)
        XCTAssertEqual(grouped.first { $0.id == secondTabId }?.windows.map(\.id), [secondTabId])
        let firstTarget = expectedGroups[0][0]
        let secondTarget = expectedGroups[0][1]
        for vertical in [true, false] {
            data.style.vertical = vertical
            widget.render(data)
            XCTAssertEqual(renderedColumnGroups(widget), expectedGroups)
            let nodes = widget.tree()
            XCTAssertTrue(
                try XCTUnwrap(nodes.first { widget.text.string($0.content.target) == firstTarget })
                    .paint.stroke.isVisible
            )
            XCTAssertFalse(
                try XCTUnwrap(nodes.first { widget.text.string($0.content.target) == secondTarget })
                    .paint.stroke.isVisible
            )
            XCTAssertTrue(
                try XCTUnwrap(
                    nodes
                        .first { widget.text.string($0.content.target) == "window \(standalone.id)" }
                )
                .content.opensPopout
            )
        }

        let button = try XCTUnwrap(widget.surface.layout.core.elements {
            $0.drag && widget.text.string($0.target) == secondTarget
        }.first)
        let frame = try XCTUnwrap(widget.surface.shownFrame(of: button))
        let point = CGPoint(x: frame.midX, y: frame.midY)
        widget.surface.press(at: point)
        widget.surface.release(at: point)
        let click = try XCTUnwrap(widget.clicks.last?.action)
        XCTAssertEqual(click, "window focus \(id(for: secondTab, bars: bars))")
        bars.performShellRequest(try XCTUnwrap(ShellRequest(click)), origin: .init(monitor: fixture.mainMonitor.id))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(column.activeWindow?.token, secondTab.id)
        XCTAssertEqual(manager.activeWorkspace(on: fixture.mainMonitor.id)?.id, workspaceId)
        widget.render(try renderedBarData(fixture))
        XCTAssertTrue(
            try XCTUnwrap(widget.tree().first { widget.text.string($0.content.target) == secondTarget })
                .paint.stroke.isVisible
        )

        let rail = try XCTUnwrap(controller.niriLayoutHandler.desiredTabRailInfos().first {
            $0.owner == .niriColumn(column.id)
        })
        XCTAssertEqual(rail.tabs.map(\.token), [firstTab.id, secondTab.id])
        for (direction, token) in [(Direction.up, firstTab.id), (.down, secondTab.id)] {
            let node = try XCTUnwrap(engine.findNode(for: token, in: workspaceId))
            XCTAssertEqual(controller.commandHandler.performCommand(.focus(direction)), .executed)
            XCTAssertEqual(manager.niriViewportState(for: workspaceId).selectedNodeId, node.id)
            XCTAssertEqual(column.activeWindow?.token, token)
        }

        manager.withEngineMutationScope(in: workspaceId) {
            engine.setProjectionExclusions([secondTab.id], in: workspaceId)
        }
        widget.render(try renderedBarData(fixture))
        XCTAssertTrue(
            try XCTUnwrap(widget.tree().first { widget.text.string($0.content.target) == firstTarget })
                .paint.stroke.isVisible
        )

        try await configuration.setWidgetValue(.bool(false), widget: "workspaces", key: option)
        await demandChanges
            .wait("the Workspaces widget releases layout window targets") { !host.demandsBarWindowLayout }
        let disabled = try renderedBarData(fixture)
        XCTAssertFalse(disabled.layoutWindowTargets)
        XCTAssertTrue(disabled.workspaces.flatMap(\.windows).allSatisfy { $0.column == nil })
        let restoredApp = try XCTUnwrap(
            disabled.workspaces.first { $0.id == workspaceName }?
                .windows.first { $0.count == appWindowIds.count }
        )
        XCTAssertEqual(Set(restoredApp.windows.map(\.id)), Set(appWindowIds))
    }

    func testVisibleContainersReachEachBarOnlyWhileAWidgetReadsThem() async throws {
        let fixture = try makeFixture(followsFocus: false, mainScale: 2)
        let controller = fixture.controller
        let bars = controller.workspaceBarManager
        let settings = controller.settings
        let reconciler = controller.surfaceReconciler
        settings.workspaceBar.enabled = true
        settings.workspaceBar.hoverPreviewsEnabled = false
        reconciler.controller = nil
        defer {
            bars.cleanup()
            controller.layoutRefreshController.resetState()
        }
        let counts = IPCVisibleContainerCounts.range
        let overrideCount = counts.upperBound
        func sideOverride(fits: Bool) -> MonitorNiriSettings {
            MonitorNiriSettings(
                monitorName: fixture.sideMonitor.name,
                monitorDisplayId: fixture.sideMonitor.displayId,
                visibleContainerCount: overrideCount,
                fitToVisibleContainerCount: fits
            )
        }
        settings.niri.update(sideOverride(fits: true), for: fixture.sideMonitor)

        func startBars(until loaded: (ShellWidgetHost) -> Bool) async throws -> ShellWidgetHost {
            bars.setup(controller: controller, settings: settings)
            try await bars.shellConfiguration.ensureLoaded()
            bars.prepareShell(for: WorldView(controller: controller).barSurfaces(), settings: settings)
            let host = try XCTUnwrap(bars.shellHost)
            await waitForWidgetReport(of: host, "the bar widgets load") { loaded(host) }
            return host
        }

        func barData() throws -> (main: ShellBarData, side: ShellBarData) {
            bars.prepareShell(for: WorldView(controller: controller).barSurfaces(), settings: settings)
            let host = try XCTUnwrap(bars.shellHost)
            return try (
                XCTUnwrap(host.bars.first { $0.key.monitor == fixture.mainMonitor.id }?.value),
                XCTUnwrap(host.bars.first { $0.key.monitor == fixture.sideMonitor.id }?.value)
            )
        }

        let defaultHost = try await startBars { host in
            !host.widgets.isEmpty && host.widgets.values.allSatisfy { $0.package != nil }
        }
        XCTAssertFalse(defaultHost.demandsVisibleContainers)
        XCTAssertTrue(controller.setVisibleContainerCount(counts.upperBound - 1))
        var data = try barData()
        XCTAssertEqual(data.main.scale, 2)
        XCTAssertEqual(data.side.scale, 1)
        XCTAssertNil(data.main.visibleContainers)
        XCTAssertNil(data.side.visibleContainers)
        bars.cleanup()

        let source = try ShellContextDataExample.visibleContainersWidget()
        let shell = ShellWidgetHost.shellDirectory(in: settings.settingsFileURL.deletingLastPathComponent())
        let widgetDirectory = shell.appendingPathComponent("widgets/visible-containers", isDirectory: true)
        try FileManager.default.createDirectory(at: widgetDirectory, withIntermediateDirectories: true)
        try Data(source.utf8).write(to: widgetDirectory.appendingPathComponent("init.luau"))
        let profile = "return { profiles = { default = { trailing = { \"visible-containers\" } } } }\n"
        try Data(profile.utf8).write(to: shell.appendingPathComponent("shell.luau"))
        _ = try await startBars { $0.demandsVisibleContainers }
        XCTAssertTrue(controller.visibleContainersDemanded)
        reconciler.reconcileNow()

        let widget = try ShellRenderedWidget(name: "visible-containers", source: source)
        for count in counts.reversed() {
            if controller.setVisibleContainerCount(count) {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(reconciler.pendingReconcileScope), .bordersAndBars)
                reconciler.reconcileNow()
            }
            data = try barData()
            XCTAssertEqual(data.main.visibleContainers, count)
            XCTAssertEqual(data.side.visibleContainers, overrideCount)
            let delivered = try XCTUnwrap(data.main.visibleContainers)
            widget.set("visibleContainers") { $0.number(Double(delivered)) }
            widget.render(data.main)
            XCTAssertEqual(widget.strings(), [ShellContextDataExample.visibleContainersLabel(count)])
        }

        settings.niri.update(sideOverride(fits: false), for: fixture.sideMonitor)
        controller.updateMonitorNiriSettings()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(reconciler.pendingReconcileScope), .bordersAndBars)
        reconciler.reconcileNow()
        XCTAssertEqual(try barData().side.visibleContainers, counts.lowerBound)

        bars.cleanup()
        XCTAssertFalse(controller.visibleContainersDemanded)
    }

    private func renderedBarData(_ fixture: Fixture) throws -> ShellBarData {
        let controller = fixture.controller
        let bar = try XCTUnwrap(
            WorldView(controller: controller).barSurfaces()
                .first { $0.monitor.id == fixture.mainMonitor.id }
        )
        var icons: [String: NSImage] = [:]
        return ShellBarData(
            monitor: bar.monitor, snapshot: bar.snapshot, style: ShellBarStyle(),
            sessionToken: controller.workspaceBarManager.shellSessionToken,
            badges: controller.workspaceBarManager.notificationBadges, icons: &icons
        )
    }

    private func renderedColumnGroups(_ widget: ShellRenderedWidget) -> [[String]] {
        let nodes = widget.tree()
        return nodes.indices.compactMap { index in
            let node = nodes[index]
            guard node.content.target == 0, node.paint.stroke.isVisible else { return nil }
            let targets = nodes[(index + 1) ..< Int(node.subtreeEnd)].map { widget.text.string($0.content.target) }
                .filter { $0.hasPrefix("window ") }
            return targets.count > 1 ? targets : nil
        }
    }

    private func id(for handle: WindowHandle, bars: WorkspaceBarManager) -> String {
        IPCWindowOpaqueID.encode(pid: handle.id.pid, windowId: handle.id.windowId, sessionToken: bars.shellSessionToken)
    }

    private func columnTokens(in workspaceId: WorkspaceDescriptor.ID, fixture: Fixture) throws -> [[WindowToken]] {
        try XCTUnwrap(fixture.controller.niriEngine).columns(in: workspaceId).map { $0.windowNodes.map(\.token) }
    }

    func testStatusSummaryResolvesLayoutAcrossWorkspacesAndMonitors() throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.layout, .niri)

        controller.settings.workspaces.defaultLayoutType = .dwindle
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.layout, .dwindle)
        let mainWorkspaceName = try XCTUnwrap(manager.descriptor(for: fixture.ws2)).name
        XCTAssertEqual(
            controller.commandHandler.setWorkspaceLayout(.niri, forWorkspaceNamed: mainWorkspaceName),
            .executed
        )
        XCTAssertTrue(manager.setActiveWorkspace(fixture.ws2, on: fixture.mainMonitor.id))
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.layout, .niri)

        XCTAssertTrue(manager.setInteractionMonitor(fixture.sideMonitor.id))
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.monitorId, fixture.sideMonitor.id)
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.layout, .dwindle)
        let sideWorkspaceName = try XCTUnwrap(manager.descriptor(for: fixture.ws3)).name
        XCTAssertEqual(
            controller.commandHandler.setWorkspaceLayout(.niri, forWorkspaceNamed: sideWorkspaceName),
            .executed
        )
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.layout, .niri)
    }

    func testNativeStatusItemRequestsTheFocusedAppOnlyWhenDisplayed() throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let focused = try addWindow(pid: 700_300, windowId: 701, to: fixture.ws1, fixture: fixture)
        try select(focused, in: fixture.ws1, fixture: fixture)
        controller.appInfoCache.evict(pid: focused.id.pid)
        _ = controller.appInfoCache.info(for: focused.id.pid) { _ in
            AppInfoCache.AppInfo(name: "Editor", bundleId: nil, icon: nil, activationPolicy: .regular)
        }
        let options = controller.settings.statusBar
        options.showLayout = true
        options.showAppNames = true
        XCTAssertNil(controller.activeStatusBarWorkspaceSummary()?.focusedAppName)
        options.showWorkspaceName = true
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.focusedAppName, "Editor")
        options.showWorkspaceName = false
        options.pillStyle = true
        XCTAssertEqual(controller.activeStatusBarWorkspaceSummary()?.focusedAppName, "Editor")
        options.showAppNames = false
        XCTAssertNil(controller.activeStatusBarWorkspaceSummary()?.focusedAppName)
    }

    func testLayoutMutationsRefreshTheNativeStatusItem() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        controller.hotkeysEnabled = false
        controller.settings.workspaceBar.enabled = false
        controller.settings.hiddenBar.enabled = false
        controller.settings.statusBar.showLayout = true
        controller.settings.statusBar.showWorkspaceName = false
        controller.settings.statusBar.showIcon = false
        let suite = "StatusBarRefreshTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let statusBar = StatusBarController(
            settings: controller.settings,
            controller: controller,
            hiddenBarController: controller.hiddenBarController,
            statusItemDefaults: defaults
        )
        controller.statusBarController = statusBar
        defer {
            statusBar.cleanup()
            controller.layoutRefreshController.resetState()
            defaults.removePersistentDomain(forName: suite)
        }
        statusBar.setup()
        let button = try XCTUnwrap(statusBar.statusButton)
        XCTAssertEqual(button.accessibilityValue() as? String, LayoutType.niri.localizedDisplayName)

        XCTAssertEqual(controller.commandHandler.setWorkspaceLayout(.dwindle), .executed)
        XCTAssertEqual(button.accessibilityValue() as? String, LayoutType.dwindle.localizedDisplayName)
        XCTAssertEqual(controller.commandHandler.setWorkspaceLayout(.defaultLayout), .executed)
        XCTAssertEqual(button.accessibilityValue() as? String, LayoutType.niri.localizedDisplayName)

        controller.settings.workspaces.defaultLayoutType = .dwindle
        controller.updateWorkspaceConfig()
        XCTAssertEqual(button.accessibilityValue() as? String, LayoutType.dwindle.localizedDisplayName)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
    }

    func testWorkspacePillsRefreshTheNativeStatusItemWithoutTheWorkspaceBar() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let options = controller.settings.statusBar
        controller.hotkeysEnabled = false
        controller.settings.workspaceBar.enabled = false
        controller.settings.hiddenBar.enabled = false
        options.pillStyle = true
        options.showIcon = false
        let suite = "StatusBarPillTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let statusBar = StatusBarController(
            settings: controller.settings, controller: controller, hiddenBarController: controller.hiddenBarController,
            statusItemDefaults: defaults, communityService: CommunityCatalogService()
        )
        controller.statusBarController = statusBar
        defer {
            statusBar.cleanup()
            controller.layoutRefreshController.resetState()
            defaults.removePersistentDomain(forName: suite)
        }
        statusBar.setup()
        let button = try XCTUnwrap(statusBar.statusButton)
        XCTAssertTrue(controller.statusBarRefreshIsEnabled)
        XCTAssertTrue(WorldView(controller: controller).barSurfaces().isEmpty)
        XCTAssertEqual(button.title, "")
        XCTAssertEqual(button.accessibilityValue() as? String, "Focused workspace 1")
        let single = try XCTUnwrap(button.image)
        XCTAssertFalse(single.isTemplate)
        statusBar.refreshWorkspaces()
        XCTAssertTrue(button.image === single)

        options.showAllMonitors = true
        statusBar.refreshWorkspaces()
        XCTAssertEqual(button.accessibilityValue() as? String, "Focused workspace 1, Workspace 3")
        XCTAssertGreaterThan(try XCTUnwrap(button.image).size.width, single.size.width)

        XCTAssertTrue(manager.setInteractionMonitor(fixture.sideMonitor.id))
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 1, Focused workspace 3")
        XCTAssertEqual(controller.commandHandler.setWorkspaceLayout(.dwindle), .executed)
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 1, Focused workspace 3, Dwindle")

        let badged = try XCTUnwrap(button.image)
        options.showLayout = true
        statusBar.refreshWorkspaces()
        XCTAssertTrue(button.image === badged)
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 1, Focused workspace 3, Dwindle")
        XCTAssertTrue(manager.setInteractionMonitor(fixture.mainMonitor.id))
        XCTAssertEqual(
            button.accessibilityValue() as? String,
            "Focused workspace 1, Workspace 3, Dwindle, " + LayoutType.niri.localizedDisplayName
        )
        XCTAssertTrue(manager.setInteractionMonitor(fixture.sideMonitor.id))
        options.showStateBadges = false
        statusBar.refreshWorkspaces()
        XCTAssertEqual(
            button.accessibilityValue() as? String,
            "Workspace 1, Focused workspace 3, " + LayoutType.dwindle.localizedDisplayName
        )
        options.showStateBadges = true
        options.showLayout = false

        let pid: pid_t = 55
        let windowId = 7_005
        manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid, windowId: windowId, to: fixture.ws3, mode: .floating
        )
        let reconciler = controller.surfaceReconciler
        reconciler.reconcileNow()
        XCTAssertEqual(
            button.accessibilityValue() as? String,
            "Workspace 1, Focused workspace 3, Dwindle, Floating window"
        )

        let token = WindowToken(pid: pid, windowId: windowId)
        manager.setHiddenState(
            HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.left)),
            for: token
        )
        XCTAssertEqual(reconciler.pendingReconcileScope, .borderOnly)
        reconciler.reconcileNow()
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 1, Focused workspace 3, Dwindle")

        manager.setHiddenState(nil, for: token)
        XCTAssertEqual(reconciler.pendingReconcileScope, .borderOnly)
        reconciler.reconcileNow()
        XCTAssertEqual(
            button.accessibilityValue() as? String,
            "Workspace 1, Focused workspace 3, Dwindle, Floating window"
        )

        options.showStateBadges = false
        statusBar.refreshWorkspaces()
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 1, Focused workspace 3")

        options.pillStyle = false
        options.showWorkspaceName = true
        statusBar.refreshWorkspaces()
        XCTAssertEqual(button.title, " 3")
        XCTAssertEqual(button.imagePosition, .noImage)
        XCTAssertEqual(button.accessibilityValue() as? String, "Workspace 3")
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
    }

    func testAWindowIconShowsItsTooltipOnlyWhenNoPreviewOpens() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let settings = controller.settings
        settings.hiddenBar.enabled = false
        settings.workspaceBar.enabled = true
        settings.workspaceBar.hoverPreviewsEnabled = true
        let shell = ShellWidgetHost.shellDirectory(in: settings.settingsFileURL.deletingLastPathComponent())
        let side: CGFloat = 20
        let item = shell.appendingPathComponent("widgets/item", isDirectory: true)
        try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
        try Data("""
        function render()
            return ui.box{ w = \(Int(side)), h = \(Int(side)), target = "workspace 1", preview = true, help = "Workspace" }
        end
        """.utf8).write(to: item.appendingPathComponent("init.luau"))
        try Data("return { profiles = { default = { leading = { \"workspaces\" }, trailing = { \"item\" } } } }\n".utf8)
            .write(to: shell.appendingPathComponent("shell.luau"))
        let bars = controller.workspaceBarManager
        bars.screenProvider = { _ in nil }
        bars.frameApplier = { _, _ in }
        bars.setup(controller: controller, settings: settings)
        controller.hasStartedServices = true
        defer {
            controller.hasStartedServices = false
            bars.cleanup()
            controller.layoutRefreshController.resetState()
        }
        _ = try addWindow(pid: 700_101, windowId: 101, to: fixture.ws1, fixture: fixture)
        _ = try addWindow(pid: 700_102, windowId: 102, to: fixture.ws1, fixture: fixture)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        controller.surfaceReconciler.reconcileNow()
        let host = try XCTUnwrap(bars.shellHost)
        await waitForWidgetReport(of: host, "both widgets render") {
            host.failures.isEmpty && Set(host.slots(for: fixture.mainMonitor.id).map(\.id))
                .isSuperset(of: ["workspaces", "item"])
        }
        let key = ShellBarKey(monitor: fixture.mainMonitor.id)
        let view = try XCTUnwrap(host.surfaceView(widget: "workspaces", key: key, scale: 1) as? ShellSurfaceView)
        let surface = try XCTUnwrap(view.surface)
        let icons = surface.layout.core.elements { $0.preview && $0.help != 0 }
        let icon = try XCTUnwrap(icons.first)
        let other = try XCTUnwrap(icons.dropFirst().first)
        let point = CGRect(surface.presentedFrame(of: icon)).center
        let otherPoint = CGRect(surface.presentedFrame(of: other)).center

        surface.hover(at: point)
        XCTAssertEqual(surface.previewed, icon)
        XCTAssertNil(surface.tooltipTimer)

        let preview = try XCTUnwrap(bars.hoverPreview)
        let panel = try XCTUnwrap(bars.barsByMonitor[fixture.mainMonitor.id]?.primary.panel)
        panel.onPress?()
        surface.press(at: point)
        XCTAssertFalse(preview.isActive)
        XCTAssertNil(surface.tooltipTimer)
        surface.release(at: CGPoint(x: -1, y: -1))
        surface.hover(at: point)
        XCTAssertEqual(surface.tooltipTarget, icon)
        XCTAssertNotNil(surface.tooltipTimer)

        surface.hover(at: nil)
        surface.hover(at: point)
        XCTAssertNil(surface.tooltipTimer)

        surface.hover(at: nil)
        var open: (@MainActor () -> Void)?
        let previewPanel = WorkspaceBarPreviewPanel(ownedWindowRegistry: controller.ownedWindowRegistry)
        let opened = WorkspaceBarHoverPreviewController(
            capture: OverviewThumbnailCapture(consumer: .workspaceBarHover, maximumRetainedBytes: 0),
            hasCaptureAccess: { false },
            scheduleAfter: { _, action in
                open = action
                return {}
            },
            makePanel: { previewPanel }
        )
        bars.hoverPreview = opened
        surface.hover(at: point)
        try XCTUnwrap(open)()
        XCTAssertTrue(previewPanel.isVisible)
        surface.hover(at: nil)
        XCTAssertTrue(previewPanel.isVisible)
        let itemView = try XCTUnwrap(host.surfaceView(widget: "item", key: key, scale: 1) as? ShellSurfaceView)
        let itemSurface = try XCTUnwrap(itemView.surface)
        itemSurface.hover(at: CGPoint(x: side / 2, y: side / 2))
        XCTAssertGreaterThanOrEqual(itemSurface.previewed.slot, 0)
        XCTAssertNotNil(itemSurface.tooltipTimer)
        itemSurface.hover(at: nil)

        surface.hover(at: otherPoint)
        let otherKey = try XCTUnwrap(bars.shellPreview?.key)
        surface.hover(at: nil)
        opened.dismiss(suppressing: otherKey)
        surface.hover(at: point)
        try XCTUnwrap(open)()
        surface.hover(at: otherPoint)
        XCTAssertTrue(previewPanel.isVisible)
        XCTAssertEqual(surface.tooltipTarget, other)
        try XCTUnwrap(surface.tooltipTimer).perform()
        XCTAssertNotNil(host.tooltip.text)

        surface.hover(at: point)
        XCTAssertTrue(previewPanel.isVisible)
        XCTAssertNil(surface.tooltipTimer)
        XCTAssertNil(host.tooltip.text)
        let shown = bars.lastBars
        let monitor = fixture.mainMonitor
        let cramped = Monitor(
            id: monitor.id,
            displayId: monitor.displayId,
            frame: monitor.frame,
            visibleFrame: CGRect(origin: monitor.visibleFrame.origin, size: .zero),
            hasNotch: monitor.hasNotch,
            name: monitor.name
        )
        bars.apply(shown.map { bar in
            var bar = bar
            if bar.monitor.id == monitor.id { bar.monitor = cramped }
            return bar
        })
        XCTAssertFalse(previewPanel.isVisible)
        XCTAssertEqual(surface.tooltipTarget, icon)
        XCTAssertNotNil(surface.tooltipTimer)

        surface.hover(at: nil)
        bars.apply(shown)
        surface.hover(at: point)
        XCTAssertTrue(opened.isActive)
        XCTAssertNil(surface.tooltipTimer)
        settings.workspaceBar.hoverPreviewsEnabled = false
        bars.syncHoverPreview(controller: controller, settings: settings)
        XCTAssertEqual(surface.tooltipTarget, icon)
        XCTAssertNotNil(surface.tooltipTimer)
    }

    func testLayoutMutationsRefreshTheShellBarLayout() async throws {
        let fixture = try makeFixture(followsFocus: false)
        let controller = fixture.controller
        let reconciler = controller.surfaceReconciler
        let settings = controller.settings
        XCTAssertEqual(settings.workspaces.defaultLayoutType, .niri)
        settings.hiddenBar.enabled = false
        settings.workspaceBar.enabled = true
        settings.workspaceBar.hoverPreviewsEnabled = false
        let shell = ShellWidgetHost.shellDirectory(in: settings.settingsFileURL.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: shell, withIntermediateDirectories: true)
        try Data("return { leading = { \"omniwm\" }, trailing = {} }\n".utf8)
            .write(to: shell.appendingPathComponent("shell.luau"))
        let bars = controller.workspaceBarManager
        bars.screenProvider = { _ in nil }
        bars.frameApplier = { _, _ in }
        bars.setup(controller: controller, settings: settings)
        controller.hasStartedServices = true
        defer {
            controller.hasStartedServices = false
            bars.cleanup()
            controller.layoutRefreshController.resetState()
        }
        let layouts = {
            [fixture.mainMonitor, fixture.sideMonitor].map { monitor -> ActiveLayoutKind?? in
                bars.shellHost?.bars[ShellBarKey(monitor: monitor.id)].map(\.layout)
            }
        }
        let reconcileIfPending = {
            if reconciler.pendingReconcileScope != nil { reconciler.reconcileNow() }
        }

        reconciler.reconcileNow()
        XCTAssertEqual(layouts(), [.some(nil), .some(nil)])

        settings.statusBar.showLayout = true
        controller.requestWorkspaceBarRefresh()
        XCTAssertNotNil(reconciler.pendingReconcileScope)
        reconciler.reconcileNow()
        XCTAssertEqual(layouts(), [.niri, .niri])

        XCTAssertNil(reconciler.pendingReconcileScope)
        XCTAssertEqual(controller.commandHandler.setWorkspaceLayout(.dwindle), .executed)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        reconcileIfPending()
        XCTAssertEqual(layouts(), [.dwindle, .niri])

        XCTAssertTrue(controller.workspaceManager.setActiveWorkspace(fixture.ws2, on: fixture.mainMonitor.id))
        reconciler.reconcileNow()
        XCTAssertEqual(layouts(), [.niri, .niri])

        settings.workspaces.defaultLayoutType = .dwindle
        controller.updateWorkspaceConfig()
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        reconcileIfPending()
        XCTAssertEqual(layouts(), [.dwindle, .dwindle])

        settings.statusBar.showLayout = false
        controller.requestWorkspaceBarRefresh()
        reconciler.reconcileNow()
        XCTAssertEqual(layouts(), [.some(nil), .some(nil)])
    }

    private func makeFixture(followsFocus: Bool, mainScale: CGFloat = 1) throws -> Fixture {
        let root = TestTemporaryDirectory.make(prefix: "WorkspaceBarActionsTests")
        let mainMonitor = Monitor(
            id: .init(displayId: 700_000), displayId: 700_000,
            frame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1600, height: 900),
            hasNotch: false, backingScale: mainScale, name: "Main"
        )
        let sideMonitor = Monitor(
            id: .init(displayId: 700_001), displayId: 700_001,
            frame: CGRect(x: 1600, y: 0, width: 1600, height: 900),
            visibleFrame: CGRect(x: 1600, y: 0, width: 1600, height: 900),
            hasNotch: false, name: "Side"
        )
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
        settings.animationsEnabled = false
        settings.focus.followsWindowToMonitor = followsFocus
        settings.workspaces.defaultLayoutType = .niri
        settings.workspaces.configurations = [
            WorkspaceConfiguration(name: "1", monitorAssignment: .specificDisplay(OutputId(from: mainMonitor))),
            WorkspaceConfiguration(name: "2", monitorAssignment: .specificDisplay(OutputId(from: mainMonitor))),
            WorkspaceConfiguration(name: "3", monitorAssignment: .specificDisplay(OutputId(from: sideMonitor)))
        ]
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        controller.workspaceManager.applyMonitorConfigurationChange([mainMonitor, sideMonitor])
        controller.workspaceManager.applySettings()
        let niriEngine = NiriLayoutEngine()
        niriEngine.animationClock = controller.animationClock
        controller.niriEngine = niriEngine
        controller.niriLayoutHandler.syncMonitorsToNiriEngine()
        let dwindleEngine = DwindleLayoutEngine()
        dwindleEngine.animationClock = controller.animationClock
        controller.dwindleEngine = dwindleEngine

        let manager = controller.workspaceManager
        let ws1 = try XCTUnwrap(manager.workspaceId(named: "1"))
        let ws2 = try XCTUnwrap(manager.workspaceId(named: "2"))
        let ws3 = try XCTUnwrap(manager.workspaceId(named: "3"))
        XCTAssertTrue(manager.setActiveWorkspace(ws3, on: sideMonitor.id, updateInteractionMonitor: false))
        XCTAssertTrue(manager.setActiveWorkspace(ws1, on: mainMonitor.id))
        controller.layoutRefreshController.resetState()
        return Fixture(
            controller: controller,
            mainMonitor: mainMonitor,
            sideMonitor: sideMonitor,
            ws1: ws1,
            ws2: ws2,
            ws3: ws3
        )
    }

    private func addWindow(
        pid: pid_t,
        windowId: Int,
        to workspaceId: WorkspaceDescriptor.ID,
        fixture: Fixture
    ) throws -> WindowHandle {
        let manager = fixture.controller.workspaceManager
        let token = manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: workspaceId
        )
        manager.withEngineMutationScope(in: workspaceId) {
            switch manager.activeLayoutKind(for: workspaceId) {
            case .niri:
                _ = fixture.controller.niriEngine?.addWindow(token: token, to: workspaceId, afterSelection: nil)
            case .dwindle:
                _ = fixture.controller.dwindleEngine?.addWindow(token: token, to: workspaceId, activeWindowFrame: nil)
            }
        }
        return try XCTUnwrap(manager.handle(for: token))
    }

    private func select(_ handle: WindowHandle, in workspaceId: WorkspaceDescriptor.ID, fixture: Fixture) throws {
        let manager = fixture.controller.workspaceManager
        let engine = try XCTUnwrap(fixture.controller.niriEngine)
        let node = try XCTUnwrap(engine.findNode(for: handle, in: workspaceId))
        manager.withEngineMutationScope(in: workspaceId) {
            engine.activateWindow(node.id, in: workspaceId)
        }
        let monitorId = manager.monitorId(for: workspaceId)
        _ = manager.commitWorkspaceSelection(
            nodeId: node.id,
            focusedToken: handle.id,
            in: workspaceId,
            onMonitor: monitorId
        )
        _ = manager.setManagedFocus(handle.id, in: workspaceId, onMonitor: monitorId)
    }
}
