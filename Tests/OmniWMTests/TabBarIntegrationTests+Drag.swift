// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

extension TabBarIntegrationTests {
    @MainActor
    struct DragFixture {
        let controller: WMController
        let workspaceId: WorkspaceDescriptor.ID
        let monitor: Monitor
        let tokens: [WindowToken]
        let blocker: (task: Task<Void, Never>, completion: AsyncStream<Void>.Continuation)?

        var handler: MouseEventHandler {
            controller.mouseEventHandler
        }

        var manager: WorkspaceManager {
            controller.workspaceManager
        }

        func finish() {
            blocker?.completion.finish()
            blocker?.task.cancel()
            controller.hasStartedServices = false
            controller.layoutRefreshController.resetState()
            handler.cleanup()
            controller.tabRailManager.removeAll()
            controller.surfaceReconciler.cleanup()
            controller.axManager.cleanup()
        }

        func pressOnBar(
            of info: TabRailInfo, token: WindowToken, among infos: [TabRailInfo]? = nil
        ) throws -> (point: CGPoint, target: TabRailDropTarget) {
            let manager = controller.tabRailManager
            manager.updateRails(infos ?? [info], style: controller.tabRailStyle)
            let window = try XCTUnwrap(manager.existingWindow(for: info.key) as? TabRailWindow)
            let index = try XCTUnwrap(info.tabs.first { $0.token == token }?.visualIndex)
            let frame = window.appliedFrame
            let point = CGPoint(
                x: frame.minX + frame.width * (CGFloat(index) + 0.5) / CGFloat(info.tabCount),
                y: frame.midY
            )
            let target = try XCTUnwrap(manager.dragTarget(at: point))
            return (point, target)
        }

        func beginPull(
            _ info: TabRailInfo, token: WindowToken, from press: CGPoint, target: TabRailDropTarget,
            to location: CGPoint
        ) {
            handler.pressedMouseButtonsProvider = { MouseEventHandler.MouseButton.left.pressedMask }
            handler.handleTabRailDrag(TabRailDrag(
                info: info, visualIndex: target.visualIndex, token: token, location: location, pressLocation: press
            ))
        }
    }

    func makeDragFixture(layout: LayoutType, pid: pid_t) throws -> DragFixture {
        let controller = WindowAdmissionTestSupport.controller(prefix: "TabBarIntegrationTests")
        controller.settings.borders.enabled = false
        controller.settings.workspaceBar.enabled = false
        controller.settings.animationsEnabled = false
        controller.motionPolicy.animationsEnabled = false
        let monitor = Monitor(
            id: .init(displayId: 20_032), displayId: 20_032, frame: workingFrame, visibleFrame: workingFrame,
            hasNotch: false, name: "Top Bar Drag"
        )
        controller.settings.workspaces.configurations = [
            WorkspaceConfiguration(
                name: "1", monitorAssignment: .specificDisplay(OutputId(from: monitor)), layoutType: layout
            )
        ]
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([monitor])
        manager.applySettings()
        let workspaceId = try XCTUnwrap(manager.workspaceId(named: "1"))
        XCTAssertTrue(manager.setActiveWorkspace(workspaceId, on: monitor.id, updateInteractionMonitor: true))
        controller.setTabRailPosition(.top)
        let tokens = (0 ..< 4).map { WindowToken(pid: pid, windowId: Int(pid) + $0) }
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            manager.setCachedConstraints(.unconstrained, for: token)
        }
        let fixture = layout == .dwindle
            ? try buildDwindle(controller, workspaceId, monitor, tokens)
            : try buildNiri(controller, workspaceId, monitor, tokens)
        controller.hasStartedServices = true
        addTeardownBlock { @MainActor in fixture.finish() }
        return fixture
    }

    func buildDwindle(
        _ controller: WMController, _ workspaceId: WorkspaceDescriptor.ID, _ monitor: Monitor, _ tokens: [WindowToken]
    ) throws -> DragFixture {
        controller.enableDwindleLayout()
        let engine = try XCTUnwrap(controller.dwindleEngine)
        controller.workspaceManager.withEngineMutationScope(in: workspaceId) {
            controller.dwindleLayoutHandler.applyResolvedSettings(
                controller.resolvedDwindleSettings(for: monitor), to: engine
            )
            for token in tokens {
                _ = engine.setPreselection(.right, in: workspaceId)
                _ = engine.addWindow(token: token, to: workspaceId, activeWindowFrame: nil)
            }
            XCTAssertTrue(engine.groupWindow(tokens[1], into: tokens[0], in: workspaceId))
            XCTAssertTrue(engine.groupWindow(tokens[3], into: tokens[2], in: workspaceId))
        }
        controller.layoutRefreshController.resetState()
        let (events, completion) = AsyncStream<Void>.makeStream()
        let task = Task { @MainActor in
            var iterator = events.makeAsyncIterator()
            _ = await iterator.next()
        }
        controller.layoutRefreshController.layoutState.activeRefreshTask = task
        controller.layoutRefreshController.layoutState.activeRefresh = .init(
            kind: .immediateRelayout, reason: .layoutCommand, affectedWorkspaceIds: [workspaceId]
        )
        let fixture = DragFixture(
            controller: controller, workspaceId: workspaceId, monitor: monitor, tokens: tokens,
            blocker: (task, completion)
        )
        completeDwindleLayout(fixture)
        return fixture
    }

    func completeDwindleLayout(_ fixture: DragFixture) {
        let controller = fixture.controller
        fixture.manager.withBatchedLayoutBuild {
            controller.dwindleLayoutHandler.layoutWithDwindleEngine(activeWorkspaces: [fixture.workspaceId])
        }
        let refresh = controller.layoutRefreshController
        if let pending = refresh.layoutState.pendingRefresh, let blocker = fixture.blocker {
            let blocked = refresh.layoutState.activeRefresh
            refresh.layoutState.pendingRefresh = nil
            refresh.layoutState.activeRefresh = pending
            refresh.finishRefresh(pending, didComplete: true, generation: refresh.layoutState.refreshGeneration)
            refresh.layoutState.activeRefreshTask = blocker.task
            refresh.layoutState.activeRefresh = blocked
        }
    }

    func buildNiri(
        _ controller: WMController, _ workspaceId: WorkspaceDescriptor.ID, _ monitor: Monitor, _ tokens: [WindowToken]
    ) throws -> DragFixture {
        controller.enableNiriLayout()
        controller.updateNiriConfig(edgePeekShare: controller.edgePeekShare)
        let engine = try XCTUnwrap(controller.niriEngine)
        var previous: NiriWindow?
        for token in tokens {
            previous = engine.addWindow(token: token, to: workspaceId, afterSelection: previous?.id)
        }
        let head = try XCTUnwrap(engine.findNode(for: tokens[1], in: workspaceId))
        let joiner = try XCTUnwrap(engine.findNode(for: tokens[2], in: workspaceId))
        let column = try XCTUnwrap(engine.findColumn(containing: head, in: workspaceId))
        let source = try XCTUnwrap(engine.findColumn(containing: joiner, in: workspaceId))
        controller.workspaceManager.withEngineMutationScope(in: workspaceId) {
            engine.moveWindowToColumn(joiner, from: source, to: column, in: workspaceId)
            source.remove()
            column.displayMode = .tabbed
            column.setActiveTileIdx(1)
            engine.updateTabbedColumnVisibility(column: column)
        }
        for column in engine.columns(in: workspaceId) {
            column.width = .proportion(1.0 / 3.0)
            column.cachedWidth = 0
        }
        let gap = controller.innerGap(for: monitor)
        let frames = engine.calculateLayoutWithVisibility(
            state: controller.workspaceManager.niriViewportState(for: workspaceId),
            workspaceId: workspaceId,
            monitorFrame: controller.insetWorkingFrame(for: monitor),
            gaps: (horizontal: gap, vertical: gap),
            orientation: controller.settings.monitors.effectiveOrientation(for: monitor),
            animationTime: nil
        ).frames
        for (token, frame) in frames {
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: frame)
        }
        controller.axEventHandler.windowInfoProvider = { windowId in
            guard let token = tokens.first(where: { $0.windowId == Int(windowId) }) else { return nil }
            return WindowServerInfo(id: windowId, pid: token.pid, level: 0, frame: frames[token] ?? .zero)
        }
        controller.layoutRefreshController.resetState()
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        return DragFixture(
            controller: controller,
            workspaceId: workspaceId,
            monitor: monitor,
            tokens: tokens,
            blocker: nil
        )
    }

    func testNiriTabDragPullsTheWindowOut() throws {
        let fixture = try makeDragFixture(layout: .niri, pid: 20_350)
        let (kept, pulled, neighbour) = (fixture.tokens[1], fixture.tokens[2], fixture.tokens[3])
        let controller = fixture.controller
        let engine = try XCTUnwrap(controller.niriEngine)
        let tabbed = try XCTUnwrap(engine.findNode(for: kept, in: fixture.workspaceId).flatMap {
            engine.findColumn(containing: $0, in: fixture.workspaceId)
        })
        XCTAssertEqual(controller.tabRailStyle, .topBar)
        let info = try XCTUnwrap(controller.niriLayoutHandler.desiredTabRailInfos().first {
            $0.owner == .niriColumn(tabbed.id)
        })
        let (press, target) = try fixture.pressOnBar(of: info, token: pulled)
        XCTAssertEqual(target.token, pulled)
        XCTAssertEqual(target.owner, .niriColumn(tabbed.id))
        let start = try XCTUnwrap(engine.liveWindowFrame(
            of: try XCTUnwrap(engine.findNode(for: pulled, in: fixture.workspaceId)),
            in: tabbed,
            context: try XCTUnwrap(fixture.handler.liveColumnContext(for: fixture.workspaceId)),
            state: fixture.manager.niriViewportState(for: fixture.workspaceId)
        ))
        fixture.handler.nativeWindowFrameProvider = { _ in start }

        fixture.beginPull(
            info, token: pulled, from: press, target: target,
            to: CGPoint(x: press.x, y: press.y - MoveConfiguration.default.dragThreshold - 4)
        )

        XCTAssertTrue(fixture.handler.isLiveColumnDragActive)
        XCTAssertEqual(engine.liveColumnMove?.pullsTab, true)
        XCTAssertEqual(tabbed.windowNodes.map(\.token), [kept])
        XCTAssertEqual(tabbed.displayMode, .normal)
        XCTAssertNil(controller.niriLayoutHandler.desiredTabRailInfos().first { $0.owner == .niriColumn(tabbed.id) })

        let neighbourFrame = try XCTUnwrap(engine.columns(in: fixture.workspaceId).last?.frame)
        let away = CGPoint(x: neighbourFrame.midX, y: neighbourFrame.midY)
        fixture.handler.dispatchMouseDragged(at: away)
        fixture.handler.dispatchMouseUp(at: away)

        XCTAssertNil(engine.liveColumnMove)
        XCTAssertFalse(fixture.handler.isLiveColumnDragActive)
        let pulledNode = try XCTUnwrap(engine.findNode(for: pulled, in: fixture.workspaceId))
        let home = try XCTUnwrap(engine.findColumn(containing: pulledNode, in: fixture.workspaceId))
        XCTAssertEqual(home.windowNodes.map(\.token), [pulled])
        XCTAssertNotEqual(home.id, tabbed.id)
        XCTAssertEqual(tabbed.windowNodes.map(\.token), [kept])
        XCTAssertNotNil(engine.findNode(for: neighbour, in: fixture.workspaceId))
    }

    func testDwindleTabDragDropsOntoAnotherTopBar() throws {
        let fixture = try makeDragFixture(layout: .dwindle, pid: 20_360)
        let (kept, pulled, target, fourth) = (
            fixture.tokens[0],
            fixture.tokens[1],
            fixture.tokens[2],
            fixture.tokens[3]
        )
        let controller = fixture.controller
        let engine = try XCTUnwrap(controller.dwindleEngine)
        XCTAssertEqual(controller.tabRailStyle, .topBar)
        let tile = try XCTUnwrap(engine.tile(containing: pulled, in: fixture.workspaceId))
        let infos = controller.dwindleLayoutHandler.desiredTabRailInfos()
        let info = try XCTUnwrap(infos.first { $0.owner == .dwindleTile(tile.id) })
        let (press, resolved) = try fixture.pressOnBar(of: info, token: pulled, among: infos)
        XCTAssertEqual(resolved.token, pulled)
        XCTAssertEqual(resolved.owner, .dwindleTile(tile.id))
        let content = try XCTUnwrap(engine.currentFrames(in: fixture.workspaceId)[pulled])
        fixture.handler.nativeWindowFrameProvider = { _ in content }
        XCTAssertLessThanOrEqual(content.maxY, info.tileFrame.maxY - TabBarMetrics.reservedHeight)

        let inside = CGPoint(x: press.x, y: content.maxY - MoveConfiguration.default.dragThreshold)
        fixture.beginPull(info, token: pulled, from: press, target: resolved, to: inside)
        completeDwindleLayout(fixture)
        XCTAssertEqual(fixture.handler.liveDragSession?.carriedWindow?.token, pulled)
        XCTAssertEqual(engine.tile(containing: kept, in: fixture.workspaceId)?.members.map(\.token), [kept])

        let targetTile = try XCTUnwrap(engine.tile(containing: fourth, in: fixture.workspaceId))
        let targetInfo = try XCTUnwrap(controller.dwindleLayoutHandler.desiredTabRailInfos().first {
            $0.owner == .dwindleTile(targetTile.id)
        })
        let (point, hit) = try fixture.pressOnBar(
            of: targetInfo, token: fourth, among: controller.dwindleLayoutHandler.desiredTabRailInfos()
        )
        XCTAssertEqual(hit.owner, .dwindleTile(targetTile.id))
        XCTAssertEqual(hit.token, fourth)
        fixture.handler.dispatchMouseDragged(at: point)
        completeDwindleLayout(fixture)
        fixture.handler.pressedMouseButtonsProvider = { 0 }
        fixture.handler.dispatchMouseUp(at: point)
        completeDwindleLayout(fixture)

        let order = try XCTUnwrap(
            engine.root(for: fixture.workspaceId)?.collectAllLeaves().compactMap { $0.tile?.members.map(\.token) }
        )
        XCTAssertEqual(order.first, [kept])
        let joined = try XCTUnwrap(order.last)
        XCTAssertEqual(Set(joined), [target, fourth, pulled])
        XCTAssertEqual(joined.firstIndex(of: pulled), hit.visualIndex)
        XCTAssertNil(fixture.handler.liveDragSession?.carriedWindow)
        XCTAssertNil(engine.liveMoveWorkspaceId)
    }

    @MainActor
    struct DwindlePull {
        let fixture: DragFixture
        let engine: DwindleLayoutEngine
        let press: CGPoint
        let targetInfo: TabRailInfo
        let targetPoint: CGPoint

        var tiles: [[WindowToken]] {
            engine.root(for: fixture.workspaceId)?.collectAllLeaves().compactMap { $0.tile?.members.map(\.token) } ?? []
        }
    }

    func pullDwindleTabOut(pid: pid_t) throws -> DwindlePull {
        let fixture = try makeDragFixture(layout: .dwindle, pid: pid)
        let (pulled, fourth) = (fixture.tokens[1], fixture.tokens[3])
        let controller = fixture.controller
        let engine = try XCTUnwrap(controller.dwindleEngine)
        let infos = controller.dwindleLayoutHandler.desiredTabRailInfos()
        let info = try XCTUnwrap(infos.first { $0.tabs.contains { $0.token == pulled } })
        let (press, resolved) = try fixture.pressOnBar(of: info, token: pulled, among: infos)
        let content = try XCTUnwrap(engine.currentFrames(in: fixture.workspaceId)[pulled])
        fixture.handler.nativeWindowFrameProvider = { _ in content }
        let inside = CGPoint(x: press.x, y: content.maxY - MoveConfiguration.default.dragThreshold)
        fixture.beginPull(info, token: pulled, from: press, target: resolved, to: inside)
        completeDwindleLayout(fixture)
        XCTAssertEqual(fixture.handler.liveDragSession?.carriedWindow?.token, pulled)

        let pulledInfos = controller.dwindleLayoutHandler.desiredTabRailInfos()
        let targetInfo = try XCTUnwrap(pulledInfos.first { $0.tabs.contains { $0.token == fourth } })
        let (point, _) = try fixture.pressOnBar(of: targetInfo, token: fourth, among: pulledInfos)
        let pull = DwindlePull(
            fixture: fixture, engine: engine, press: press, targetInfo: targetInfo, targetPoint: point
        )
        XCTAssertEqual(pull.tiles.first, [fixture.tokens[0]])
        return pull
    }

    func moveDwindlePull(_ pull: DwindlePull, to point: CGPoint) {
        let controller = pull.fixture.controller
        controller.tabRailManager.updateRails(
            controller.dwindleLayoutHandler.desiredTabRailInfos(), style: controller.tabRailStyle
        )
        pull.fixture.handler.dispatchMouseDragged(at: point)
        completeDwindleLayout(pull.fixture)
    }

    func dropDwindlePull(_ pull: DwindlePull, at point: CGPoint) {
        pull.fixture.handler.pressedMouseButtonsProvider = { 0 }
        pull.fixture.handler.dispatchMouseUp(at: point)
        completeDwindleLayout(pull.fixture)
        XCTAssertNil(pull.fixture.handler.liveDragSession?.carriedWindow)
        XCTAssertNil(pull.engine.liveMoveWorkspaceId)
    }

    func testDwindleTabStaysInTheGroupWhileThePointerMovesAlongItsTopBar() throws {
        let pull = try pullDwindleTabOut(pid: 20_390)
        let tokens = pull.fixture.tokens
        let release = CGPoint(x: pull.targetPoint.x + 6, y: pull.targetPoint.y)
        for x in stride(from: pull.targetPoint.x, through: release.x, by: 1) {
            moveDwindlePull(pull, to: CGPoint(x: x, y: release.y))
        }
        dropDwindlePull(pull, at: release)

        XCTAssertEqual(pull.tiles.first, [tokens[0]])
        let joined = try XCTUnwrap(pull.tiles.last)
        XCTAssertEqual(Set(joined), Set(tokens[1...]))
        let bar = pull.targetInfo.tileFrame
        let slot = Int((release.x - bar.minX) / bar.width * CGFloat(joined.count))
        XCTAssertEqual(joined.firstIndex(of: tokens[1]), slot)
    }

    func testDwindleTargetBarStaysInPlaceWhileATabMovesTowardItAlongTheTop() throws {
        let pull = try pullDwindleTabOut(pid: 20_400)
        let tokens = pull.fixture.tokens
        let handler = pull.fixture.controller.dwindleLayoutHandler
        let bar = pull.targetInfo.tileFrame
        let y = pull.targetPoint.y
        for x in stride(from: pull.press.x, to: bar.minX, by: 20) {
            moveDwindlePull(pull, to: CGPoint(x: x, y: y))
            let info = handler.desiredTabRailInfos().first { $0.owner == pull.targetInfo.owner }
            XCTAssertEqual(info?.tileFrame, bar, "pointer at \(x)")
        }
        moveDwindlePull(pull, to: pull.targetPoint)
        dropDwindlePull(pull, at: pull.targetPoint)

        XCTAssertEqual(pull.tiles.first, [tokens[0]])
        XCTAssertEqual(pull.tiles.last.map(Set.init), Set(tokens[1...]))
    }

    func testDwindleTabStillDropsOnTheTopEdgeWithoutATopBarThere() throws {
        let pull = try pullDwindleTabOut(pid: 20_410)
        let controller = pull.fixture.controller
        controller.tabRailManager.removeAll()
        let top = CGPoint(x: pull.press.x + 60, y: pull.targetPoint.y)
        pull.fixture.handler.dispatchMouseDragged(at: top)
        completeDwindleLayout(pull.fixture)
        let info = controller.dwindleLayoutHandler.desiredTabRailInfos().first { $0.owner == pull.targetInfo.owner }
        let movedDown = try XCTUnwrap(info).tileFrame
        XCTAssertLessThan(movedDown.maxY, pull.targetInfo.tileFrame.maxY)
        dropDwindlePull(pull, at: top)
        let dropped = controller.dwindleLayoutHandler.desiredTabRailInfos()
            .first { $0.owner == pull.targetInfo.owner }
        XCTAssertEqual(dropped?.tileFrame, movedDown)
    }
}
