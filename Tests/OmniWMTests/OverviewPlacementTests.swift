// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
@testable import OmniWM
import XCTest

extension OverviewDragSessionRegressionTests {
    func testOverviewPlacementAtEveryDwindleEdgeAcrossLayouts() async throws {
        for layout in [LayoutType.niri, .dwindle] {
            for side in [Direction.left, .right, .up, .down] {
                let fixture = try makeFixture(layouts: [layout, .dwindle])
                let source = fixture.workspaceIds[0]
                let destination = fixture.workspaceIds[1]
                let moved = try placementWindow(1, in: source, fixture)
                let anchor = try placementWindow(2, in: destination, fixture)
                let prepared = try prepareDragOverview(fixture)
                let overview = prepared.overview
                let manager = fixture.controller.workspaceManager
                let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
                let target = OverviewDragTarget.dwindleInsert(
                    workspaceId: destination, targetHandle: anchor, direction: side
                )
                let places = overview.placements(in: prepared.layout, for: moved)
                let place = try XCTUnwrap(places[target])
                let frame = try XCTUnwrap(prepared.layout.window(for: anchor)?.overviewFrame)
                XCTAssertTrue(WindowMoveGeometry.targetFrame(in: frame, direction: side).contains(place.frame.center))
                XCTAssertEqual(overview.placeWindow(moved, at: target)?.selectedHandle, moved)
                await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
                try assertBeside(moved, anchor, side, in: destination, engine)
                XCTAssertEqual(overview.selectedWindowHandle, moved)
                XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.destinationWorkspaceId, source)
                await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
                XCTAssertEqual(manager.workspace(for: moved.id), source)
                XCTAssertNil(engine.findNode(for: moved.id, in: destination))
                XCTAssertEqual(overview.selectedWindowHandle, moved)
                XCTAssertNil(overview.stepPlacementHistory(redo: false))
                XCTAssertEqual(overview.stepPlacementHistory(redo: true)?.destinationWorkspaceId, destination)
                await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
                try assertBeside(moved, anchor, side, in: destination, engine)
                XCTAssertNil(overview.stepPlacementHistory(redo: true))
                XCTAssertEqual(overview.selectedWindowHandle, moved)
                XCTAssertEqual(fixture.focusRecorder.calls, 0)
                guard case .open = overview.state else { return XCTFail("History dismissed Overview") }
            }
        }
    }

    func testOverviewPlacementSplitsLocallyAndUndoRestoresTheTree() async throws {
        let fixture = try makeFixture(layouts: [.dwindle])
        let id = fixture.workspaceIds[0]
        let moved = try placementWindow(1, in: id, fixture)
        let anchor = try placementWindow(2, in: id, fixture)
        _ = try placementWindow(3, in: id, fixture)
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        let overview = try prepareDragOverview(fixture).overview
        let before = try XCTUnwrap(fixture.controller.workspaceManager.withEngineMutationScope(in: id) {
            engine.layoutSnapshot(in: id)
        })
        let target = OverviewDragTarget.dwindleInsert(workspaceId: id, targetHandle: anchor, direction: .up)
        XCTAssertEqual(overview.placeWindow(moved, at: target)?.selectedHandle, moved)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        try assertBeside(moved, anchor, .up, in: id, engine)
        XCTAssertNil(overview.placeWindow(moved, at: target))
        XCTAssertEqual(overview.input.handleHotkeyCommand(.sizing(.undo)), .handled)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertTrue(try before.matches(XCTUnwrap(engine.root(for: id))))
        XCTAssertEqual(overview.input.handleHotkeyCommand(.sizing(.redo)), .handled)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        try assertBeside(moved, anchor, .up, in: id, engine)
        XCTAssertEqual(overview.selectedWindowHandle, moved)
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    func testOverviewPlacementMovesOneMemberAndKeepsTheTargetGroupTogether() async throws {
        for sameWorkspace in [true, false] {
            let fixture = try makeFixture(layouts: [.dwindle, .dwindle])
            let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
            let source = fixture.workspaceIds[0]
            let destination = sameWorkspace ? source : fixture.workspaceIds[1]
            let left = try placementWindow(1, in: source, fixture)
            let moved = try placementWindow(2, in: source, fixture)
            try group(left, moved, in: source, fixture)
            let peer = try placementWindow(3, in: destination, fixture)
            let anchor = try placementWindow(4, in: destination, fixture)
            try group(peer, anchor, in: destination, fixture)
            let overview = try prepareDragOverview(fixture).overview
            let target = OverviewDragTarget.dwindleInsert(
                workspaceId: destination, targetHandle: anchor, direction: .right
            )
            XCTAssertEqual(overview.placeWindow(moved, at: target)?.selectedHandle, moved)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            try assertBeside(moved, anchor, .right, in: destination, engine)
            XCTAssertEqual(engine.tile(containing: moved.id, in: destination)?.members.map(\.token), [moved.id])
            XCTAssertTrue(engine.tile(containing: anchor.id, in: destination) === engine.tile(
                containing: peer.id,
                in: destination
            ))
            XCTAssertEqual(engine.tile(containing: left.id, in: source)?.members.map(\.token), [left.id])
            XCTAssertNotNil(overview.stepPlacementHistory(redo: false))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(engine.tile(containing: left.id, in: source)?.members.count, 2)
            XCTAssertTrue(engine.tile(containing: moved.id, in: source) === engine.tile(
                containing: left.id,
                in: source
            ))
            XCTAssertNotNil(overview.stepPlacementHistory(redo: true))
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            try assertBeside(moved, anchor, .right, in: destination, engine)
        }
    }

    func testOverviewPlacementRechecksSizesExclusionsAndFullscreenAtRelease() throws {
        let fixture = try makeFixture(layouts: [.niri, .dwindle])
        let source = fixture.workspaceIds[0]
        let destination = fixture.workspaceIds[1]
        let moved = try placementWindow(1, in: source, fixture)
        let anchor = try placementWindow(2, in: destination, fixture)
        let manager = fixture.controller.workspaceManager
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        let prepared = try prepareDragOverview(fixture)
        let target = OverviewDragTarget.dwindleInsert(
            workspaceId: destination, targetHandle: anchor, direction: .left
        )
        let above = OverviewDragTarget.dwindleInsert(
            workspaceId: destination, targetHandle: anchor, direction: .up
        )
        func places() -> OverviewPlacements {
            prepared.overview.placements(in: prepared.layout, for: moved)
        }
        XCTAssertNotNil(places()[target])
        let workingFrame = fixture.controller.layoutRefreshController.buildMonitorSnapshot(for: fixture.monitor)
            .workingFrame
        manager.withEngineMutationScope(in: destination) {
            engine.updateWindowConstraints(
                for: anchor.id, constraints: WindowSizeConstraints(
                    minSize: CGSize(width: workingFrame.width, height: 1), maxSize: .zero, isFixed: false
                )
            )
        }
        XCTAssertNil(places()[target])
        XCTAssertNotNil(places()[above])
        XCTAssertNil(prepared.overview.placeWindow(moved, at: target))
        manager.withEngineMutationScope(in: destination) {
            engine.updateWindowConstraints(for: anchor.id, constraints: .unconstrained)
            engine.setExcludedTokens([anchor.id], in: destination)
        }
        XCTAssertNil(places()[above])
        XCTAssertNil(prepared.overview.placeWindow(moved, at: above))
        manager.withEngineMutationScope(in: destination) {
            engine.setExcludedTokens([], in: destination)
            XCTAssertTrue(engine.toggleFullscreen(for: anchor.id, in: destination))
        }
        XCTAssertNil(places()[target])
        XCTAssertNil(places()[.workspaceMove(workspaceId: destination)])
        XCTAssertNil(prepared.overview.placeWindow(moved, at: target))
        XCTAssertNil(prepared.overview.placeWindow(moved, at: .workspaceMove(workspaceId: destination)))
        XCTAssertNil(prepared.overview.stepPlacementHistory(redo: false))
        XCTAssertEqual(manager.workspace(for: moved.id), source)
    }

    func testOverviewPlacementRejectsOversizedStackBeforeMovingOutOfDwindle() throws {
        let fixture = try makeFixture(layouts: [.dwindle, .niri])
        let source = fixture.workspaceIds[0]
        let destination = fixture.workspaceIds[1]
        let moved = try placementWindow(1, in: source, fixture)
        let anchor = try placementWindow(2, in: destination, fixture)
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let prepared = try prepareDragOverview(fixture)
        let target = OverviewDragTarget.niriWindowInsert(
            workspaceId: destination, targetHandle: anchor, position: .before
        )
        XCTAssertNotNil(prepared.overview.placements(in: prepared.layout, for: moved)[target])
        let node = try XCTUnwrap(controller.niriEngine?.findNode(for: anchor, in: destination))
        manager.withEngineMutationScope(in: destination) {
            node.constraints = WindowSizeConstraints(
                minSize: fixture.monitor.frame.size, maxSize: .zero, isFixed: false
            )
        }
        XCTAssertNil(prepared.overview.placements(in: prepared.layout, for: moved)[target])
        XCTAssertNil(prepared.overview.placeWindow(moved, at: target))
        XCTAssertEqual(manager.workspace(for: moved.id), source)
        XCTAssertNil(prepared.overview.stepPlacementHistory(redo: false))
    }

    func testOverviewHistoryKeyboardDoesNotStealSearchOrRepeat() {
        for redo in [false, true] {
            let modifiers: NSEvent.ModifierFlags = redo ? [.command, .shift] : .command
            XCTAssertEqual(OverviewInputHandler.keyHandlingResult(
                keyCode: UInt16(kVK_ANSI_Z), modifierFlags: modifiers, characters: "z"
            ).action, .history(redo: redo))
            XCTAssertEqual(OverviewInputHandler.keyHandlingResult(
                keyCode: UInt16(kVK_ANSI_Z), modifierFlags: modifiers, characters: "z", isRepeat: true
            ).action, .consume)
        }
        XCTAssertEqual(OverviewInputHandler.keyHandlingResult(
            keyCode: UInt16(kVK_ANSI_Z), modifierFlags: [], characters: "z"
        ).action, .editSearch(.insert("z")))
    }

    func testOverviewPlacementUndoUsesTheKeyThatTypesZ() {
        let physical = UInt16(kVK_ANSI_Z)
        let typed = UInt16(kVK_ANSI_Y)
        let keys = PresentationShortcuts(bindings: HotkeyBindingRegistry.defaults(), layout: [
            physical: KeyboardLayoutKeyCode.letter("y"), typed: KeyboardLayoutKeyCode.letter("z")
        ])
        XCTAssertEqual(OverviewInputHandler.keyHandlingResult(
            keyCode: typed, modifierFlags: .command, characters: "z", shortcuts: keys
        ).action, .history(redo: false))
        XCTAssertEqual(OverviewInputHandler.keyHandlingResult(
            keyCode: physical, modifierFlags: .command, characters: "y", shortcuts: keys
        ).action, .consume)
    }

    func testOverviewPlacementMouseReleasesOnTheTopOfADwindleTile() async throws {
        let fixture = try makeFixture(layouts: [.niri, .dwindle])
        let source = fixture.workspaceIds[0]
        let destination = fixture.workspaceIds[1]
        let moved = try placementWindow(1, in: source, fixture)
        let anchor = try placementWindow(2, in: destination, fixture)
        let prepared = try prepareDragOverview(fixture)
        let frame = try XCTUnwrap(prepared.layout.window(for: anchor)?.overviewFrame)
        var point = WindowMoveGeometry.targetFrame(in: frame, direction: .up).center
        point.x -= prepared.layout.scrollOffset.x
        point.y -= prepared.layout.scrollOffset.y
        let overview = prepared.overview
        let display = fixture.monitor.id
        overview.drag.beginDrag(on: display, handle: moved, startPoint: .zero)
        overview.drag.updateDrag(on: display, at: point)
        XCTAssertEqual(
            overview.drag.layout(on: display)?.dragTarget,
            .dwindleInsert(workspaceId: destination, targetHandle: anchor, direction: .up)
        )
        overview.drag.endDrag(on: display, at: point)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        try assertBeside(moved, anchor, .up, in: destination, engine)
        XCTAssertEqual(overview.selectedWindowHandle, moved)
        XCTAssertEqual(overview.stepPlacementHistory(redo: false)?.selectedHandle, moved)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(fixture.controller.workspaceManager.workspace(for: moved.id), source)
        XCTAssertEqual(fixture.focusRecorder.calls, 0)
    }

    private func group(
        _ anchor: WindowHandle, _ member: WindowHandle, in id: WorkspaceDescriptor.ID, _ fixture: PlacementFixture
    ) throws {
        let engine = try XCTUnwrap(fixture.controller.dwindleEngine)
        fixture.controller.workspaceManager.withEngineMutationScope(in: id) {
            XCTAssertTrue(engine.groupWindow(member.id, into: anchor.id, in: id))
        }
        XCTAssertTrue(engine.tile(containing: member.id, in: id) === engine.tile(containing: anchor.id, in: id))
    }

    private func assertBeside(
        _ moved: WindowHandle, _ anchor: WindowHandle, _ side: Direction,
        in id: WorkspaceDescriptor.ID, _ engine: DwindleLayoutEngine
    ) throws {
        let node = try XCTUnwrap(engine.findNode(for: moved.id, in: id))
        let parent = try XCTUnwrap(node.parent)
        XCTAssertTrue(node.sibling() === engine.findNode(for: anchor.id, in: id))
        XCTAssertEqual(parent.splitOrientation, side.dwindleOrientation)
        XCTAssertEqual(node.isFirstChild(of: parent), side == .left || side == .down)
    }
}

extension OverviewDragSessionRegressionTests {
    final class FocusRecorder {
        var calls = 0
    }

    struct PlacementFixture {
        let controller: WMController
        let workspaceIds: [WorkspaceDescriptor.ID]
        let monitor: Monitor
        let focusRecorder: FocusRecorder
    }

    func makeFixture(layouts: [LayoutType]) throws -> PlacementFixture {
        let recorder = FocusRecorder()
        let (controller, monitors) = makeController { recorder.calls += 1 }
        let monitor = try XCTUnwrap(monitors.first)
        let manager = controller.workspaceManager
        controller.settings.workspaces.configurations = layouts.enumerated().map { index, layout in
            WorkspaceConfiguration(name: String(index + 1), monitorAssignment: .main, layoutType: layout)
        }
        manager.applyMonitorConfigurationChange([monitor])
        manager.applySettings()
        controller.niriLayoutHandler.syncMonitorsToNiriEngine()
        let ids = try layouts.indices.map { try XCTUnwrap(manager.workspaceId(named: String($0 + 1))) }
        XCTAssertTrue(manager.setActiveWorkspace(ids[0], on: monitor.id))
        return PlacementFixture(controller: controller, workspaceIds: ids, monitor: monitor, focusRecorder: recorder)
    }

    func placementWindow(
        _ id: Int, in workspace: WorkspaceDescriptor.ID, _ fixture: PlacementFixture
    ) throws -> WindowHandle {
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let pid: pid_t = 461_100
        let token = manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: id),
            pid: pid, windowId: id, to: workspace
        )
        manager.withEngineMutationScope(in: workspace) {
            switch manager.activeLayoutKind(for: workspace) {
            case .niri:
                _ = controller.niriEngine?.addWindow(token: token, to: workspace, afterSelection: nil)
            case .dwindle:
                _ = controller.dwindleEngine?.addWindow(token: token, to: workspace, activeWindowFrame: nil)
            }
        }
        return try XCTUnwrap(manager.handle(for: token))
    }

    func prepareDragOverview(
        _ fixture: PlacementFixture
    ) throws -> (overview: OverviewController, layout: OverviewLayout) {
        var environment = OverviewEnvironment()
        environment.windowTitle = { "Window \($0.windowId)" }
        let frame = fixture.monitor.visibleFrame
        environment.windowFrame = { _ in frame }
        let overview = OverviewController(
            wmController: fixture.controller, motionPolicy: fixture.controller.motionPolicy, environment: environment
        )
        overview.prepareOpenState()
        overview.onAnimationComplete(state: .open)
        return (overview, try XCTUnwrap(overview.drag.layout(on: fixture.monitor.id)))
    }
}
