// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class NiriInitialPlacementTests: XCTestCase {
    private typealias Fixture = NiriInitialPlacementFixture

    func testFirstPlansStackAtCapacityAndReuseCapacityAfterClosingAColumn() async throws {
        for orientation in Monitor.Orientation.allCases {
            let fixture = try Fixture(orientation: orientation)
            defer { fixture.stop() }
            let anchor = fixture.window()
            let neighbor = fixture.window()
            let initial = [anchor, neighbor]
            try await loadCap(initial.count, in: fixture, tabbed: true)

            for window in initial {
                await fixture.admit(window)
                _ = try fixture.plan()
                try fixture.assertOwnColumn(window, displayMode: .tabbed)
            }
            let initialColumns = fixture.engine.columns(in: fixture.source).map(\.id)
            try fixture.focus(anchor)
            let before = try fixture.plan()
            XCTAssertEqual(before.monitor.orientation, orientation)
            let previousAnchorFrame = try before.frame(for: anchor.token)
            let tabFrame = previousAnchorFrame.divided(
                atDistance: fixture.controller.tabRailStyle.reservedWidth,
                from: .minXEdge
            ).remainder
            let previousNeighborFrame = try before.frame(for: neighbor.token)

            let incoming = fixture.window()
            await fixture.admit(incoming, viaCGSEvent: true)
            let plan = try fixture.plan()

            XCTAssertEqual(fixture.engine.columns(in: fixture.source).map(\.id), initialColumns)
            try assertTab(incoming, after: anchor, in: fixture)
            XCTAssertEqual(try plan.frame(for: incoming.token), tabFrame)
            XCTAssertEqual(try plan.frame(for: neighbor.token), previousNeighborFrame)
            XCTAssertFalse(plan.startsNiriScroll)
            let selection = fixture.manager.niriViewportState(for: fixture.source).selectedNodeId
            XCTAssertEqual(selection, fixture.engine.findNode(for: incoming.token, in: fixture.source)?.id)

            _ = fixture.manager.removeWindow(pid: neighbor.token.pid, windowId: neighbor.token.windowId)
            _ = try fixture.plan()
            let next = fixture.window()
            await fixture.admit(next)
            let nextPlan = try fixture.plan()
            try fixture.assertOwnColumn(next, displayMode: .tabbed)
            XCTAssertEqual(fixture.engine.columns(in: fixture.source).count, initial.count)
            XCTAssertTrue(nextPlan.startsNiriScroll)
        }
    }

    func testCoalescedArrivalsUseTheCurrentStripCount() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let anchor = fixture.window()
        let belowCap = fixture.window()
        let atCap = fixture.window()
        let cap = [anchor, belowCap].count
        try await loadCap(cap, in: fixture)
        await fixture.admit(anchor)
        _ = try fixture.plan()
        try fixture.focus(anchor)

        fixture.beginCreate(belowCap)
        fixture.beginCreate(atCap)
        await fixture.finishCreates()
        _ = try fixture.plan()

        XCTAssertEqual(fixture.engine.columns(in: fixture.source).count, cap)
        try fixture.assertOwnColumn(belowCap, displayMode: .normal)
        try assertTab(atCap, after: anchor, in: fixture)
    }

    func testCreateTimeAnchorSurvivesLaterFocusAcrossAdmissionRoutes() async throws {
        for route in Fixture.AdmissionRoute.allCases {
            let fixture = try Fixture()
            defer { fixture.stop() }
            let anchor = fixture.window()
            let nextFocus = fixture.window()
            let existing = [anchor, nextFocus]
            for window in existing { await fixture.admit(window) }
            _ = try fixture.plan()
            try fixture.focus(anchor)
            try await loadCap(existing.count, in: fixture)
            let incoming = fixture.window()
            switch route {
            case .create: fixture.beginCreate(incoming)
            case .focused,
                 .rescan: fixture.captureCreate(incoming)
            }
            try fixture.focus(nextFocus)
            switch route {
            case .create: await fixture.finishCreates()
            case .focused: fixture.finishViaFocus(incoming)
            case .rescan: fixture.finishViaRescan(incoming)
            }

            _ = try fixture.plan()
            try assertTab(incoming, after: anchor, in: fixture)
            try fixture.assertOwnColumn(nextFocus, displayMode: .normal)
        }
    }

    func testActivationBeforeCreationKeepsTheTabAnchorOnlyForTheOpeningApp() async throws {
        enum Activation: CaseIterable {
            case openingApp, duplicate, superseded, otherApp, invalidated, knownWindow, emptyReply
        }
        for activation in Activation.allCases {
            let fixture = try Fixture()
            defer { fixture.stop() }
            try await loadCap(2, in: fixture, tabbed: true)
            let neighbor = fixture.window()
            let anchor = fixture.window()
            for window in [neighbor, anchor] { await fixture.admit(window) }
            _ = try fixture.plan()
            try fixture.focus(anchor)

            let incoming = fixture.window()
            let activatingPID = activation == .otherApp ? fixture.window().token.pid : incoming.token.pid
            let controller = fixture.controller
            controller.hasStartedServices = true
            controller.eventIntake.open(sink: controller.eventInterpreter)
            defer { controller.eventIntake.close() }
            controller.factResolver.factProvider = { _ in nil }
            if activation == .duplicate || activation == .superseded {
                XCTAssertTrue(fixture.handler.handleAppActivation(
                    pid: activatingPID,
                    source: .workspaceDidActivateApplication
                ))
                if activation == .superseded {
                    XCTAssertTrue(fixture.handler.handleAppActivation(pid: fixture.window().token.pid))
                }
            }
            XCTAssertTrue(fixture.handler.handleAppActivation(pid: activatingPID))
            XCTAssertEqual(fixture.manager.nativeFocusOwner, .external(pid: activatingPID, windowId: nil))
            if activation == .invalidated {
                fixture.handler.invalidateActivationObservations()
            } else if activation == .knownWindow {
                _ = fixture.manager.recordExternalFocus(pid: activatingPID, windowId: incoming.token.windowId + 1)
            } else if activation == .emptyReply {
                controller.eventIntake.drainNow()
                XCTAssertEqual(fixture.manager.nativeFocusOwner, .external(pid: activatingPID, windowId: nil))
            }
            fixture.beginCreate(incoming, viaCGSEvent: true)
            let captured = try XCTUnwrap(fixture.handler.pendingCreatePlacementContext(for: incoming.token.windowId))
            XCTAssertNil(captured.focusedWorkspaceId)
            try fixture.focus(neighbor)
            await fixture.finishCreates()

            _ = try fixture.plan()
            if activation == .openingApp || activation == .duplicate || activation == .emptyReply {
                try assertTab(incoming, after: anchor, in: fixture)
            } else {
                try fixture.assertOwnColumn(incoming, displayMode: .normal)
            }
            try fixture.assertOwnColumn(neighbor, displayMode: .tabbed)
        }
    }

    func testEmptyActivationReplyKeepsTheTargetForOnlyTheFirstEligibleWindow() async throws {
        enum Arrival: CaseIterable {
            case direct, rescan, afterFloatingWindow, afterFocusChange
        }
        for arrival in Arrival.allCases {
            let fixture = try Fixture()
            defer { fixture.stop() }
            let neighbor = fixture.window()
            let anchor = fixture.window(pid: neighbor.token.pid)
            let existing = [neighbor, anchor]
            try await loadCap(existing.count, in: fixture, tabbed: true)
            for window in existing { await fixture.admit(window) }
            _ = try fixture.plan()
            try fixture.focus(anchor)

            let incoming = fixture.window()
            let pid = incoming.token.pid
            let controller = fixture.controller
            controller.hasStartedServices = true
            controller.eventIntake.open(sink: controller.eventInterpreter)
            defer { controller.eventIntake.close() }
            controller.factResolver.factProvider = { _ in nil }
            XCTAssertTrue(fixture.handler.handleAppActivation(pid: pid))
            controller.eventIntake.drainNow()
            XCTAssertEqual(fixture.manager.nativeFocusOwner, .external(pid: pid, windowId: nil))

            if arrival == .afterFloatingWindow {
                let dialog = fixture.window(pid: pid, subrole: kAXDialogSubrole as String)
                await fixture.admit(dialog)
                XCTAssertEqual(fixture.manager.entry(for: dialog.token)?.mode, .floating)
            } else if arrival == .afterFocusChange {
                try fixture.focus(neighbor)
            }
            if arrival == .rescan {
                fixture.captureCreate(incoming)
                fixture.finishViaRescan(incoming)
            } else {
                await fixture.admit(incoming, viaCGSEvent: true)
            }
            _ = try fixture.plan()
            try assertTab(incoming, after: arrival == .afterFocusChange ? neighbor : anchor, in: fixture)
            XCTAssertEqual(fixture.engine.columns(in: fixture.source).count, existing.count)

            if arrival == .afterFocusChange { continue }
            XCTAssertEqual(fixture.manager.nativeFocusOwner, .external(pid: pid, windowId: nil))
            let later = fixture.window(pid: pid)
            await fixture.admit(later)
            _ = try fixture.plan()
            try fixture.assertOwnColumn(later, displayMode: .normal)
        }
    }

    func testMissingClosedMovedOrRekeyedAnchorFallsBackAtInsertion() async throws {
        for invalidation in AnchorInvalidation.allCases {
            let fixture = try Fixture()
            defer { fixture.stop() }
            let anchor = fixture.window()
            let survivor = fixture.window()
            for window in [anchor, survivor] { await fixture.admit(window) }
            _ = try fixture.plan()
            try fixture.focus(anchor)
            try await fixture.script.load(#"""
            omniwm.placement({niri = {otherwise = {kind = "focused-tab"}}})
            """#)
            if invalidation == .noFocus {
                XCTAssertTrue(fixture.manager.clearNativeFocusOwner())
            }
            let incoming = fixture.window()
            await fixture.admit(incoming)
            switch invalidation {
            case .noFocus: break
            case .closed:
                _ = fixture.manager.removeWindow(pid: anchor.token.pid, windowId: anchor.token.windowId)
            case .moved:
                fixture.manager.setWorkspace(for: anchor.token, to: fixture.destination)
            case .rekeyed:
                let replacement = fixture.window()
                XCTAssertNotNil(fixture.manager.rekeyWindow(
                    from: anchor.token, to: replacement.token, newAXRef: replacement.axRef
                ))
            }
            _ = try fixture.plan()

            try fixture.assertOwnColumn(incoming, displayMode: .normal)
            try fixture.assertOwnColumn(survivor, displayMode: .normal)
        }
    }

    func testRailAndMinimumUseTheExistingFocusedColumnSizing() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let anchor = fixture.window()
        await fixture.admit(anchor)
        let before = try fixture.plan()
        try fixture.focus(anchor)
        let original = try before.frame(for: anchor.token)
        let minimumWidth = original.width + fixture.controller.tabRailStyle.reservedWidth
        let bundleId = "org.omniwm.fixture.minimum-width"
        let incoming = fixture.window(bundleId: bundleId)
        try await fixture.script.load("""
        omniwm.rule({bundleId = "\(bundleId)", minWidth = \(minimumWidth)})
        omniwm.placement({niri = {otherwise = {kind = "focused-tab"}}})
        """)
        await fixture.admit(incoming)
        let after = try fixture.plan()

        try assertTab(incoming, after: anchor, in: fixture)
        let actual = try after.frame(for: incoming.token)
        XCTAssertGreaterThan(actual.width, original.width)
        XCTAssertGreaterThanOrEqual(actual.width, minimumWidth)
        XCTAssertFalse(after.startsNiriScroll)
    }

    func testDisplayMatchAndCapacityApplySeparatelyToEachStrip() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        let firstDisplay = [fixture.window(), fixture.window()]
        let secondDisplay = fixture.window(on: fixture.secondary)
        for window in firstDisplay { await fixture.admit(window) }
        _ = try fixture.plan()
        _ = fixture.manager.focusWorkspace(id: fixture.destination)
        await fixture.admit(secondDisplay)
        _ = try fixture.plan(fixture.destination)
        try fixture.focus(secondDisplay, in: fixture.destination)
        try await loadCap(firstDisplay.count, in: fixture, tabbed: true, display: fixture.secondary)
        let belowCap = fixture.window(on: fixture.secondary)
        await fixture.admit(belowCap)
        _ = try fixture.plan(fixture.destination)
        try fixture.assertOwnColumn(belowCap, displayMode: .tabbed, workspace: fixture.destination)

        let secondTab = fixture.window(on: fixture.secondary)
        await fixture.admit(secondTab)
        _ = try fixture.plan(fixture.destination)
        try assertTab(secondTab, after: secondDisplay, in: fixture, workspace: fixture.destination)

        try fixture.focus(try XCTUnwrap(firstDisplay.first))
        let unmatched = fixture.window()
        await fixture.admit(unmatched)
        _ = try fixture.plan()
        try fixture.assertOwnColumn(unmatched, displayMode: .normal)
        for window in firstDisplay { try fixture.assertOwnColumn(window, displayMode: .normal) }
    }

    func testOffscreenColumnsCountTowardCapacity() async throws {
        let fixture = try Fixture()
        defer { fixture.stop() }
        fixture.controller.settings.niri.defaultContainerPrimarySpan = 1.0 / 2
        fixture.controller.niriLayoutHandler.refreshResolvedMonitorSettings()

        let existing = [fixture.window(), fixture.window(), fixture.window(), fixture.window()]
        for window in existing { await fixture.admit(window) }
        _ = try fixture.plan()
        let anchor = try XCTUnwrap(existing.last)
        try fixture.focus(anchor)
        let settled = try fixture.plan()
        XCTAssertTrue(settled.diff.visibilityChanges.contains {
            if case let .hide(token, _) = $0 { return existing.dropLast().contains { $0.token == token } }
            return false
        })

        try await loadCap(existing.count, in: fixture)
        let incoming = fixture.window()
        await fixture.admit(incoming)
        _ = try fixture.plan()

        XCTAssertEqual(fixture.engine.columns(in: fixture.source).count, existing.count)
        try assertTab(incoming, after: anchor, in: fixture)
    }

    private enum AnchorInvalidation: CaseIterable {
        case noFocus
        case closed
        case moved
        case rekeyed
    }

    private func loadCap(
        _ cap: Int, in fixture: Fixture, tabbed: Bool = false, display: Monitor? = nil
    ) async throws {
        let match = display.map { "match = {display = '\($0.name)'}, " } ?? ""
        try await fixture.script.load("""
        omniwm.placement({
            \(match)niri = {
                otherwise = {kind = "own-column", tabbed = \(tabbed)},
                atColumnCount = {count = \(cap), action = {kind = "focused-tab"}}
            }
        })
        """)
    }

    private func assertTab(
        _ window: Fixture.Window, after anchor: Fixture.Window, in fixture: Fixture,
        workspace: WorkspaceDescriptor.ID? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let column = try fixture.column(window, in: workspace)
        XCTAssertTrue(column === (try fixture.column(anchor, in: workspace)), file: file, line: line)
        XCTAssertEqual(column.displayMode, .tabbed, file: file, line: line)
        XCTAssertEqual(column.windowNodes.map(\.token), [anchor.token, window.token], file: file, line: line)
        XCTAssertEqual(column.activeWindow?.token, window.token, file: file, line: line)
    }
}
