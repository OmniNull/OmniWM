// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class DisplayArrangementLifecycleTests: XCTestCase {
    private func makeController(
        _ system: FakeDisplays, afterMove: (@MainActor (WMController) -> Void)? = nil
    ) -> WMController {
        let controller = WindowAdmissionTestSupport.controller(prefix: "DisplayArrangementLifecycleTests")
        let lifecycle = controller.serviceLifecycleManager
        controller.settings.monitors.arrangesAutomatically = true
        controller.settings.pointer.enabled = true
        controller.updateAccessibilityPermissionGranted(true)
        lifecycle.topologyInventory.sampleProvider = { nil }
        lifecycle.monitorConfiguration.currentMonitorsProvider = { system.monitors }
        lifecycle.displayArranger = ServiceLifecycleManager.makeDisplayArranger(
            for: controller, moving: system.positioning(afterMove: { [weak controller] in
                if let controller { afterMove?(controller) }
            })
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
        controller.displayArranging.showsSettingsPage = true
        lifecycle.reconcileDisplayArrangement()
        await lifecycle.displayArranger.waitUntilSettled()

        system.place(FakeDisplays.side.id, at: CGPoint(x: FakeDisplays.main.frame.maxX, y: 0))
        let desk = system.displays
        lifecycle.reconcileDisplayArrangement()
        await lifecycle.displayArranger.waitUntilSettled()
        XCTAssertEqual(system.displays, desk)

        controller.displayArranging.showsSettingsPage = false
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

extension DisplayArrangementLifecycleTests {
    func testArrangingIsOfferedOnlyWhereItWouldHelp() {
        typealias Change = @MainActor (WMController, FakeDisplays) -> Void
        let changes: [(String?, Change)] = [
            (nil, { _, _ in }),
            ("no shared edge", { $1.place(FakeDisplays.side.id, at: FakeDisplays.corner) }),
            ("one display", { $1.displays = [FakeDisplays.main] }),
            ("mirrored", { $1.mirror(FakeDisplays.side.id) }),
            ("only Dwindle", { controller, _ in
                controller.settings.workspaces.configurations = [WorkspaceConfiguration(
                    name: "1",
                    layoutType: .dwindle
                )]
            }),
            ("previews at shared edges", { controller, _ in controller.settings.niri.showSharedEdgePreviews = true }),
            ("setup never offered", { controller, _ in controller.settings.monitorSetupStatus = .notPresented }),
            ("setup open", { controller, _ in controller.serviceLifecycleManager.isMonitorSetupOpen = true }),
            ("Displays page open", { controller, _ in controller.displayArranging.showsSettingsPage = true }),
            ("paused", { controller, _ in controller.isEnabled = false }),
            ("not started", { controller, _ in controller.hasStartedServices = false })
        ]
        for (obstacle, change) in changes {
            let system = FakeDisplays()
            let controller = makeController(system)
            var offers: [[DisplayPosition]?] = []
            controller.settings.monitors.arrangesAutomatically = false
            controller.settings.monitorSetupStatus = .dismissed
            controller.hasStartedServices = true
            controller.serviceLifecycleManager.offerDisplayArrangement = { offers.append($0) }
            change(controller, system)

            controller.serviceLifecycleManager.reconcileDisplayArrangement()

            XCTAssertEqual(offers, [obstacle == nil ? [DisplayPosition](system.displays) : nil], obstacle ?? "free")
            XCTAssertEqual(system.moves, [], obstacle ?? "free")
        }
    }

    func testSwitchingItOffOnADeskItArrangedAsksNoQuestions() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let settings = controller.settings
        let notice = DisplayArrangementNoticeController(
            settings: settings, ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        )
        settings.monitorSetupStatus = .dismissed
        controller.hasStartedServices = true
        controller.serviceLifecycleManager.offerDisplayArrangement = { notice.offer(for: $0) }
        await arrange(controller)
        XCTAssertNil(notice.desk)

        settings.monitors.arrangesAutomatically = false
        controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: true)
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()
        controller.serviceLifecycleManager.reconcileDisplayArrangement()
        XCTAssertNil(notice.desk)

        system.place(FakeDisplays.side.id, at: CGPoint(x: FakeDisplays.main.frame.maxX, y: 0))
        controller.serviceLifecycleManager.reconcileDisplayArrangement()
        XCTAssertEqual(notice.desk, [DisplayPosition](system.displays))
        controller.serviceLifecycleManager.setMonitorSetupOpen(true)
        XCTAssertNil(notice.desk)
    }

    func testMouseWarpStaysOnUntilTheDeskIsBack() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let settings = controller.settings
        settings.pointer.enabled = false
        await arrange(controller)

        settings.monitors.arrangesAutomatically = false
        system.result = .failure
        controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: true)
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()
        XCTAssertEqual(controller.serviceLifecycleManager.displayArranger.status, .refused(.refusedByMacOS))
        XCTAssertTrue(controller.mouseWarpOwnsPointerEdgeTap)

        system.result = .success
        controller.serviceLifecycleManager.displayArranger.resume()
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()
        XCTAssertEqual(system.displays, [FakeDisplays.main, FakeDisplays.side])
        XCTAssertFalse(controller.mouseWarpOwnsPointerEdgeTap)
    }

    func testMouseWarpEndsAtTheDeskWhileARepairStillWaits() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let settings = controller.settings
        settings.pointer.enabled = false
        await arrange(controller)
        system.saveWhatIsOnScreen()
        system.hasSavedModes = false

        settings.monitors.arrangesAutomatically = false
        controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: true)
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()

        XCTAssertEqual(system.displays, [FakeDisplays.main, FakeDisplays.side])
        XCTAssertNotNil(controller.serviceLifecycleManager.displayArranger.arrangement)
        XCTAssertFalse(controller.mouseWarpOwnsPointerEdgeTap)
    }

    func testThePointerIsLetGoWhenMacOSReportsTheDeskFirst() async {
        let system = FakeDisplays()
        let controller = makeController(system) { controller in
            system.monitors
                .forEach { controller.serviceLifecycleManager.monitorConfiguration.handle(.reconfigured($0)) }
        }
        controller.settings.pointer.enabled = false
        controller.hasStartedServices = true
        await arrange(controller)
        XCTAssertTrue(controller.pointerEdgeBarrier.isStarted)

        controller.settings.monitors.arrangesAutomatically = false
        controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: true)
        XCTAssertTrue(controller.pointerEdgeBarrier.isStarted)
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()

        XCTAssertEqual(system.displays, [FakeDisplays.main, FakeDisplays.side])
        XCTAssertFalse(controller.pointerEdgeBarrier.isStarted)
    }

    func testThePointerFollowsAnEditedCustomMapAtOnce() async throws {
        let controller = makeController(FakeDisplays())
        let settings = controller.settings.monitors
        let monitors = controller.workspaceManager.monitors
        let main = try XCTUnwrap(monitors.first { $0.displayId == FakeDisplays.main.id })
        let side = try XCTUnwrap(monitors.first { $0.displayId == FakeDisplays.side.id })
        controller.hasStartedServices = true
        settings.routingMode = .custom

        for (direction, column, row) in [(Direction.right, 1, 1), (.up, 0, 0)] {
            settings.storeRoutingLayout([
                .init(monitorName: main.name, monitorDisplayUUID: main.displayUUID, gridColumn: 0, gridRow: 1),
                .init(monitorName: side.name, monitorDisplayUUID: side.displayUUID, gridColumn: column, gridRow: row)
            ], for: monitors)
            controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: true)

            let ways = controller.pointerEdgeBarrier.topology.edges.filter { $0.key.monitorId == main.id }
            XCTAssertEqual(ways.map(\.key.direction), [direction])
            XCTAssertEqual(ways.first?.value.target, side)
        }
        await controller.serviceLifecycleManager.displayArranger.waitUntilSettled()
    }

    func testSwitchingItOffOnTheDisplaysPageIsAnAnswerToo() async {
        let system = FakeDisplays()
        let controller = makeController(system)
        let lifecycle = controller.serviceLifecycleManager
        var offers: [[DisplayPosition]?] = []
        controller.settings.monitorSetupStatus = .dismissed
        controller.hasStartedServices = true
        await arrange(controller)
        controller.displayArranging.showsSettingsPage = true
        lifecycle.reconcileDisplayArrangement()
        await lifecycle.displayArranger.waitUntilSettled()
        let desk = [DisplayPosition](system.displays) ?? []

        controller.settings.monitors.arrangesAutomatically = false
        lifecycle.displayArrangementSettingsChanged(wasOn: true)
        await lifecycle.displayArranger.waitUntilSettled()
        lifecycle.offerDisplayArrangement = { offers.append($0) }
        controller.displayArranging.showsSettingsPage = false
        lifecycle.reconcileDisplayArrangement()

        XCTAssertEqual(offers, [desk])
        XCTAssertTrue(controller.settings.hasAnsweredDisplayArrangement(for: desk))
    }

    func testMouseWarpStaysOnWhileDisplaysAreArranged() {
        let controller = makeController(FakeDisplays())
        let settings = controller.settings
        settings.pointer.enabled = false

        for isOn in [true, false] {
            settings.monitors.arrangesAutomatically = isOn
            controller.serviceLifecycleManager.displayArrangementSettingsChanged(wasOn: !isOn)
            XCTAssertEqual(controller.mouseWarpOwnsPointerEdgeTap, isOn)
            let tile = StatusMenuModel(settings: settings, controller: controller).toggleTiles
                .first { $0.control == .mouseWarpEnabled }
            XCTAssertEqual(tile?.isOn.wrappedValue, isOn)
            XCTAssertEqual(tile?.isHeldOn, isOn)
        }
        XCTAssertFalse(settings.pointer.enabled)
    }

    func testTheShortcutTurnsArrangingOnAndOff() {
        let controller = makeController(FakeDisplays())

        for isOn in [false, true] {
            XCTAssertEqual(controller.commandHandler.performCommand(.toggleDisplayArranging), .executed)
            XCTAssertEqual(controller.settings.monitors.arrangesAutomatically, isOn)
        }
    }
}
