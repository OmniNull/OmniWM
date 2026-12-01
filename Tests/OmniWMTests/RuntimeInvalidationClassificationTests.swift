// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class RuntimeInvalidationClassificationTests: XCTestCase {
    func testLifecycleAndEnvironmentEventsKeepTheirUnconditionalInvalidation() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "RuntimeInvalidationClassification")
        defer { controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let token = WindowToken(pid: getpid(), windowId: window.windowNumber)
        let workspace = WorkspaceDescriptor.ID()
        let events: [WMEvent] = [
            .activeSpaceChanged(source: .service),
            .appVisibilityInvalidated(pid: token.pid, affectedWorkspaceIds: [workspace], source: .service),
            .floatingStateChanged(token: token, workspaceId: workspace, state: nil, source: .service),
            .hiddenApplicationsChanged(pids: [token.pid], affectedWorkspaceIds: [workspace], source: .service),
            .windowMinimizedChanged(token: token, workspaceId: workspace, minimized: true, source: .service),
            .windowNativeWithdrawalChanged(token: token, workspaceId: workspace, withdrawn: true, source: .service),
            .manualLayoutOverrideChanged(token: token, workspaceId: workspace, layoutOverride: nil, source: .service),
            .systemSleep(source: .service),
            .systemWake(source: .service),
            .topologyChanged(displays: [], source: .service)
        ]

        for event in events {
            XCTAssertTrue(event.requiresRuntimeInvalidation, event.summary)
            XCTAssertTrue(controller.workspaceManager.eventRequiresRuntimeInvalidation(event), event.summary)
        }
    }

    func testGeometryAndPlanDrivenEventsDoNotForceAnAdditionalInvalidation() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "RuntimeInvalidationGeometryClassification")
        defer { controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let token = WindowToken(pid: getpid(), windowId: window.windowNumber)
        let workspace = WorkspaceDescriptor.ID()
        let events: [WMEvent] = [
            .hostedWindowGeometryObserved(
                token: token, workspaceId: workspace, monitorId: nil, frame: window.frame, source: .service
            ),
            .floatingGeometryUpdated(
                token: token, workspaceId: workspace, referenceMonitorId: nil, frame: window.frame,
                normalizedOrigin: nil, restoreToFloating: false, source: .service
            ),
            .topLevelInventoryObserved(tokens: [token], source: .service),
            .windowRemoved(token: token, workspaceId: workspace, source: .service),
            .viewportForgotten(workspaceIds: [workspace], source: .service),
            .spaceTopologyChanged(
                topology: SpaceTopology(displays: [], activeSpaceId: 0, fullscreenSpaceIds: [], windowSpace: [:]),
                source: .service
            )
        ]

        for event in events {
            XCTAssertFalse(event.requiresRuntimeInvalidation, event.summary)
            XCTAssertFalse(controller.workspaceManager.eventRequiresRuntimeInvalidation(event), event.summary)
        }
    }

    func testTopologyCommitsInvalidateTheFullSceneOnlyWhenADisplayEntersOrLeavesFullscreen() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "RuntimeInvalidationTopologyCommit")
        defer {
            controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let manager = controller.workspaceManager
        let desktop: UInt64 = 1
        let fullscreen: UInt64 = 2
        let movedWindowId = 3
        func topology(showing current: UInt64, windowSpace: [Int: UInt64] = [:]) -> SpaceTopology {
            let fullscreenSpaceIds: Set<UInt64> = current == fullscreen ? [fullscreen] : []
            return SpaceTopology(
                displays: [.init(
                    displayIdentifier: "display",
                    spaceIds: [desktop] + fullscreenSpaceIds.sorted(),
                    currentSpaceId: current
                )],
                activeSpaceId: current,
                fullscreenSpaceIds: fullscreenSpaceIds,
                windowSpace: windowSpace
            )
        }

        manager.commitSpaceTopology(topology(showing: desktop))
        var invalidated: [SessionSurfaceInvalidationScope] = []
        manager.onRuntimeInvalidation = { _, _, scope in invalidated.append(scope) }
        defer { manager.onRuntimeInvalidation = nil }

        manager.commitSpaceTopology(topology(showing: fullscreen))
        XCTAssertEqual(invalidated, [.full])

        invalidated = []
        manager.commitSpaceTopology(topology(showing: fullscreen, windowSpace: [movedWindowId: desktop]))
        XCTAssertFalse(invalidated.contains(.full))

        invalidated = []
        manager.commitSpaceTopology(topology(showing: desktop))
        XCTAssertEqual(invalidated, [.full])
    }

    func testReorderedDisplaysWithTheSameFullscreenStateInvalidateNothing() {
        let controller = WindowAdmissionTestSupport.controller(prefix: "RuntimeInvalidationDisplayOrder")
        defer {
            controller.layoutRefreshController.resetState()
            controller.axManager.cleanup()
        }
        let manager = controller.workspaceManager
        let desktop: UInt64 = 1
        let fullscreen: UInt64 = 2
        let displays: [SpaceTopology.DisplaySpaces] = [
            .init(displayIdentifier: "fullscreen display", spaceIds: [fullscreen], currentSpaceId: fullscreen),
            .init(displayIdentifier: "desktop display", spaceIds: [desktop], currentSpaceId: desktop)
        ]
        manager.commitSpaceTopology(SpaceTopology(
            displays: displays, activeSpaceId: fullscreen, fullscreenSpaceIds: [fullscreen]
        ))
        var invalidated: [SessionSurfaceInvalidationScope] = []
        manager.onRuntimeInvalidation = { _, _, scope in invalidated.append(scope) }
        defer { manager.onRuntimeInvalidation = nil }

        manager.commitSpaceTopology(SpaceTopology(
            displays: displays.reversed(), activeSpaceId: fullscreen, fullscreenSpaceIds: [fullscreen]
        ))

        XCTAssertEqual(manager.spaceTopology.displays, displays.reversed())
        XCTAssertEqual(invalidated, [])
    }
}
