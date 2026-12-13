// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceKeyboardFocusHandoffTests: XCTestCase {
    func testMergedRefreshFrontsBeforeSubmittingKeyboardPlacement() throws {
        let fixture = try fixture()
        let plan = try fixture.makePlan()
        let destinationLayout = try XCTUnwrap(plan.workspacePlans.first { $0.workspaceId == fixture.destination })
        let viewport = destinationLayout.sessionPatch.viewportState
            ?? fixture.manager.niriViewportState(for: fixture.destination)
        XCTAssertEqual(viewport.selectedNodeId, fixture.alternateNode)
        fixture.refresh.applyEffectPlan(plan, controller: fixture.controller)

        XCTAssertEqual(fixture.events.values, [.focus(fixture.target), .raise, .placement])
        XCTAssertEqual(fixture.manager.niriViewportState(for: fixture.destination).selectedNodeId, fixture.targetNode)
        XCTAssertTrue(fixture.settlement.sealed)
        XCTAssertTrue(fixture.swipe.isCurrent(fixture.flight))
        XCTAssertEqual(fixture.manager.pendingFocusedToken, fixture.target)
    }

    func testNewerManagedFocusSupersedesKeyboardPlacement() throws {
        let fixture = try fixture()
        XCTAssertNotNil(fixture.controller.focusWindow(fixture.alternate))
        let plan = try fixture.makePlan()
        fixture.refresh.applyEffectPlan(plan, controller: fixture.controller)

        XCTAssertEqual(fixture.events.values, [.focus(fixture.alternate), .raise])
        XCTAssertEqual(fixture.manager.pendingFocusedToken, fixture.alternate)
        XCTAssertFalse(fixture.settlement.sealed)
        XCTAssertFalse(fixture.swipe.isCurrent(fixture.flight))
    }

    func testForwardedHandoffWithAnIneligibleTargetLetsRecoveryChooseAnotherWindow() throws {
        let fixture = try fixture()
        let plan = try fixture.makePlan { manager in
            XCTAssertTrue(manager.setWindowMinimized(true, token: fixture.target))
        }
        let action = try XCTUnwrap(plan.postLayoutActions.first)
        XCTAssertTrue(action.isCurrent(using: fixture.manager))
        fixture.refresh.applyEffectPlan(plan, controller: fixture.controller)

        XCTAssertEqual(fixture.events.values, [.focus(fixture.alternate), .raise])
        XCTAssertEqual(fixture.manager.pendingFocusedToken, fixture.alternate)
        XCTAssertFalse(fixture.settlement.sealed)
    }

    func testStaleLayoutGateKeepsGenericFocusRecovery() throws {
        let fixture = try fixture()
        fixture.manager.noteInvalidation(workspaceId: fixture.destination, domains: .layout)
        let plan = try fixture.makePlan()
        fixture.refresh.applyEffectPlan(plan, controller: fixture.controller)

        XCTAssertEqual(fixture.events.values, [.focus(fixture.target), .raise])
        XCTAssertEqual(fixture.manager.pendingFocusedToken, fixture.target)
        XCTAssertFalse(fixture.settlement.sealed)
        XCTAssertFalse(fixture.swipe.isCurrent(fixture.flight))
    }

    private enum Event: Equatable {
        case focus(WindowToken), raise, placement
    }

    private final class Events {
        var values: [Event] = []
    }

    private struct TrackedWindow {
        let token: WindowToken
        let node: NodeId
    }

    @MainActor
    private struct Fixture {
        let controller: WMController
        let monitor: Monitor
        let destination: WorkspaceDescriptor.ID
        let target: WindowToken
        let alternate: WindowToken
        let targetNode: NodeId
        let alternateNode: NodeId
        let flight: WorkspaceSwipePresentation.Flight
        let settlement: AXFrameSettlement
        let events: Events

        var manager: WorkspaceManager {
            controller.workspaceManager
        }

        var refresh: LayoutRefreshController {
            controller.layoutRefreshController
        }

        var swipe: WorkspaceSwipePresentation {
            refresh.workspaceSwipe
        }

        func makePlan(mutateDuringRescan: (WorkspaceManager) -> Void = { _ in }) throws -> EffectPlan {
            let pending = try XCTUnwrap(refresh.layoutState.pendingRefresh)
            XCTAssertEqual(pending.kind, .fullRescan)
            XCTAssertEqual(pending.postLayoutActions.count, [flight].count)
            refresh.layoutState.pendingRefresh = nil
            let current = pending.postLayoutActions.map { $0.currentWorkspaces(using: manager) }
            mutateDuringRescan(manager)
            return refresh.buildFullRescanLayoutPlan(
                .init(
                    removalPayloads: pending.windowRemovalPayloads,
                    relayoutWorkspaceIds: refresh.resolvedScheduledWorkspaceIds(pending),
                    postLayoutActions: pending.postLayoutActions,
                    postLayoutActionWorkspacesCurrentAtMutation: current
                ),
                context: .init(
                    controller: controller,
                    enumerationSnapshot: .init(
                        windows: [], successfullyEnumeratedPIDs: [], failedPIDs: [], authoritativeTargetPIDs: [],
                        exactWindowIds: nil, identityAliasesByWindowId: [:], windowServerInfoByWindowId: [:]
                    ),
                    scope: pending.rescanScope, focusedWorkspaceId: destination, screenFrames: [monitor.frame]
                ),
                affectedWorkspaceIds: [destination]
            )
        }
    }

    private func fixture() throws -> Fixture {
        let events = Events()
        let controller = WindowAdmissionTestSupport.controller(windowFocusOperations: .init(
            activateApp: { _ in },
            focusSpecificWindow: { pid, windowId, _ in
                events.values.append(.focus(WindowToken(pid: pid, windowId: Int(windowId))))
            },
            raiseWindow: { _ in events.values.append(.raise) }
        ))
        let refresh = controller.layoutRefreshController
        refresh.layoutState.isRefreshSuspendedForLockScreen = true
        let manager = controller.workspaceManager
        let source = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "1",
            layoutType: .niri,
            controller: controller
        ))
        let destination = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2",
            layoutType: .niri,
            controller: controller
        ))
        let monitor = makeMonitor()
        manager.applyMonitorConfigurationChange([monitor])
        manager.assignWorkspaceToMonitor(destination, monitorId: monitor.id)
        _ = manager.setActiveWorkspace(source, on: monitor.id)
        XCTAssertEqual(manager.activeWorkspace(on: monitor.id)?.id, source)
        let windows = try trackWindows(source: source, destination: destination, controller: controller)
        refresh.requestFullRescan(reason: .staleFullRescan, scope: .all)
        let flight = commitKeyboardFlight(from: source, to: destination, on: monitor, controller: controller)
        let settlement = try XCTUnwrap(flight.settlement)
        let onChange = settlement.onChange
        settlement.onChange = { [weak settlement] in
            if settlement?.sealed == true { events.values.append(.placement) }
            onChange?()
        }
        addTeardownBlock { @MainActor in
            refresh.workspaceSwipe.cancelAll(reason: "test")
            refresh.resetState()
        }
        return Fixture(
            controller: controller, monitor: monitor, destination: destination, target: windows.target.token,
            alternate: windows.alternate.token, targetNode: windows.target.node, alternateNode: windows.alternate.node,
            flight: flight, settlement: settlement, events: events
        )
    }

    private func makeMonitor() -> Monitor {
        let displayId: CGDirectDisplayID = 81
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 900)
        return Monitor(
            id: .init(displayId: displayId),
            displayId: displayId,
            frame: screen,
            visibleFrame: screen,
            hasNotch: false,
            name: "Keyboard switch fixture"
        )
    }

    private func trackWindows(
        source: WorkspaceDescriptor.ID, destination: WorkspaceDescriptor.ID, controller: WMController
    ) throws -> (target: TrackedWindow, alternate: TrackedWindow) {
        let sourceWindow = WindowToken(pid: 840_001, windowId: 840_101)
        let target = WindowToken(pid: 840_002, windowId: 840_102)
        let alternate = WindowToken(pid: 840_003, windowId: 840_103)
        let manager = controller.workspaceManager
        controller.niriLayoutHandler.enableNiriLayout()
        let engine = try XCTUnwrap(controller.niriEngine)
        for (token, workspaceId) in [(sourceWindow, source), (target, destination), (alternate, destination)] {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
            manager.setCachedConstraints(.unconstrained, for: token)
            _ = engine.addWindow(token: token, to: workspaceId, afterSelection: nil)
        }
        let targetNode = try XCTUnwrap(engine.findNode(for: target, in: destination)).id
        let alternateNode = try XCTUnwrap(engine.findNode(for: alternate, in: destination)).id
        XCTAssertTrue(manager.confirmManagedFocus(sourceWindow, in: source, activateWorkspaceOnMonitor: false))
        _ = manager.commitWorkspaceSelection(nodeId: alternateNode, focusedToken: nil, in: destination)
        _ = manager.rememberFocus(target, in: destination)
        return (.init(token: target, node: targetNode), .init(token: alternate, node: alternateNode))
    }

    private func commitKeyboardFlight(
        from source: WorkspaceDescriptor.ID, to destination: WorkspaceDescriptor.ID,
        on monitor: Monitor, controller: WMController
    ) -> WorkspaceSwipePresentation.Flight {
        let sourceWorkspace = WorkspaceSwipePresentation.Workspace(id: source, items: [])
        let destinationWorkspace = WorkspaceSwipePresentation.Workspace(id: destination, items: [])
        let flight = WorkspaceSwipePresentation.Flight(
            preparation: .init(
                monitor: monitor,
                frame: monitor.visibleFrame,
                source: sourceWorkspace,
                previous: nil,
                next: destinationWorkspace
            ),
            destination: destinationWorkspace, axis: .horizontal, cumulative: 1, isNext: true,
            timestamp: controller.animationClock.now(), recognitionMovement: nil
        )
        flight.isKeyboard = true
        let swipe = controller.layoutRefreshController.workspaceSwipe
        swipe.install(flight, after: nil, tracksGesture: false)
        swipe.commit(flight)
        return flight
    }
}
