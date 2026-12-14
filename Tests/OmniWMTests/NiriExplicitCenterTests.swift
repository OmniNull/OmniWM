// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import XCTest

@MainActor
final class NiriExplicitCenterTests: XCTestCase {
    func testExplicitCenterKeepsEitherColumnInTheMiddleOfAFittingGroup() throws {
        for active in [0, 1] {
            let fixture = try makeFittingGroup()
            defer { fixture.stop() }
            try select(active, in: fixture)
            let pixel = pixel(fixture)
            XCTAssertGreaterThan(
                abs(centeredOffset(of: active, in: fixture) - groupOffset(of: active, in: fixture)),
                pixel
            )

            try alignCenter(fixture)
            let plan = try fixture.reconcile()
            _ = try fixture.reconcile()

            XCTAssertEqual(fixture.state.viewOffset, centeredOffset(of: active, in: fixture), accuracy: pixel)
            let token = try XCTUnwrap(fixture.selectedToken)
            let frame = try XCTUnwrap(plan.diff.frameChanges.first { $0.token == token }?.frame)
            XCTAssertEqual(frame.midX, fixture.controller.niriWorkingFrame(for: fixture.monitor).midX, accuracy: pixel)
        }
    }

    func testChangingFocusGivesTheFittingGroupItsCenterBack() throws {
        let fixture = try makeFittingGroup()
        defer { fixture.stop() }
        try select(0, in: fixture)
        try alignCenter(fixture)
        _ = try fixture.reconcile()

        XCTAssertEqual(fixture.state.viewOffset, centeredOffset(of: 0, in: fixture), accuracy: pixel(fixture))
        try select(1, in: fixture)
        _ = try fixture.reconcile()

        XCTAssertEqual(fixture.state.viewOffset, groupOffset(of: 1, in: fixture), accuracy: pixel(fixture))
    }

    func testResizingTheColumnsGivesTheFittingGroupItsCenterBack() throws {
        let fixture = try makeFittingGroup()
        defer { fixture.stop() }
        try select(0, in: fixture)
        try alignCenter(fixture)
        _ = try fixture.reconcile()

        XCTAssertEqual(fixture.state.viewOffset, centeredOffset(of: 0, in: fixture), accuracy: pixel(fixture))
        resize(fixture, to: 1 / 4)
        _ = try fixture.reconcile()
        _ = try fixture.reconcile()

        XCTAssertTrue(fits(fixture))
        XCTAssertEqual(fixture.state.viewOffset, groupOffset(of: 0, in: fixture), accuracy: pixel(fixture))
    }

    func testScrollingGivesTheFittingGroupItsCenterBack() throws {
        let fixture = try makeFittingGroup()
        defer { fixture.stop() }
        try select(0, in: fixture)
        try alignCenter(fixture)
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.state.viewOffset, centeredOffset(of: 0, in: fixture), accuracy: pixel(fixture))

        let columns = fixture.engine.columns(in: fixture.workspace)
        let geometry = NiriViewportGeometry(
            gap: gap(fixture), viewportSpan: viewSpan(fixture), orientation: fixture.monitor.autoOrientation
        )
        let scrolled = Double(fixture.state.viewOffset + geometry.gap)
        fixture.manager.withNiriViewportState(for: fixture.workspace) { state in
            state.endGesture(
                currentOffset: scrolled, projectedOffset: scrolled, columns: columns, geometry: geometry,
                motion: .disabled, snapToColumn: false, alwaysCenterSingleColumn: true
            )
        }
        _ = try fixture.reconcile()

        XCTAssertEqual(fixture.state.viewOffset, groupOffset(of: 0, in: fixture), accuracy: pixel(fixture))
    }

    private func makeFittingGroup() throws -> NiriWorkspaceScrollFixture {
        let fixture = try NiriWorkspaceScrollFixture(center: .never, overscroll: false, windowCount: 2)
        fixture.controller.settings.niri.alwaysCenterSingleColumn = true
        fixture.controller.updateNiriConfig(alwaysCenterSingleColumn: true)
        resize(fixture, to: 1 / 3)
        _ = try fixture.reconcile()
        XCTAssertTrue(fits(fixture))
        return fixture
    }

    private func resize(_ fixture: NiriWorkspaceScrollFixture, to share: CGFloat) {
        for column in fixture.engine.columns(in: fixture.workspace) {
            column.width = .proportion(share)
            column.invalidateCachedPrimarySpan(orientation: fixture.monitor.autoOrientation)
        }
    }

    private func select(_ index: Int, in fixture: NiriWorkspaceScrollFixture) throws {
        let selected = try XCTUnwrap(fixture.engine.columns(in: fixture.workspace)[index].windowNodes.first)
        fixture.manager.withNiriViewportState(for: fixture.workspace) {
            $0.activeColumnIndex = index
            $0.selectedNodeId = selected.id
        }
        _ = fixture.manager.setManagedFocus(selected.token, in: fixture.workspace, onMonitor: fixture.monitor.id)
        _ = fixture.manager.commitWorkspaceSelection(
            nodeId: selected.id,
            focusedToken: selected.token,
            in: fixture.workspace
        )
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.selectedToken, selected.token)
    }

    private func alignCenter(_ fixture: NiriWorkspaceScrollFixture) throws {
        let request = try XCTUnwrap(IPCCommandRequest(commandWords: ["align-column", "center"]))
        let action = try XCTUnwrap(HotkeyCommand(direct: request.command))
        XCTAssertEqual(fixture.controller.commandHandler.performCommand(action, source: .ipc), .executed)
    }

    private func spans(_ fixture: NiriWorkspaceScrollFixture) -> [CGFloat] {
        let keyPath = fixture.monitor.autoOrientation.settledSpanKeyPath
        return fixture.engine.columns(in: fixture.workspace).map { $0[keyPath: keyPath] }
    }

    private func viewSpan(_ fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        fixture.controller.niriWorkingFrame(for: fixture.monitor).width
    }

    private func gap(_ fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        fixture.controller.innerGap(for: fixture.monitor)
    }

    private func stripSpan(_ fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        let sizes = spans(fixture)
        return sizes.reduce(0, +) + gap(fixture) * CGFloat(sizes.count - 1)
    }

    private func fits(_ fixture: NiriWorkspaceScrollFixture) -> Bool {
        stripSpan(fixture) + gap(fixture) * 2 <= viewSpan(fixture)
    }

    private func pixel(_ fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        1 / max(fixture.engine.displayScale(in: fixture.workspace), 1)
    }

    private func centeredOffset(of index: Int, in fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        -(viewSpan(fixture) - spans(fixture)[index]) / 2
    }

    private func groupOffset(of index: Int, in fixture: NiriWorkspaceScrollFixture) -> CGFloat {
        let position = spans(fixture)[..<index].reduce(0, +) + gap(fixture) * CGFloat(index)
        return -(position + (viewSpan(fixture) - stripSpan(fixture)) / 2)
    }
}
