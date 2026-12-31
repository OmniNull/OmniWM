// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

extension OverviewDragSessionRegressionTests {
    private typealias Room = WorkspaceDescriptor.ID
    private enum Arrangement: Equatable {
        case columns([[WindowToken]])
        case tile([WindowToken])
        case split(DwindleOrientation?, CGFloat?, [Self])
    }

    private typealias Plan = [Room: Arrangement]

    func testSeededOverviewMoves() async throws {
        for seed: UInt64 in [35, 60, 141, 2560] {
            try await exerciseMoves(seed, portrait: false)
            try await exerciseMoves(seed, portrait: true)
        }
    }

    func testSeededOverviewThirtyFiveWindows() async throws {
        let counts = [16, 6, 8, 5]
        try await exerciseMoves(UInt64(counts.reduce(0, +)), portrait: false, counts: counts)
    }

    private func makeStage(portrait: Bool, tabbed: Bool) throws -> (PlacementFixture, [Monitor]) {
        let recorder = FocusRecorder()
        let (controller, screens) = makeController { recorder.calls += 1 }
        var displays = screens
        if portrait {
            let screen = screens[1]
            let frame = CGRect(
                origin: screen.frame.origin,
                size: CGSize(width: screen.frame.height, height: screen.frame.width)
            )
            let notch = NSStatusBar.system.thickness
            displays[1] = Monitor(
                id: screen.id, displayId: screen.displayId, frame: frame,
                visibleFrame: frame.insetBy(dx: 0, dy: notch / 2).offsetBy(dx: 0, dy: -notch / 2),
                hasNotch: true, notchHeight: notch, name: screen.name
            )
        }
        let manager = controller.workspaceManager
        let layouts: [LayoutType] = [.niri, .dwindle, .niri, tabbed ? .niri : .dwindle]
        controller.settings.workspaceBar.hideEmptyWorkspaces = tabbed
        controller.settings.workspaces.configurations = layouts.enumerated().map { index, layout in
            WorkspaceConfiguration(
                name: String(index + 1),
                monitorAssignment: .specificDisplay(OutputId(from: displays[index / 2])),
                layoutType: layout
            )
        }
        manager.applyMonitorConfigurationChange(displays)
        manager.applySettings()
        controller.niriLayoutHandler.syncMonitorsToNiriEngine()
        let ids = try layouts.indices.map { try XCTUnwrap(manager.workspaceId(named: String($0 + 1))) }
        let fixture = PlacementFixture(
            controller: controller,
            workspaceIds: ids,
            monitor: displays[0],
            focusRecorder: recorder
        )
        return (fixture, displays)
    }

    private func fill(_ fixture: PlacementFixture, on displays: [Monitor], counts: [Int]?) throws -> [WindowHandle] {
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let ids = fixture.workspaceIds
        let dwindle = try XCTUnwrap(controller.dwindleEngine)
        let windowsPerRoom = counts ?? Array(repeating: 4, count: ids.count)
        var live: [WindowHandle] = []
        for (index, id) in ids.enumerated() {
            if index.isMultiple(of: 2) { XCTAssertTrue(manager.setActiveWorkspace(id, on: displays[index / 2].id)) }
            for _ in 0 ..< windowsPerRoom[index] {
                live.append(try placementWindow(Int(CGWindowID.max) - live.count - 1, in: id, fixture))
            }
            if manager.activeLayoutKind(for: id) == .dwindle {
                manager.withEngineMutationScope(in: id) {
                    XCTAssertTrue(dwindle.groupWindow(live[live.count - 1].id, into: live[live.count - 2].id, in: id))
                    _ = dwindle.calculateLayout(for: id, screen: displays[index / 2].visibleFrame)
                }
            }
        }
        if counts != nil {
            let code = ids[0]
            let engine = try XCTUnwrap(controller.niriEngine)
            let columns = engine.columns(in: code)
            let pairs = [[1, 2], [4, 5], [7, 8], [10, 11], [13, 14]]
            manager.withEngineMutationScope(in: code) {
                for pair in pairs {
                    let destination = columns[pair[0]]
                    XCTAssertTrue(engine.stackWindow(
                        columns[pair[1]].windowNodes[0],
                        beside: destination.windowNodes[0],
                        position: .after,
                        in: code
                    ))
                }
                let tabbed = columns[pairs[0][0]]
                tabbed.displayMode = .tabbed
                engine.updateTabbedColumnVisibility(column: tabbed)
            }
            XCTAssertEqual(engine.columns(in: code).count, windowsPerRoom[0] - pairs.count)
        }
        return live
    }

    private func arrangement(
        _ controller: WMController, on displays: [Monitor], live: [WindowHandle], excluding closing: WindowHandle?,
        path: String
    ) throws -> Plan {
        let manager = controller.workspaceManager
        let view = controller.windowActionHandler.overviewController.projection
        let niri = try XCTUnwrap(controller.niriEngine)
        let dwindle = try XCTUnwrap(controller.dwindleEngine)
        let rooms = displays.flatMap { manager.workspaces(on: $0.id).map(\.id) }
        let windows = displays.flatMap { view.layoutsByMonitor[$0.id]?.workspaceSections.flatMap(\.windows) ?? [] }
        var world: [WindowToken] = []
        var engines: [WindowToken] = []
        var plan: Plan = [:]
        for room in rooms {
            let owned = manager.entries(in: room).map(\.token)
            world += owned
            let columns = niri.columns(in: room).map { $0.windowNodes.map(\.token) }
            var tiled = columns.flatMap { $0 }
            func branch(_ node: DwindleNode) -> Arrangement {
                if let tile = node.tile {
                    let members = tile.members.map(\.token)
                    tiled += members
                    return .tile(members)
                }
                return .split(node.splitOrientation, node.splitRatio, node.children.map(branch))
            }
            let surviving = columns.map { $0.filter { $0 != closing?.id } }.filter { !$0.isEmpty }
            if !surviving.isEmpty { plan[room] = .columns(surviving) }
            if let root = dwindle.root(for: room), root.tile != nil || !root.children.isEmpty {
                XCTAssertTrue(columns.isEmpty, path)
                plan[room] = branch(root)
            }
            engines += tiled
            XCTAssertEqual(Set(tiled), Set(owned), path)
            XCTAssertEqual(Set(windows.filter { $0.workspaceId == room }.map(\.handle.id)), Set(owned), path)
        }
        let tokens = live.map(\.id)
        for actual in [world, engines, windows.map(\.handle.id)] {
            XCTAssertEqual(actual.count, tokens.count, path)
            XCTAssertEqual(Set(actual), Set(tokens), path)
        }
        return plan
    }

    private func exerciseMoves(_ seed: UInt64, portrait: Bool, counts: [Int]? = nil) async throws {
        var rng = OverviewArrangementTests.SeededGenerator(state: seed)
        let (fixture, displays) = try makeStage(portrait: portrait, tabbed: counts != nil)
        let controller = fixture.controller
        var live = try fill(fixture, on: displays, counts: counts)
        let overview = controller.windowActionHandler.overviewController
        overview.prepareOpenState()
        overview.onAnimationComplete(state: .open)
        defer { controller.windowActionHandler.invalidateOverviewDeferredActionsForServiceStop() }
        XCTAssertTrue(controller.isOverviewOpen())
        let view = overview.projection
        let steps = min(NiriLayoutHistory.limit, DwindleLayoutHistory.limit)
        var path = "seed \(seed) portrait \(portrait)"
        if portrait {
            XCTAssertEqual(view.layoutsByMonitor[displays[1].id]?.workspaceSections.first?.orientation, .vertical)
        }
        let closing = portrait ? live.first : nil
        let sources = live.filter { $0 !== closing }
        func state() throws -> Plan {
            try arrangement(controller, on: displays, live: live, excluding: closing, path: path)
        }
        var plans = [try state()]
        var moved: [WindowHandle] = []
        for step in 0 ..< steps {
            if step == steps / 2, let closing {
                try close(closing, in: controller, overview: overview)
                live.removeAll { $0 === closing }
                XCTAssertEqual(try state(), plans.last, path)
            }
            let handle = try await move(step, in: controller, sources: sources, rng: &rng, path: &path)
            let current = try state()
            XCTAssertNotEqual(current, plans.last, path)
            if testRun?.failureCount != 0 { return }
            plans.append(current)
            moved.append(handle)
            overview.input.endSearch()
        }
        try await checkHistory(controller, plans: plans, moved: moved, path: path, snapshot: state)
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    private func checkHistory(
        _ controller: WMController, plans: [Plan], moved: [WindowHandle], path: String,
        snapshot: () throws -> Plan
    ) async throws {
        let overview = controller.windowActionHandler.overviewController
        let steps = moved.count
        for redo in [false, true] {
            for index in (0 ..< steps) {
                let step = redo ? index : steps - 1 - index
                let change = try XCTUnwrap(
                    overview.stepPlacementHistory(redo: redo),
                    "\(path) redo \(redo) step \(step)"
                )
                await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
                XCTAssertEqual(change.selectedHandle, moved[step], path)
                XCTAssertEqual(overview.selectedWindowHandle, moved[step], path)
                XCTAssertEqual(try snapshot(), plans[redo ? step + 1 : step], "\(path) redo \(redo) step \(step)")
                if testRun?.failureCount != 0 { return }
            }
            XCTAssertNil(overview.stepPlacementHistory(redo: redo))
        }
    }

    private func move(
        _ step: Int, in controller: WMController, sources: [WindowHandle],
        rng: inout OverviewArrangementTests.SeededGenerator, path: inout String
    ) async throws -> WindowHandle {
        let manager = controller.workspaceManager
        let overview = controller.windowActionHandler.overviewController
        let view = overview.projection
        let handle = try XCTUnwrap(sources.randomElement(using: &rng))
        let from = try XCTUnwrap(manager.workspace(for: handle.id))
        let origin = try XCTUnwrap(manager.monitorForWorkspace(from)?.id)
        let screen = try XCTUnwrap(manager.monitors.randomElement(using: &rng)).id
        view.activeInteractionMonitorId = origin
        if Bool.random(using: &rng) {
            let window = try XCTUnwrap(view.layoutsByMonitor[origin]?.window(for: handle))
            overview.input.updateSearchQuery(window.title)
        }
        view.selectedWindowHandle = handle
        _ = view.setZoom(Bool.random(using: &rng) ? 2 : 1, on: screen)
        view.activeInteractionMonitorId = origin
        if !step.isMultiple(of: 2) {
            overview.move.toggle()
            XCTAssertEqual(view.moving?.handle, handle, path)
        }
        let layout = try XCTUnwrap(view.layoutsByMonitor[screen])
        let places = overview.placements(in: layout, for: handle)
        let options = places.places.filter { place in
            if case .newWorkspace = place.target { return step == 0 }
            return step != 0
        }
        let choice = try XCTUnwrap(options.randomElement(using: &rng), path)
        path += " / \(step) #\(handle.id.windowId) \(choice.label)"

        let point = try pointer(for: choice, on: screen, in: view)
        if step.isMultiple(of: 2) {
            overview.drag.beginDrag(on: origin, handle: handle, startPoint: .zero)
            overview.drag.updateDrag(on: screen, at: point)
            XCTAssertEqual(view.layoutsByMonitor[screen]?.dragTarget, choice.target, path)
            overview.drag.endDrag(on: screen, at: point)
        } else {
            overview.move.point(at: point, on: screen)
            XCTAssertEqual(view.moving?.place?.target, choice.target, path)
            overview.move.commit()
        }
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(overview.selectedWindowHandle, handle, path)
        if let destination = layout.workspaceId(of: choice.target) {
            XCTAssertEqual(manager.workspace(for: handle.id), destination, path)
            let updated = try XCTUnwrap(view.layoutsByMonitor[screen])
            try checkLanding(handle, at: choice.target, in: updated, path)
        }
        XCTAssertEqual(manager.activeWorkspace(on: screen)?.id, manager.workspace(for: handle.id), path)
        return handle
    }

    private func pointer(
        for choice: OverviewPlace,
        on screen: Monitor.ID,
        in view: OverviewViewportProjection
    ) throws -> CGPoint {
        let layout = try XCTUnwrap(view.layoutsByMonitor[screen])
        var point = choice.frame.center
        if case let .niriWindowInsert(room, anchor, position) = choice.target {
            let frame = try XCTUnwrap(layout.window(for: anchor)).overviewFrame
            let fraction: CGFloat = position == .before ? 0.25 : -0.25
            if layout.workspaceSections.first(where: { $0.workspaceId == room })?.orientation == .vertical {
                point = CGPoint(x: frame.midX + fraction * frame.width, y: frame.midY)
            } else {
                point = CGPoint(x: frame.midX, y: frame.midY + fraction * frame.height)
            }
        }
        view.reveal(CGRect(origin: point, size: .zero), on: screen)
        let map = try XCTUnwrap(view.layoutsByMonitor[screen])
        point.x -= map.scrollOffset.x
        point.y -= map.scrollOffset.y
        return point
    }

    private func close(_ handle: WindowHandle, in controller: WMController, overview: OverviewController) throws {
        let manager = controller.workspaceManager
        let entry = try XCTUnwrap(manager.entry(for: handle.id))
        let room = entry.workspaceId
        _ = manager.removeWindow(pid: handle.pid, windowId: handle.id.windowId)
        manager.withEngineMutationScope(in: room) {
            if manager.activeLayoutKind(for: room) == .dwindle {
                controller.dwindleEngine?.removeWindow(token: handle.id, from: room)
            } else {
                controller.niriEngine?.removeWindow(token: handle.id, in: room)
            }
        }
        overview.handleManagedWindowRemoved(entry)
    }

    private func checkLanding(
        _ handle: WindowHandle, at target: OverviewDragTarget, in layout: OverviewLayout, _ path: String
    ) throws {
        let moved = try XCTUnwrap(layout.window(for: handle), path)
        let frame = moved.overviewFrame
        switch target {
        case let .dwindleInsert(_, anchor, direction):
            let other = try XCTUnwrap(layout.window(for: anchor), path).overviewFrame
            switch direction {
            case .left: XCTAssertLessThan(frame.midX, other.midX, path)
            case .right: XCTAssertGreaterThan(frame.midX, other.midX, path)
            case .up: XCTAssertGreaterThan(frame.midY, other.midY, path)
            case .down: XCTAssertLessThan(frame.midY, other.midY, path)
            }
        case let .niriWindowInsert(room, anchor, position):
            if let column = layout.niriColumn(containing: anchor, in: room), column.isTabbed {
                let index = try XCTUnwrap(column.windowHandles.firstIndex(of: handle))
                let beside = try XCTUnwrap(column.windowHandles.firstIndex(of: anchor))
                XCTAssertEqual(index, beside + (position == .before ? -1 : 1), path)
                return
            }
            let other = try XCTUnwrap(layout.window(for: anchor), path).overviewFrame
            let section = try XCTUnwrap(layout.workspaceSections.first { $0.workspaceId == room })
            let side = section.orientation == .vertical ? frame.midX - other.midX : frame.midY - other.midY
            XCTAssertGreaterThan(position == .before ? side : -side, 0, path)
        case let .niriColumnInsert(room, _):
            XCTAssertEqual(layout.niriColumn(containing: handle, in: room)?.windowHandles, [handle], path)
        case .workspaceMove,
             .newWorkspace: break
        case .floatingPlacement: XCTFail(path)
        }
    }

    func testSeededOverviewRejectsAFullscreenSourceBeforeEnteringMove() throws {
        let stage = try OverviewStage(self, rooms: [.dwindle(windows: 1), .niri(windows: 2)])
        let handle = stage.handles[0][0]
        let id = stage.workspaces[0]
        let engine = try XCTUnwrap(stage.controller.dwindleEngine)
        stage.manager.withEngineMutationScope(in: id) {
            XCTAssertTrue(engine.toggleFullscreen(for: handle.id, in: id))
        }
        stage.projection.activeInteractionMonitorId = stage.monitors[0].id
        stage.projection.selectedWindowHandle = handle
        stage.overview.move.toggle()
        XCTAssertNil(stage.projection.moving)
        XCTAssertNil(try stage.layout().dragTarget)
        let native = stage.handles[1][0]
        XCTAssertTrue(stage.manager.markNativeFullscreenSuspended(native.id, ownsNativeFocus: false))
        stage.projection.selectedWindowHandle = native
        stage.overview.move.toggle()
        XCTAssertNil(stage.projection.moving)
    }

    func testSeededOverviewMoveKeepsTheMarkAndLabelTogetherAfterZoom() throws {
        let fixture = try makeFixture(layouts: [.niri, .dwindle])
        let source = try placementWindow(1, in: fixture.workspaceIds[0], fixture)
        let anchor = try placementWindow(2, in: fixture.workspaceIds[1], fixture)
        let overview = try prepareDragOverview(fixture).overview
        let monitor = fixture.monitor.id
        let view = overview.projection
        view.activeInteractionMonitorId = monitor
        view.selectedWindowHandle = source
        overview.move.toggle()
        overview.move.edit("Window \(anchor.id.windowId)")
        let old = try XCTUnwrap(view.moving?.place)
        overview.input.zoom(.closer, on: monitor)
        let current = try XCTUnwrap(view.layoutsByMonitor[monitor])
        let new = try XCTUnwrap(current.dropMark(for: old.target))
        XCTAssertNotEqual(new.frame, old.frame)
        XCTAssertEqual(view.moving?.place?.frame, new.frame)
        overview.move.walk(.left)
        let walked = try XCTUnwrap(view.moving?.place)
        XCTAssertEqual(walked.frame, current.dropMark(for: walked.target)?.frame)
    }

    func testSeededOverviewCloseSkipsTheGoneWindowAndRestoresEarlierTransfers() async throws {
        for layouts: [LayoutType] in [[.niri, .niri], [.dwindle, .dwindle], [.niri, .dwindle], [.dwindle, .niri]] {
            let fixture = try makeFixture(layouts: layouts)
            let first = fixture.workspaceIds[0]
            let second = fixture.workspaceIds[1]
            let survivor = try placementWindow(1, in: first, fixture)
            let closed = try placementWindow(2, in: first, fixture)
            let anchor = try placementWindow(3, in: second, fixture)
            let controller = fixture.controller
            let manager = controller.workspaceManager
            let overview = try prepareDragOverview(fixture).overview
            for handle in [survivor, closed] {
                XCTAssertNotNil(overview.placeWindow(handle, at: .workspaceMove(workspaceId: second)))
                await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
            }
            try close(closed, in: controller, overview: overview)
            for redo in [false, true] {
                let step = try XCTUnwrap(overview.stepPlacementHistory(redo: redo), "\(layouts)")
                XCTAssertEqual(step.selectedHandle, survivor)
                await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
                XCTAssertEqual(manager.workspace(for: survivor.id), redo ? second : first)
                XCTAssertEqual(manager.workspace(for: anchor.id), second)
                XCTAssertNil(manager.workspace(for: closed.id))
                XCTAssertEqual(overview.selectedWindowHandle, survivor)
                XCTAssertNil(overview.stepPlacementHistory(redo: redo))
            }
        }
    }
}
