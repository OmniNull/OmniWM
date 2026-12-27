// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class DisplayArrangementLifecycleTests: XCTestCase {
    private func makeController(_ system: FakeDisplays) -> WMController {
        let controller = WindowAdmissionTestSupport.controller(prefix: "DisplayArrangementLifecycleTests")
        let lifecycle = controller.serviceLifecycleManager
        controller.settings.monitors.arrangesAutomatically = true
        controller.settings.pointer.enabled = true
        controller.updateAccessibilityPermissionGranted(true)
        lifecycle.topologyInventory.sampleProvider = { nil }
        lifecycle.monitorConfiguration.currentMonitorsProvider = { system.monitors }
        lifecycle.displayArranger = ServiceLifecycleManager.makeDisplayArranger(
            for: controller, moving: system.positioning
        )
        controller.workspaceManager.applyMonitorConfigurationChange(system.monitors)
        addTeardownBlock { @MainActor in
            controller.hasStartedServices = false
            lifecycle.topologyInventory.cancel()
            controller.layoutRefreshController.resetState()
            DisplayDesk.publish([:])
        }
        return controller
    }

    private func arrange(_ controller: WMController) async {
        controller.serviceLifecycleManager.reconcileDisplayArrangement()
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()
        XCTAssertEqual(controller.serviceLifecycleManager.displayArranger.status, .arranged)
    }

    func testLosingThePermissionBeforeTheStartPutsTheDeskBack() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        await arrange(controller)
        XCTAssertFalse(controller.hasStartedServices)

        controller.updateAccessibilityPermissionGranted(false)
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()

        XCTAssertEqual(system.displays, [FakeDisplays.main, FakeDisplays.side])
    }

    func testPausingPutsTheDeskBackOnceTheWindowsAreRestored() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let lifecycle = controller.serviceLifecycleManager
        await arrange(controller)

        controller.setEnabled(false)
        XCTAssertNil(controller.displayArrangementConditions)
        await withCheckedContinuation { stopped in
            lifecycle.stopRestoringWindows { stopped.resume() }
        }
        await lifecycle.displayArranger.waitUntilSettled()

        XCTAssertEqual(controller.displayArrangementConditions?.isWanted, false)
        XCTAssertEqual(system.displays, [FakeDisplays.main, FakeDisplays.side])
    }

    func testAPassWaitingWhenOmniWMStopsMovesNothing() async {
        for quits in [false, true] {
            let system = FakeDisplays()
            let controller = makeController(system)
            let lifecycle = controller.serviceLifecycleManager
            lifecycle.reconcileDisplayArrangement()

            if !quits { controller.setEnabled(false) }
            await withCheckedContinuation { stopped in
                lifecycle.stopRestoringWindows(forQuit: quits) { stopped.resume() }
            }
            await lifecycle.displayArranger.waitUntilSettled()

            XCTAssertEqual(system.moves, [])
        }
    }

    func testQuittingLeavesTheRestToMacOS() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let lifecycle = controller.serviceLifecycleManager
        await arrange(controller)

        await withCheckedContinuation { stopped in
            lifecycle.stopRestoringWindows(forQuit: true) { stopped.resume() }
        }
        await lifecycle.displayArranger.waitUntilSettled()

        XCTAssertEqual(system.moves.count, 1)
        XCTAssertEqual(system.displays.last?.frame.origin, FakeDisplays.corner)
    }

    func testTheRunningLayoutFollowsEveryChangeOfTheDesk() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let desk = system.monitors
        controller.hasStartedServices = true
        await arrange(controller)
        XCTAssertEqual(controller.workspaceManager.monitors, system.monitors)
        XCTAssertEqual(controller.workspaceManager.monitors.map(\.deskFrame), desk.map(\.frame))
        XCTAssertNotEqual(controller.workspaceManager.monitors.map(\.frame), desk.map(\.frame))

        system.place(FakeDisplays.side.id, at: CGPoint(x: FakeDisplays.main.frame.maxX, y: 0))
        controller.serviceLifecycleManager.reconcileDisplayArrangement()
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()

        XCTAssertEqual(controller.serviceLifecycleManager.displayArranger.status, .changedElsewhere)
        XCTAssertEqual(controller.workspaceManager.monitors, system.monitors)
        XCTAssertEqual(controller.workspaceManager.monitors.map(\.deskFrame), system.monitors.map(\.frame))
    }

    func testNothingRunsWithTheSwitchOff() {
        let system = FakeDisplays()
        let controller = makeController(system)
        controller.settings.monitors.arrangesAutomatically = false

        controller.serviceLifecycleManager.reconcileDisplayArrangement()

        XCTAssertTrue(controller.serviceLifecycleManager.displayArranger.isIdle)
        XCTAssertEqual(system.moves, [])
    }
}
