// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
struct OverviewStage {
    enum Room {
        case niri(windows: Int, display: Int = 0)
        case dwindle(windows: Int, display: Int = 0)

        var windows: Int {
            switch self {
            case let .niri(windows, _),
                 let .dwindle(windows, _): windows
            }
        }

        var display: Int {
            switch self {
            case let .niri(_, display),
                 let .dwindle(_, display): display
            }
        }

        var layout: LayoutType {
            if case .niri = self { .niri } else { .dwindle }
        }
    }

    static let oneDisplay = [CGRect(x: 0, y: 0, width: 1_600, height: 1_000)]
    static let twoDisplays = oneDisplay + [CGRect(x: 1_600, y: 100, width: 1_200, height: 900)]
    private static let firstWindowId = 96_000

    let controller: WMController
    let overview: OverviewController
    let monitors: [Monitor]
    let workspaces: [WorkspaceDescriptor.ID]
    let handles: [[WindowHandle]]

    var manager: WorkspaceManager {
        controller.workspaceManager
    }

    var projection: OverviewViewportProjection {
        overview.projection
    }

    var input: OverviewInputHandler {
        overview.input
    }

    init(
        _ test: XCTestCase, rooms: [Room], displays: [CGRect] = Self.oneDisplay,
        firstDisplayId: CGDirectDisplayID = 93_800
    ) throws {
        monitors = displays.enumerated().map { index, frame in
            let displayId = firstDisplayId + CGDirectDisplayID(index)
            return Monitor(
                id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
                hasNotch: false, name: "Stage \(index)"
            )
        }
        controller = Self.controller(test, rooms: rooms, monitors: monitors)
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange(monitors)
        manager.applySettings()
        controller.niriLayoutHandler.syncMonitorsToNiriEngine()
        workspaces = try rooms.indices.map { try XCTUnwrap(manager.workspaceId(named: "\($0 + 1)")) }
        for (index, monitor) in monitors.enumerated() {
            guard let first = rooms.firstIndex(where: { $0.display == index }) else { continue }
            XCTAssertTrue(manager.setActiveWorkspace(workspaces[first], on: monitor.id))
        }
        var handles: [[WindowHandle]] = []
        for (index, room) in rooms.enumerated() {
            try handles.append(Self.fill(
                workspaces[index], with: room, from: Self.firstWindowId + index * 100, controller: controller
            ))
        }
        self.handles = handles
        overview = Self.overview(for: controller)
        for (index, room) in rooms.enumerated() where room.layout == .dwindle {
            let workspace = workspaces[index], screen = monitors[room.display].frame
            let engine = controller.dwindleEngine
            manager.withEngineMutationScope(in: workspace) {
                _ = engine?.calculateLayout(for: workspace, screen: screen)
            }
        }
        overview.prepareOpenState()
        overview.onAnimationComplete(state: .open)
    }

    func layout(on display: Int = 0) throws -> OverviewLayout {
        try XCTUnwrap(projection.layoutsByMonitor[monitors[display].id])
    }

    func section(_ room: Int, on display: Int = 0) throws -> OverviewWorkspaceSection {
        try XCTUnwrap(layout(on: display).workspaceSections.first { $0.workspaceId == workspaces[room] })
    }

    func viewPoint(_ contentPoint: CGPoint, on display: Int = 0) throws -> CGPoint {
        let offset = try layout(on: display).scrollOffset
        return CGPoint(x: contentPoint.x - offset.x, y: contentPoint.y - offset.y)
    }

    func settle() async {
        while let task = controller.layoutRefreshController.layoutState.activeRefreshTask { await task.value }
    }
}

extension OverviewStage {
    private static func controller(_ test: XCTestCase, rooms: [Room], monitors: [Monitor]) -> WMController {
        let directory = TestTemporaryDirectory.make(prefix: "OmniWMOverviewStage")
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
        settings.animationsEnabled = false
        settings.workspaces.configurations = rooms.enumerated().map { index, room in
            WorkspaceConfiguration(
                name: "\(index + 1)",
                monitorAssignment: .specificDisplay(OutputId(from: monitors[room.display])),
                layoutType: room.layout
            )
        }
        let controller = WMController(settings: settings, windowFocusOperations: WindowFocusOperations(
            activateApp: { _ in }, focusSpecificWindow: { _, _, _ in }, raiseWindow: { _ in }
        ))
        controller.motionPolicy.animationsEnabled = false
        controller.niriEngine = NiriLayoutEngine()
        controller.dwindleEngine = DwindleLayoutEngine()
        test.addTeardownBlock { @MainActor in
            let active = controller.layoutRefreshController.layoutState.activeRefreshTask
            let pending = controller.layoutRefreshController.layoutState.pendingDebounceTask
            controller.layoutRefreshController.resetState()
            await active?.value
            await pending?.value
        }
        return controller
    }

    private static func fill(
        _ workspace: WorkspaceDescriptor.ID, with room: Room, from firstId: Int, controller: WMController
    ) throws -> [WindowHandle] {
        let manager = controller.workspaceManager
        var last: NiriWindow?
        return try (0 ..< room.windows).map { index in
            let id = firstId + index
            let token = manager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid_t(id)), windowId: id),
                pid: pid_t(id), windowId: id, to: workspace, mode: .tiling
            )
            manager.withEngineMutationScope(in: workspace) {
                if room.layout == .niri, let engine = controller.niriEngine {
                    last = engine.addWindow(
                        token: token, to: workspace, afterSelection: last?.id,
                        containerSizingState: engine.initialContainerSizingState(for: 0.5)
                    )
                } else {
                    _ = controller.dwindleEngine?.addWindow(token: token, to: workspace, activeWindowFrame: nil)
                }
            }
            return try XCTUnwrap(manager.handle(for: token))
        }
    }

    private static func overview(for controller: WMController) -> OverviewController {
        var environment = OverviewEnvironment()
        environment.frontmostApplicationPID = { nil }
        environment.activateOmniWM = {}
        environment.addLocalEventMonitor = { _, _ in nil }
        environment.notificationCenter = NotificationCenter()
        environment.windowTitle = { "Window \($0.windowId)" }
        environment.windowFrame = { _ in CGRect(x: 100, y: 100, width: 600, height: 400) }
        environment.schedulePostCloseHandoff = { $0() }
        return OverviewController(
            wmController: controller, motionPolicy: controller.motionPolicy, environment: environment,
            previewCapture: OverviewThumbnailCapture(hasCaptureAccess: { false })
        )
    }
}
