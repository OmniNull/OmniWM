// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMIPC
import XCTest

@MainActor
final class NiriColumnIPCTests: XCTestCase {
    private struct Fixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let engine: NiriLayoutEngine
        let windows: [NiriWindow]
        let unplacedToken: WindowToken
        let router: IPCQueryRouter
    }

    private let screen = CGRect(x: 0, y: 0, width: 1_600, height: 900)

    func testColumnIndicesNumberTheColumnsThatFocusColumnAddresses() throws {
        let engine = NiriLayoutEngine()
        let workspaceId = WorkspaceDescriptor.ID()
        let monitor = Monitor(
            id: Monitor.ID(displayId: 8), displayId: 8, frame: screen, visibleFrame: screen,
            hasNotch: false, name: "Projection"
        )
        engine.syncWorkspaceAssignments(
            [(workspaceId: workspaceId, monitor: monitor)],
            orientations: [monitor.id: .horizontal]
        )
        let tokens = (1 ... 4).map { WindowToken(pid: 786, windowId: $0) }
        let windows = tokens.map { engine.addWindow(token: $0, to: workspaceId, afterSelection: nil) }
        let context = NiriInteractionContext(
            workspaceId: workspaceId, motion: .disabled, workingFrame: screen, gaps: 12, orientation: .horizontal
        )
        var state = ViewportState(selectedNodeId: windows[3].id)
        let tabbedColumn = try XCTUnwrap(engine.column(of: windows[2]))
        XCTAssertTrue(engine.consumeWindow(
            windows[3], into: tabbedColumn, enteringFrom: .right, context: context, state: &state
        ))
        XCTAssertTrue(engine.setColumnDisplay(
            .tabbed, for: tabbedColumn, in: workspaceId, motion: .disabled, orientation: .horizontal
        ))
        engine.setProjectionExclusions([tokens[1]], in: workspaceId)

        let summary = engine.columnSummary(in: workspaceId, state: state, geometry: nil)

        XCTAssertEqual(summary.columnIndexByToken, [tokens[0]: 1, tokens[2]: 2, tokens[3]: 2])
        XCTAssertNil(summary.viewport)
        for columnIndex in 1 ... 2 {
            let target = engine.focusColumn(
                columnIndex - 1, currentSelection: windows[0], context: context, state: &state
            ) as? NiriWindow
            XCTAssertEqual(target.flatMap { summary.columnIndexByToken[$0.token] }, columnIndex)
        }
    }

    func testViewportRelationsMatchSettledLayoutVisibility() throws {
        let engine = NiriLayoutEngine()
        engine.updateConfiguration(centerFocusedColumn: .never)
        let workspaceId = WorkspaceDescriptor.ID()
        let gap: CGFloat = 16
        let workingFrame = CGRect(x: 0, y: 0, width: 2_560, height: 1_440)
        let monitor = Monitor(
            id: Monitor.ID(displayId: 9), displayId: 9, frame: workingFrame, visibleFrame: workingFrame,
            hasNotch: false, name: "Viewport"
        )
        engine.syncWorkspaceAssignments(
            [(workspaceId: workspaceId, monitor: monitor)],
            orientations: [monitor.id: .horizontal]
        )
        let tokens = (1 ... 4).map { WindowToken(pid: 787, windowId: $0) }
        for token in tokens {
            _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        }
        let columnSpan = (workingFrame.width - gap) * 0.5 - gap
        let fixture = RelationFixture(
            engine: engine,
            workspaceId: workspaceId,
            tokens: tokens,
            geometry: NiriSizingGeometry(workingFrame: workingFrame, gaps: gap, orientation: .horizontal)
        )
        let columns = engine.columns(in: workspaceId)
        for column in columns {
            column.width = .proportion(0.5)
            column.cachedWidth = columnSpan
        }

        let before = NiriColumnViewportRelation.before
        let shown = NiriColumnViewportRelation.intersecting
        let after = NiriColumnViewportRelation.after

        try assertRelations([shown, shown, after, after], active: 0, offset: -gap, fixture, [monitor])
        try assertRelations([before, before, shown, shown], active: 2, offset: -gap, fixture, [monitor])
        try assertRelations([shown, shown, shown, after], active: 1, offset: -644, fixture, [monitor])
        try assertRelations([before, shown, shown, after], active: 1, offset: -gap - 8, fixture, [monitor])

        columns[1].targetWidth = 600
        XCTAssertEqual(fixture.relations(active: 1, offset: -gap - 8), [before, shown, shown, shown])
        columns[1].targetWidth = nil

        for column in columns {
            column.cachedWidth = 0
        }
        XCTAssertEqual(fixture.relations(active: 2, offset: -gap), [before, before, shown, shown])
        for column in columns {
            column.cachedWidth = columnSpan
        }

        let neighbor = Monitor(
            id: Monitor.ID(displayId: 10), displayId: 10, frame: workingFrame.offsetBy(dx: workingFrame.width, dy: 0),
            visibleFrame: workingFrame.offsetBy(dx: workingFrame.width, dy: 0), hasNotch: false, name: "Neighbor"
        )
        engine.syncWorkspaceAssignments(
            [(workspaceId: workspaceId, monitor: monitor), (workspaceId: WorkspaceDescriptor.ID(), monitor: neighbor)],
            orientations: [monitor.id: .horizontal, neighbor.id: .horizontal]
        )
        try assertRelations([shown, shown, after, after], active: 1, offset: -644, fixture, [monitor, neighbor])
    }

    func testWorkspaceDataChannelsFollowWhatChanged() {
        let workspaceId = WorkspaceDescriptor.ID()
        let token = WindowToken(pid: 788, windowId: 1)
        func scene(columnIndex: Int, viewport: [NiriColumnViewportRelation]) -> DesiredSurfaceScene {
            var scene = DesiredSurfaceScene()
            scene.niriColumns = [
                workspaceId: NiriColumnSummary(columnIndexByToken: [token: columnIndex], viewport: viewport)
            ]
            return scene
        }
        func channels(to desired: DesiredSurfaceScene, from previous: DesiredSurfaceScene) -> [IPCSubscriptionChannel] {
            WMController.workspaceDataChannels(from: previous, to: desired)
        }
        let resting = scene(columnIndex: 1, viewport: [.intersecting, .after])

        XCTAssertEqual(channels(to: resting, from: resting), [])
        XCTAssertEqual(channels(to: scene(columnIndex: 1, viewport: [.before, .intersecting]), from: resting), [
            .layoutChanged
        ])
        XCTAssertEqual(channels(to: scene(columnIndex: 2, viewport: [.intersecting, .after]), from: resting), [
            .windowsChanged
        ])
        XCTAssertEqual(channels(to: scene(columnIndex: 2, viewport: [.before, .intersecting]), from: resting), [
            .windowsChanged,
            .layoutChanged
        ])
        XCTAssertEqual(channels(to: resting, from: .empty), [.windowsChanged, .layoutChanged])
    }

    func testQueriesReportColumnFieldsOnlyWhenRequested() throws {
        let fixture = try makeFixture()
        let tokens = fixture.windows.map(\.token)

        let selected = fixture.router.windowsResult(
            IPCQueryRequest(name: .windows, fields: ["window-id", "column-index"])
        ).windows
        let columnIndexByWindowId = Dictionary(
            uniqueKeysWithValues: selected.compactMap { window in window.windowId.map { ($0, window.columnIndex) } }
        )
        XCTAssertEqual(
            columnIndexByWindowId,
            [
                tokens[0].windowId: 1,
                tokens[1].windowId: 2,
                tokens[2].windowId: 3,
                fixture.unplacedToken.windowId: nil
            ]
        )
        let omitted = fixture.router.windowsResult(IPCQueryRequest(name: .windows, fields: ["window-id"]))
        XCTAssertTrue(omitted.windows.allSatisfy { $0.columnIndex == nil })
        XCTAssertFalse(
            String(decoding: try IPCWire.makeEncoder().encode(omitted), as: UTF8.self)
                .contains("columnIndex")
        )

        let workspaces = fixture.router.workspacesResult(
            IPCQueryRequest(name: .workspaces, fields: ["raw-name", "columns"])
        ).workspaces
        let columns = try XCTUnwrap(workspaces.first { $0.rawName == "86" }?.columns)
        XCTAssertEqual(columns.map(\.index), [1, 2, 3])
        XCTAssertEqual(columns.map(\.viewport), [.intersecting, .intersecting, .after])
        XCTAssertTrue(
            String(decoding: try IPCWire.makeEncoder().encode(columns[0]), as: UTF8.self)
                .contains("\"viewport\":\"intersecting\"")
        )
        XCTAssertNil(fixture.router.workspacesResult(
            IPCQueryRequest(name: .workspaces, fields: ["raw-name"])
        ).workspaces.first?.columns)
        XCTAssertTrue(IPCAutomationManifest.windowFieldCatalog.contains("column-index"))
        XCTAssertTrue(IPCAutomationManifest.workspaceFieldCatalog.contains("columns"))
    }

    func testWorkspacePillsUseNiriViewportAndWindowState() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.statusBar.pillStyle = true
        XCTAssertEqual(fixture.controller.statusBarWorkspacePills().first?.badges, [.after(1, vertical: false)])

        let column = try XCTUnwrap(fixture.engine.column(of: fixture.windows[1]))
        fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.setColumnDisplay(
                .tabbed, for: column, in: fixture.workspaceId, motion: .disabled, orientation: .horizontal
            )
            fixture.engine.setSizingMode(.fullscreen, for: fixture.windows[2])
        }
        let badges = try XCTUnwrap(fixture.controller.statusBarWorkspacePills().first?.badges)
        XCTAssertTrue(badges.contains(.tabbed))
        XCTAssertFalse(badges.contains(.fullscreen))

        fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.setSizingMode(.fullscreen, for: fixture.windows[0])
        }
        XCTAssertTrue(fixture.controller.statusBarWorkspacePills().first?.badges.contains(.fullscreen) == true)
    }

    func testWorkspacePillsCountColumnsCoveredByManagedFullscreen() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.statusBar.pillStyle = true
        let manager = fixture.controller.workspaceManager
        manager.withEngineMutationScope {
            fixture.engine.setSizingMode(.fullscreen, for: fixture.windows[0])
        }
        XCTAssertEqual(
            fixture.controller.statusBarWorkspacePills().first?.badges,
            [.fullscreen, .after(2, vertical: false)]
        )

        manager.withEngineMutationScope {
            fixture.engine.setSizingMode(.fullscreen, for: fixture.windows[1])
        }
        manager.withNiriViewportState(for: fixture.workspaceId) { $0.selectedNodeId = fixture.windows[1].id }
        XCTAssertEqual(
            fixture.controller.statusBarWorkspacePills().first?.badges,
            [.fullscreen, .before(1, vertical: false), .after(1, vertical: false)]
        )
    }

    func testWorkspacePillFullscreenBadgeFollowsTheVisibleTab() throws {
        let fixture = try makeFixture()
        let engine = fixture.engine
        let workspaceId = fixture.workspaceId
        fixture.controller.settings.statusBar.pillStyle = true
        let fullscreen = fixture.windows[0]
        let normal = fixture.windows[1]
        let column = try XCTUnwrap(engine.column(of: fullscreen))
        let source = try XCTUnwrap(engine.column(of: normal))

        fixture.controller.workspaceManager.withEngineMutationScope(in: workspaceId) {
            engine.moveWindowToColumn(normal, from: source, to: column, in: workspaceId)
            source.remove()
            engine.setColumnDisplay(.tabbed, for: column, in: workspaceId, motion: .disabled, orientation: .horizontal)
            engine.setSizingMode(.fullscreen, for: fullscreen)
            engine.updateActiveTileIdx(for: normal.id, in: column)
        }
        XCTAssertTrue(fullscreen.isFullscreen)
        XCTAssertTrue(engine.projectedActiveWindow(in: column, workspaceId: workspaceId) === normal)
        XCTAssertFalse(try XCTUnwrap(fixture.controller.statusBarWorkspacePills().first).badges.contains(.fullscreen))

        fixture.controller.workspaceManager.withEngineMutationScope(in: workspaceId) {
            engine.updateActiveTileIdx(for: fullscreen.id, in: column)
        }
        XCTAssertTrue(try XCTUnwrap(fixture.controller.statusBarWorkspacePills().first).badges.contains(.fullscreen))
    }

    func testWorkspaceColumnsReportDisplayMode() throws {
        let fixture = try makeFixture()
        let secondColumn = try XCTUnwrap(fixture.engine.column(of: fixture.windows[1]))
        XCTAssertTrue(fixture.controller.workspaceManager.withEngineMutationScope {
            fixture.engine.setColumnDisplay(
                .tabbed,
                for: secondColumn,
                in: fixture.workspaceId,
                motion: .disabled,
                orientation: .horizontal
            )
        })

        let workspaces = fixture.router.workspacesResult(
            IPCQueryRequest(name: .workspaces, fields: ["raw-name", "columns"])
        ).workspaces
        let columns = try XCTUnwrap(workspaces.first { $0.rawName == "86" }?.columns)
        XCTAssertEqual(columns.map(\.index), [1, 2, 3])
        let data = try IPCWire.makeEncoder().encode(columns[1])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["mode"] as? String, "tabbed")
    }

    func testColumnChangesWithoutBarChangesDeliverCurrentPayloads() async throws {
        let fixture = try makeFixture()
        let manager = fixture.controller.workspaceManager
        let bridge = IPCApplicationBridge(
            controller: fixture.controller,
            appVersion: "0.0.0-test",
            sessionToken: "session",
            authorizationToken: "token"
        )
        var windowEvents = await bridge.stream(for: .windowsChanged).makeAsyncIterator()
        var layoutEvents = await bridge.stream(for: .layoutChanged).makeAsyncIterator()
        fixture.controller.ipcApplicationBridge = bridge
        fixture.controller.hasStartedServices = true

        fixture.controller.surfaceReconciler.reconcileNow()
        let initialWindows = await windowEvents.next()
        let initialLayout = await layoutEvents.next()
        XCTAssertEqual(try columnIndex(of: fixture.windows[2].token, in: initialWindows), 3)
        XCTAssertEqual(try viewport(in: initialLayout), [.intersecting, .intersecting, .after])

        manager.withNiriViewportState(for: fixture.workspaceId) { $0.activeColumnIndex = 2 }
        fixture.controller.surfaceReconciler.reconcileNow()
        let scrolledLayout = await layoutEvents.next()
        XCTAssertEqual(try viewport(in: scrolledLayout), [.before, .before, .intersecting])

        let secondColumn = try XCTUnwrap(fixture.engine.column(of: fixture.windows[1]))
        manager.withEngineMutationScope {
            var state = manager.niriViewportState(for: fixture.workspaceId)
            XCTAssertTrue(fixture.engine.consumeWindow(
                fixture.windows[2], into: secondColumn, enteringFrom: .right,
                context: .init(
                    workspaceId: fixture.workspaceId, motion: .disabled, workingFrame: screen,
                    gaps: 12, orientation: .horizontal
                ),
                state: &state
            ))
        }
        fixture.controller.surfaceReconciler.reconcileNow()

        let renumberedWindows = await windowEvents.next()
        let renumberedLayout = await layoutEvents.next()
        XCTAssertEqual(try columnIndex(of: fixture.windows[2].token, in: renumberedWindows), 2)
        XCTAssertEqual(try viewport(in: renumberedLayout), [.before, .intersecting])
        await bridge.shutdown()
    }

    func testFullscreenCommandEmitsWindowsChangedInNiriWithBarDisabled() async throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        let manager = controller.workspaceManager
        controller.settings.workspaceBar.enabled = false

        let bridge = IPCApplicationBridge(
            controller: controller,
            appVersion: "0.0.0-test",
            sessionToken: "session",
            authorizationToken: "token"
        )
        let windowEvents = await bridge.stream(for: .windowsChanged)
        controller.ipcApplicationBridge = bridge
        controller.hasStartedServices = true
        controller.surfaceReconciler.reconcileNow()
        _ = try await nextEvent(in: windowEvents)

        let token = fixture.windows[0].token
        manager.withNiriViewportState(for: fixture.workspaceId) { state in
            state.activeColumnIndex = 0
            state.selectedNodeId = fixture.windows[0].id
        }

        XCTAssertEqual(controller.commandHandler.perform(.managed, controller: controller), .executed)
        try await awaitWindowsEvent(in: windowEvents, reportingFullscreen: true, for: token)

        XCTAssertEqual(controller.commandHandler.perform(.managed, controller: controller), .executed)
        try await awaitWindowsEvent(in: windowEvents, reportingFullscreen: false, for: token)

        await bridge.shutdown()
    }

    func testFullscreenCommandEmitsWindowsChangedInDwindleWithBarDisabled() async throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "DwindleFullscreenIPCTests")
        let manager = controller.workspaceManager
        controller.settings.workspaceBar.enabled = false
        controller.settings.workspaces.configurations = [
            WorkspaceConfiguration(name: "86", layoutType: .dwindle)
        ]
        manager.applyMonitorConfigurationChange([
            Monitor(
                id: .init(displayId: 1), displayId: 1, frame: screen, visibleFrame: screen,
                hasNotch: false, name: "DwindleColumns"
            )
        ])
        let workspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "86", layoutType: .dwindle, controller: controller
        ))
        _ = manager.focusWorkspace(named: "86")

        let token = WindowToken(pid: 890_787, windowId: 787_001)
        _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        let dwindle = DwindleLayoutEngine()
        dwindle.animationClock = controller.animationClock
        controller.dwindleEngine = dwindle
        manager.withEngineMutationScope {
            let leaf = dwindle.addWindow(token: token, to: workspaceId, activeWindowFrame: nil)
            dwindle.setSelectedNode(leaf, in: workspaceId)
        }
        controller.layoutRefreshController.resetState()

        let bridge = IPCApplicationBridge(
            controller: controller,
            appVersion: "0.0.0-test",
            sessionToken: "session",
            authorizationToken: "token"
        )
        let windowEvents = await bridge.stream(for: .windowsChanged)
        controller.ipcApplicationBridge = bridge
        controller.hasStartedServices = true
        controller.surfaceReconciler.reconcileNow()
        _ = try await nextEvent(in: windowEvents)

        XCTAssertEqual(controller.commandHandler.perform(.managed, controller: controller), .executed)
        try await awaitWindowsEvent(in: windowEvents, reportingFullscreen: true, for: token)

        XCTAssertEqual(controller.commandHandler.perform(.managed, controller: controller), .executed)
        try await awaitWindowsEvent(in: windowEvents, reportingFullscreen: false, for: token)

        await bridge.shutdown()
    }

    private struct RelationFixture {
        let engine: NiriLayoutEngine
        let workspaceId: WorkspaceDescriptor.ID
        let tokens: [WindowToken]
        let geometry: NiriSizingGeometry

        func state(active: Int, offset: CGFloat) -> ViewportState {
            var state = ViewportState(activeColumnIndex: active)
            state.jumpOffset(to: offset)
            return state
        }

        func relations(active: Int, offset: CGFloat) -> [NiriColumnViewportRelation]? {
            engine.columnSummary(
                in: workspaceId,
                state: state(active: active, offset: offset),
                geometry: geometry
            ).viewport
        }
    }

    private func assertRelations(
        _ expected: [NiriColumnViewportRelation],
        active: Int,
        offset: CGFloat,
        _ fixture: RelationFixture,
        _ monitors: [Monitor],
        line: UInt = #line
    ) throws {
        XCTAssertEqual(fixture.relations(active: active, offset: offset), expected, line: line)
        let frame = fixture.geometry.workingFrame
        let layout = fixture.engine.calculateLayoutWithVisibility(
            state: fixture.state(active: active, offset: offset),
            workspaceId: fixture.workspaceId,
            monitorFrame: frame,
            screenFrame: frame,
            gaps: (horizontal: fixture.geometry.gaps, vertical: fixture.geometry.gaps),
            orientation: fixture.geometry.orientation,
            hiddenPlacementMonitor: HiddenPlacementMonitorContext(monitors[0]),
            hiddenPlacementMonitors: monitors.map(HiddenPlacementMonitorContext.init),
            isSettled: true
        )
        let shown = try fixture.tokens.map { token in
            let tokenFrame = try XCTUnwrap(layout.frames[token], line: line)
            return layout.hiddenHandles[token] == nil && tokenFrame.intersection(frame).width > 1
        }
        XCTAssertEqual(shown, expected.map { $0 == .intersecting }, line: line)
    }

    private func awaitWindowsEvent(
        in events: AsyncStream<IPCEventEnvelope>,
        reportingFullscreen expected: Bool,
        for token: WindowToken
    ) async throws {
        _ = try await nextEvent(in: events) { event in
            try self.isFullscreen(of: token, in: event) == expected
        }
    }

    private func isFullscreen(of token: WindowToken, in event: IPCEventEnvelope) throws -> Bool? {
        guard case let .windows(result) = event.result.payload else {
            XCTFail("unexpected payload \(event.result.payload)")
            return nil
        }
        return try XCTUnwrap(result.windows.first { $0.windowId == token.windowId }).isFullscreen
    }

    private func columnIndex(of token: WindowToken, in event: IPCEventEnvelope?) throws -> Int? {
        let event = try XCTUnwrap(event)
        guard case let .windows(result) = event.result.payload else {
            XCTFail("unexpected payload \(event.result.payload)")
            return nil
        }
        return try XCTUnwrap(result.windows.first { $0.windowId == token.windowId }).columnIndex
    }

    private func viewport(in event: IPCEventEnvelope?) throws -> [IPCColumnViewport]? {
        let event = try XCTUnwrap(event)
        guard case let .workspaces(result) = event.result.payload else {
            XCTFail("unexpected payload \(event.result.payload)")
            return nil
        }
        return try XCTUnwrap(result.workspaces.first { $0.rawName == "86" }).columns?.map(\.viewport)
    }

    private func makeFixture() throws -> Fixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "NiriColumnIPCTests")
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([
            Monitor(
                id: .init(displayId: 1), displayId: 1, frame: screen, visibleFrame: screen,
                hasNotch: false, name: "Columns"
            )
        ])
        let workspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "86", layoutType: .niri, controller: controller
        ))
        _ = manager.focusWorkspace(named: "86")
        let tokens = (1 ... 3).map { WindowToken(pid: 890_786, windowId: 786_000 + $0) }
        let unplacedToken = WindowToken(pid: 890_786, windowId: 786_009)
        for token in tokens + [unplacedToken] {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        }
        let engine = NiriLayoutEngine()
        controller.niriEngine = engine
        let windows = manager.withEngineMutationScope {
            tokens.map { engine.addWindow(token: $0, to: workspaceId, afterSelection: nil) }
        }
        for column in engine.columns(in: workspaceId) {
            column.cachedWidth = 1_000
        }
        controller.layoutRefreshController.resetState()
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "niri-column-tests")
        router.windowOrderedInProvider = { _ in true }
        return Fixture(
            controller: controller,
            workspaceId: workspaceId,
            engine: engine,
            windows: windows,
            unplacedToken: unplacedToken,
            router: router
        )
    }
}
