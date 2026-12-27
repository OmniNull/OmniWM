// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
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

    func testTheDeskIsBackWhileTheDisplaysPageIsInFront() async throws {
        let displaysPage = "Displays"
        let system = FakeDisplays()
        let controller = makeController(system)
        let manager = controller.workspaceManager
        let arranger = controller.serviceLifecycleManager.displayArranger
        let workspace = try XCTUnwrap(manager.workspaces.first?.id)
        let desk = system.displays
        var title = "Sound"
        let settings = addWindow(pid: 473_001, to: controller, in: workspace)
        let sheet = settings.windowId + 100
        controller.axEventHandler.windowTitleProvider = { $0 == UInt32(settings.windowId) ? title : "" }
        let other = addWindow(pid: 473_002, to: controller, in: workspace)
        AppAXContextRegistry.systemSettingsPid = settings.pid
        addTeardownBlock { @MainActor in AppAXContextRegistry.systemSettingsPid = nil }
        func show(_ page: String) {
            title = page
            controller.axEventHandler.handleWindowTitleChanged(windowId: UInt32(settings.windowId), pid: settings.pid)
        }
        await arrange(controller)
        let staircase = system.displays

        let steps: [(@MainActor () -> Void, DisplayArranger.Status)] = [
            ({ _ = manager.setManagedFocus(settings, in: workspace) }, .arranged),
            ({ show(displaysPage) }, .displaySettingsOpen),
            ({ show("Sound") }, .arranged),
            ({ show(displaysPage) }, .displaySettingsOpen),
            ({ _ = manager.setManagedFocus(other, in: workspace) }, .arranged),
            ({ _ = manager.setManagedFocus(settings, in: workspace) }, .displaySettingsOpen),
            ({ show("") }, .displaySettingsOpen),
            ({ _ = manager.recordExternalFocus(pid: settings.pid) }, .displaySettingsOpen),
            ({ _ = manager.recordExternalFocus(pid: other.pid) }, .arranged),
            ({ show(displaysPage) }, .arranged),
            ({ _ = manager.recordExternalFocus(pid: settings.pid, windowId: settings.windowId) }, .displaySettingsOpen),
            ({ _ = manager.recordOwnedSurfaceFocus() }, .arranged),
            ({ _ = manager.recordExternalFocus(pid: settings.pid, windowId: sheet) }, .displaySettingsOpen),
            ({ show("Sound") }, .arranged),
            ({ _ = manager.recordExternalFocus(pid: other.pid) }, .arranged),
            ({ _ = manager.recordExternalFocus(pid: settings.pid, windowId: sheet) }, .arranged),
            ({ show(displaysPage) }, .displaySettingsOpen),
            ({ _ = manager.clearNativeFocusOwner() }, .arranged),
            ({ _ = manager.setManagedFocus(settings, in: workspace) }, .displaySettingsOpen),
            ({ _ = manager.removeWindow(pid: settings.pid, windowId: settings.windowId) }, .arranged)
        ]
        for (index, (step, status)) in steps.enumerated() {
            step()
            await arranger.waitUntilSettled()
            XCTAssertEqual(arranger.status, status, "step \(index)")
            XCTAssertEqual(system.displays, status == .arranged ? staircase : desk, "step \(index)")
        }
    }

    func testAnArrangementMadeOnTheDisplaysPageIsTheNewDesk() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let lifecycle = controller.serviceLifecycleManager
        await arrange(controller)
        lifecycle.showsDisplaySettings = true
        lifecycle.reconcileDisplayArrangement()
        await lifecycle.displayArranger.waitUntilSettled()

        system.place(FakeDisplays.side.id, at: CGPoint(x: FakeDisplays.main.frame.maxX, y: 0))
        let desk = system.displays
        lifecycle.reconcileDisplayArrangement()
        await lifecycle.displayArranger.waitUntilSettled()
        XCTAssertEqual(system.displays, desk)

        lifecycle.showsDisplaySettings = false
        await arrange(controller)
        XCTAssertEqual(lifecycle.displayArranger.arrangement?.desk.map(\.frame), desk.map(\.frame))
    }

    func testTheDisplaysPageIsKnownInEveryLanguageOfMacOS() throws {
        let table = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).loctable")
        addTeardownBlock { try? FileManager.default.removeItem(at: table) }
        try PropertyListSerialization.data(
            fromPropertyList: [
                "en": ["CFBundleDisplayName": "Displays"], "fr": ["CFBundleDisplayName": "Moniteurs"],
                "LocProvenance": 1
            ],
            format: .binary, options: 0
        ).write(to: table)

        XCTAssertEqual(DisplaySettingsPage.names(in: table), ["Displays", "Moniteurs"])
        XCTAssertEqual(DisplaySettingsPage.names(in: table.appendingPathExtension("missing")), [])
        XCTAssertTrue(DisplaySettingsPage.isTitle("Displays"))
        XCTAssertFalse(DisplaySettingsPage.isTitle("Sound"))
    }

    private func addWindow(
        pid: pid_t, to controller: WMController, in workspace: WorkspaceDescriptor.ID
    ) -> WindowToken {
        controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: Int(pid)),
            pid: pid, windowId: Int(pid), to: workspace, mode: .floating
        )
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
