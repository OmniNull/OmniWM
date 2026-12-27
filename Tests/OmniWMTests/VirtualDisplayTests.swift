// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class VirtualDisplayTests: XCTestCase {
    private let main = VirtualDisplayTests.monitor(id: 970_001, x: 0, name: "Built-in", isMain: true)
    private let agent = VirtualDisplayTests.monitor(id: 970_002, x: 1600, name: "Agent Desktop", isVirtual: true)

    func testVirtualDisplayTakesNoRoleAndNoWorkspaces() throws {
        let controller = makeController()
        connect([main, agent], to: controller)

        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(named: "2"))
        XCTAssertEqual(manager.monitors.map(\.id), [main.id])
        XCTAssertEqual(manager.workspaceMonitorId(for: workspace), main.id)
    }

    func testRankingOrAssigningAVirtualDisplayBringsItIn() throws {
        let controller = makeController()
        connect([main, agent], to: controller)
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(manager.workspaceId(named: "2"))

        controller.settings.monitors.ranking = [OutputId(from: main), OutputId(from: agent)]
        controller.updateWorkspaceConfig()

        XCTAssertEqual(manager.monitors.map(\.id), [main.id, agent.id])
        XCTAssertEqual(manager.workspaceMonitorId(for: workspace), agent.id)

        controller.settings.monitors.ranking = []
        controller.updateWorkspaceConfig()

        XCTAssertEqual(manager.monitors.map(\.id), [main.id])

        controller.settings.workspaces.configurations[1].monitorAssignment = .specificDisplay(OutputId(from: agent))
        controller.updateWorkspaceConfig()

        XCTAssertEqual(manager.monitors.map(\.id), [main.id, agent.id])
        XCTAssertEqual(manager.workspaceMonitorId(for: workspace), agent.id)
    }

    func testVirtualMainDisplayStaysManaged() {
        let controller = makeController()
        let headless = Self.monitor(id: 970_003, x: 0, name: "Dummy", isMain: true, isVirtual: true)
        connect([headless], to: controller)

        XCTAssertEqual(controller.workspaceManager.monitors.map(\.id), [headless.id])
    }

    func testUnmanagedWindowOnAVirtualDisplayIsLeftAlone() {
        let controller = makeController()
        connect([main, agent], to: controller)
        let handler = controller.axEventHandler
        let token = WindowToken(pid: 4242, windowId: 970_100)
        let axRef = AXWindowRef(element: AXUIElementCreateSystemWide(), windowId: token.windowId)
        func exclusion(on monitor: Monitor) -> WindowAdmissionRejectionReason? {
            handler.admissionExclusion(
                for: token, axRef: axRef,
                frame: ScreenCoordinateSpace.toWindowServer(rect: monitor.frame.insetBy(dx: 200, dy: 200))
            )
        }

        XCTAssertEqual(exclusion(on: agent), .externallyHeld)
        XCTAssertNil(exclusion(on: main))
    }

    func testClaimWithdrawalKeepsTheVirtualDisplayBlockedForPointerAndParking() {
        let controller = makeController()
        connect([main, agent], to: controller)

        controller.publishParkingObstacles(claimed: [])
        controller.publishPointerBarriers(claimed: [])

        XCTAssertEqual(controller.layoutRefreshController.parkingObstacles.map(\.appKit), [agent.frame])
    }

    func testScrolledOffColumnsAreNotParkedOntoAVirtualDisplay() throws {
        let left = Self.monitor(id: 970_004, x: -1600, name: "Agent Left", isVirtual: true)
        let controller = makeController()
        controller.enableNiriLayout()
        connect([main, left], to: controller)
        controller.syncMonitorsToNiriEngine()
        let engine = try XCTUnwrap(controller.niriEngine)
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(named: "1"))
        var last: NiriWindow?
        for window in 0 ..< 4 {
            last = engine.addWindow(
                token: WindowToken(pid: 4242, windowId: 970_200 + window), to: workspace, afterSelection: last?.id
            )
        }
        var state = ViewportState()
        state.activeColumnIndex = 3

        let layout = engine.calculateCombinedLayoutUsingPools(
            in: workspace, monitor: main, gaps: LayoutGaps(horizontal: 8, vertical: 8), state: state
        )

        XCTAssertFalse(layout.hiddenHandles.isEmpty)
        XCTAssertEqual(layout.frames.values.filter { $0.intersects(left.frame) }, [])
    }

    func testOnlyVirtualDeviceInfoOutsideAirPlayIsVirtual() {
        XCTAssertTrue(VirtualDisplayDetector.isVirtual(info: ["kCGDisplayIsVirtualDevice": true], vendor: 0))
        XCTAssertFalse(VirtualDisplayDetector.isVirtual(info: [
            "kCGDisplayIsVirtualDevice": true, "kCGDisplayIsAirPlay": true
        ], vendor: 0))
        XCTAssertFalse(VirtualDisplayDetector.isVirtual(info: ["kCGDisplayIsVirtualDevice": false], vendor: 0))
        XCTAssertFalse(VirtualDisplayDetector.isVirtual(info: [:], vendor: 0))
    }

    func testSidecarIsNotAVirtualDisplay() {
        let info: [String: Any] = ["kCGDisplayIsVirtualDevice": true, "kCGDisplayIsAirPlay": false]

        XCTAssertFalse(VirtualDisplayDetector.isVirtual(info: info, vendor: 0x6161_706C))
        XCTAssertTrue(VirtualDisplayDetector.isVirtual(info: info, vendor: 0))
    }

    func testSettingsAndSetupOfferOnlyManagedDisplays() {
        let controller = makeController()

        XCTAssertEqual(controller.managedDisplays([main, agent]).map(\.id), [main.id])

        controller.settings.monitors.ranking = [OutputId(from: agent)]

        XCTAssertEqual(controller.managedDisplays([main, agent]).map(\.id), [main.id, agent.id])
    }

    private func makeController() -> WMController {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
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
        settings.workspaces.configurations = [
            WorkspaceConfiguration(name: "1", monitorAssignment: .main, layoutType: .niri),
            WorkspaceConfiguration(name: "2", monitorAssignment: .secondary, layoutType: .niri)
        ]
        return WMController(settings: settings)
    }

    private func connect(_ monitors: [Monitor], to controller: WMController) {
        controller.serviceLifecycleManager.monitorConfiguration.applyMonitorConfigurationChanged(
            currentMonitors: monitors,
            performPostUpdateActions: false
        )
        controller.updateWorkspaceConfig()
    }

    private static func monitor(
        id: CGDirectDisplayID, x: CGFloat, name: String, isMain: Bool = false, isVirtual: Bool = false
    ) -> Monitor {
        let frame = CGRect(x: x, y: 0, width: 1600, height: 1000)
        return Monitor(
            id: .init(displayId: id), displayId: id, frame: frame, visibleFrame: frame, hasNotch: false,
            name: name, isMain: isMain, isVirtual: isVirtual
        )
    }
}
