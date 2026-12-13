// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

@MainActor
final class NiriFullscreenViewportTests: XCTestCase {
    func testExitingFullscreenRestoresThePreviousViewportWithoutAnimations() throws {
        let fixture = try NiriWorkspaceScrollFixture(windowCount: 3)
        defer { fixture.stop() }
        try assertRestoresViewport(in: fixture, animationsEnabled: false)
    }

    func testExitingFullscreenRestoresThePreviousViewportWithASpring() throws {
        let fixture = try NiriWorkspaceScrollFixture(windowCount: 3)
        defer { fixture.stop() }
        try assertRestoresViewport(in: fixture, animationsEnabled: true)
    }

    func testExitingFullscreenRestoresThePreviousViewportInAPackedColumn() throws {
        let fixture = try NiriWorkspaceScrollFixture()
        defer { fixture.stop() }
        let columns = fixture.engine.columns(in: fixture.workspace)
        let activeIndex = columns.index(after: columns.startIndex)
        let selected = try XCTUnwrap(columns[activeIndex].windowNodes.first)
        fixture.manager.withNiriViewportState(for: fixture.workspace) {
            $0.activeColumnIndex = activeIndex
            $0.selectedNodeId = selected.id
        }
        try activate(selected, in: fixture)
        _ = try stackNextWindow(in: fixture)
        try assertRestoresViewport(in: fixture, animationsEnabled: false)
    }

    func testFocusingAnotherWindowInTheSameColumnRetiresTheRestore() throws {
        let fixture = try NiriWorkspaceScrollFixture()
        defer { fixture.stop() }
        let window = try alignRight(in: fixture)
        let neighbor = try stackNextWindow(in: fixture)
        toggleFullscreen(in: fixture)
        _ = try fixture.reconcile()
        let activeIndex = fixture.state.activeColumnIndex
        XCTAssertNotNil(fixture.state.fullscreenViewportRestore)

        try activate(neighbor, in: fixture)
        XCTAssertEqual(fixture.selectedToken, neighbor.token)
        XCTAssertEqual(fixture.state.activeColumnIndex, activeIndex)
        XCTAssertNil(fixture.state.fullscreenViewportRestore)

        try activate(window, in: fixture)
        XCTAssertEqual(fixture.selectedToken, window.token)
        XCTAssertNil(fixture.state.fullscreenViewportRestore)
        toggleFullscreen(in: fixture)
        XCTAssertFalse(window.isFullscreen)
    }

    func testMovingTheWindowIntoANewColumnAtTheSameIndexRetiresTheRestore() throws {
        let fixture = try NiriWorkspaceScrollFixture()
        defer { fixture.stop() }
        let window = try alignRight(in: fixture)
        _ = try stackNextWindow(in: fixture)
        toggleFullscreen(in: fixture)
        _ = try fixture.reconcile()
        let activeIndex = fixture.state.activeColumnIndex
        let column = try XCTUnwrap(fixture.engine.column(of: window))
        XCTAssertNotNil(fixture.state.fullscreenViewportRestore)

        XCTAssertEqual(fixture.controller.niriLayoutHandler.moveWindow(direction: .left), .movedWithinWorkspace)
        XCTAssertEqual(fixture.state.activeColumnIndex, activeIndex)
        XCTAssertEqual(fixture.selectedToken, window.token)
        XCTAssertFalse(fixture.engine.column(of: window) === column)
        XCTAssertNil(fixture.state.fullscreenViewportRestore)
    }

    func testFocusingAFloatingWindowRetiresTheRememberedTiledRestore() throws {
        let fixture = try NiriWorkspaceScrollFixture()
        defer { fixture.stop() }
        let window = try alignRight(in: fixture)
        let neighbor = try XCTUnwrap(fixture.engine.columns(in: fixture.workspace).last?.windowNodes.first)
        XCTAssertTrue(fixture.manager.setWindowMode(.floating, for: neighbor.token))
        _ = try fixture.reconcile()
        toggleFullscreen(in: fixture)
        _ = try fixture.reconcile()
        XCTAssertNotNil(fixture.state.fullscreenViewportRestore)

        XCTAssertTrue(fixture.manager.setManagedFocus(neighbor.token, in: fixture.workspace))
        XCTAssertEqual(fixture.manager.nativeManagedFocusToken, neighbor.token)
        XCTAssertEqual(fixture.selectedToken, window.token)
        XCTAssertNil(fixture.state.fullscreenViewportRestore)
    }

    func testChangingTheWorkingFrameRetiresTheRestore() throws {
        let fixture = try NiriWorkspaceScrollFixture(windowCount: 3)
        defer { fixture.stop() }
        let window = try alignRight(in: fixture)
        let original = fixture.state
        toggleFullscreen(in: fixture)
        _ = try fixture.reconcile()
        XCTAssertNotNil(fixture.state.fullscreenViewportRestore)

        let controller = fixture.controller
        let workingFrame = controller.niriWorkingFrame(for: fixture.monitor)
        controller.settings.gaps.outerGapRight += Double(controller.innerGap(for: fixture.monitor))
        controller.updateMonitorGapSettings()
        XCTAssertNotEqual(controller.niriWorkingFrame(for: fixture.monitor), workingFrame)
        _ = try fixture.reconcile()
        XCTAssertNil(fixture.state.fullscreenViewportRestore)

        toggleFullscreen(in: fixture)
        _ = try fixture.reconcile()
        XCTAssertFalse(window.isFullscreen)
        XCTAssertGreaterThan(abs(fixture.state.viewOffset - original.viewOffset), FrameTolerance.frameWrite)
    }

    private func assertRestoresViewport(
        in fixture: NiriWorkspaceScrollFixture, animationsEnabled: Bool
    ) throws {
        let window = try alignRight(in: fixture)
        let before = fixture.state
        fixture.controller.motionPolicy.animationsEnabled = animationsEnabled

        toggleFullscreen(in: fixture)
        XCTAssertTrue(window.isFullscreen)
        XCTAssertEqual(fixture.state.fullscreenViewportRestore?.offset, before.viewOffset)
        _ = try fixture.reconcile()
        XCTAssertGreaterThan(abs(fixture.state.viewOffset - before.viewOffset), FrameTolerance.frameWrite)
        XCTAssertEqual(fixture.state.fullscreenViewportRestore?.offset, before.viewOffset)
        try activate(window, in: fixture)
        _ = try fixture.reconcile()
        XCTAssertEqual(fixture.state.fullscreenViewportRestore?.offset, before.viewOffset)

        toggleFullscreen(in: fixture)
        XCTAssertEqual(fixture.manager.animationDriver.hasMotion(in: fixture.workspace), animationsEnabled)
        _ = try fixture.reconcile()
        XCTAssertFalse(window.isFullscreen)
        XCTAssertEqual(fixture.selectedToken, window.token)
        XCTAssertEqual(fixture.state.activeColumnIndex, before.activeColumnIndex)
        XCTAssertEqual(fixture.state.viewOffset, before.viewOffset, accuracy: FrameTolerance.frameWrite)
        XCTAssertNil(fixture.state.fullscreenViewportRestore)
    }

    private func alignRight(in fixture: NiriWorkspaceScrollFixture) throws -> NiriWindow {
        XCTAssertEqual(
            fixture.controller.commandHandler.performCommand(.focusNavigation(.alignColumn(.right))),
            .executed
        )
        _ = try fixture.reconcile()
        let token = try XCTUnwrap(fixture.selectedToken)
        return try XCTUnwrap(fixture.engine.findNode(for: token, in: fixture.workspace))
    }

    private func stackNextWindow(in fixture: NiriWorkspaceScrollFixture) throws -> NiriWindow {
        let columns = fixture.engine.columns(in: fixture.workspace)
        let anchor = columns[fixture.state.activeColumnIndex]
        let next = columns[columns.index(after: fixture.state.activeColumnIndex)]
        let neighbor = try XCTUnwrap(next.windowNodes.first)
        fixture.manager.withEngineMutationScope(in: fixture.workspace) {
            fixture.engine.moveWindowToColumn(neighbor, from: next, to: anchor, in: fixture.workspace)
            next.remove()
        }
        _ = try fixture.reconcile()
        return neighbor
    }

    private func activate(_ window: NiriWindow, in fixture: NiriWorkspaceScrollFixture) throws {
        let entry = try XCTUnwrap(fixture.manager.entry(for: window.token))
        fixture.controller.axEventHandler.handleManagedAppActivation(
            entry: entry, isWorkspaceActive: true, appFullscreen: false
        )
        XCTAssertEqual(fixture.manager.nativeManagedFocusToken, window.token)
    }

    private func toggleFullscreen(in fixture: NiriWorkspaceScrollFixture) {
        XCTAssertEqual(fixture.controller.commandHandler.performCommand(.fullscreen(.managed)), .executed)
    }
}
