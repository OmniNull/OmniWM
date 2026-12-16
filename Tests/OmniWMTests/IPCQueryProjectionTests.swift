// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMIPC
import XCTest

@MainActor
final class IPCQueryProjectionTests: XCTestCase {
    private let session = "projection-tests"

    private func fixture() throws -> NiriGatherFixture {
        let monitor = NiriGatherFixture.monitor(displayId: 42)
        let fixture = try NiriGatherFixture(prefix: "ipc-projection", monitors: [monitor], workspaces: [
            .init(name: "1", monitor: monitor), .init(name: "2", monitor: monitor)
        ])
        let first = fixture.workspace("1")
        XCTAssertTrue(fixture.manager.setActiveWorkspace(first, on: monitor.id))
        fixture.add([1, 2, 3], to: first)
        fixture.add([4], to: fixture.workspace("2"))
        _ = fixture.manager.setManagedFocus(fixture.token(2), in: first)
        return fixture
    }

    func testSingleWindowSelectorsStillIntersectWorkspaceDisplayAndFocus() throws {
        let base = try fixture()
        let router = IPCQueryRouter(controller: base.controller, sessionToken: session)
        let target = base.token(2)
        let opaque = IPCWindowOpaqueID.encode(token: target, sessionToken: session)
        let workspace = base.workspace("1")
        base.manager.withEngineMutationScope(in: workspace) {
            base.engine.setProjectionExclusions([base.token(1)], in: workspace)
        }
        var visibilityReads: [UInt32] = []
        router.windowOrderedInProvider = { id in
            visibilityReads.append(id)
            return true
        }
        func query(_ selectors: IPCQuerySelectors) -> [IPCWindowQuerySnapshot] {
            router.windowsResult(IPCQueryRequest(
                name: .windows, selectors: selectors, fields: ["window-id", "column-index", "focus-rank"]
            )).windows
        }
        let focused = query(IPCQuerySelectors(focused: true))
        XCTAssertEqual(focused.compactMap(\.windowId), [target.windowId])
        XCTAssertEqual(focused.first?.columnIndex, 1)
        XCTAssertEqual(focused.first?.focusRank, 0)
        XCTAssertEqual(query(IPCQuerySelectors(
            window: opaque, workspace: workspace.uuidString, display: "42", focused: true, visible: true
        )), focused)
        let other = IPCWindowOpaqueID.encode(token: base.token(1), sessionToken: session)
        let stale = IPCWindowOpaqueID.encode(token: target, sessionToken: "previous")
        for selectors in [
            IPCQuerySelectors(window: other, focused: true, visible: true),
            IPCQuerySelectors(window: opaque, workspace: "2", visible: true),
            IPCQuerySelectors(window: opaque, display: "Unknown", visible: true),
            IPCQuerySelectors(window: opaque, visible: true, floating: true),
            IPCQuerySelectors(window: stale, visible: true),
            IPCQuerySelectors(window: "invalid", visible: true)
        ] {
            XCTAssertTrue(query(selectors).isEmpty)
        }
        base.manager.removeWindow(pid: target.pid, windowId: target.windowId)
        XCTAssertTrue(query(IPCQuerySelectors(window: opaque, visible: true)).isEmpty)
        XCTAssertEqual(visibilityReads, [UInt32(target.windowId)])
    }

    func testWorkspaceSelectorsWorkWithoutTheirFieldsAndCountsFollowMoves() throws {
        let base = try fixture()
        let router = IPCQueryRouter(controller: base.controller, sessionToken: session)
        let manager = base.manager
        let slot = try XCTUnwrap(ScratchpadIndex(ScratchpadIndex.range.lowerBound))
        XCTAssertTrue(manager.setWindowMode(.floating, for: base.token(1)))
        XCTAssertTrue(manager.setScratchpadMembership(base.token(1), to: slot))
        XCTAssertTrue(manager.setScratchpadMembership(base.token(4), to: slot))
        let selected = router.workspacesResult(IPCQueryRequest(
            name: .workspaces, selectors: IPCQuerySelectors(focused: true, visible: true, current: true),
            fields: ["raw-name"]
        )).workspaces
        XCTAssertEqual(selected.compactMap(\.rawName), ["1"])
        XCTAssertNil(selected.first?.counts)
        XCTAssertNil(selected.first?.isFocused)
        XCTAssertNil(selected.first?.isCurrent)
        XCTAssertNil(selected.first?.isVisible)
        XCTAssertNil(selected.first?.focusedWindowId)

        func workspace(_ name: String) throws -> IPCWorkspaceQuerySnapshot {
            try XCTUnwrap(router.workspacesResult(IPCQueryRequest(
                name: .workspaces, selectors: IPCQuerySelectors(workspace: name),
                fields: ["window-counts", "focused-window-id"]
            )).workspaces.first)
        }
        let first = try workspace("1")
        XCTAssertEqual(first.counts, IPCWorkspaceWindowCounts(total: 3, tiled: 2, floating: 1, scratchpad: 1))
        XCTAssertEqual(first.focusedWindowId, IPCWindowOpaqueID.encode(token: base.token(2), sessionToken: session))
        XCTAssertNil(try workspace("2").focusedWindowId)
        manager.setWorkspace(for: base.token(1), to: base.workspace("2"))
        XCTAssertEqual(
            try workspace("1").counts,
            IPCWorkspaceWindowCounts(total: 2, tiled: 2, floating: 0, scratchpad: 0)
        )
        XCTAssertEqual(
            try workspace("2").counts,
            IPCWorkspaceWindowCounts(total: 2, tiled: 1, floating: 1, scratchpad: 2)
        )
    }
}
