// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class MonitorSetupModelTests: XCTestCase {
    private let displayUUIDA = "AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA"
    private let displayUUIDB = "BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB"

    func testSetupTurnsArrangingOnUnlessSomeoneFinishedItWithTheSwitchOff() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MonitorSetupModelTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(directory: directory, startWatching: false, deferSaves: false),
            runtimeState: RuntimeStateStore(directory: directory, deferSaves: false), autosaveEnabled: false
        )
        for (status, isOn, expected) in [
            (MonitorSetupStatus.notPresented, false, true), (.dismissed, false, true), (.completed, false, false),
            (.completed, true, true)
        ] {
            settings.monitorSetupStatus = status
            settings.monitors.arrangesAutomatically = isOn
            XCTAssertEqual(MonitorSetupDraft(monitors: [], settings: settings).arrangesAutomatically, expected)
        }
    }

    func testSetupNoticesAStaircaseBuiltByHand() {
        let beside = sideBySideMonitors()
        let corner = [beside[0], makeMonitor(
            displayId: 3, name: "Second", displayUUID: displayUUIDB,
            frame: beside[1].frame.offsetBy(dx: 0, dy: beside[0].frame.maxY - beside[1].frame.minY)
        )]

        XCTAssertFalse(MonitorSetupDraft.touchOnlyAtCorners(beside))
        XCTAssertTrue(MonitorSetupDraft.touchOnlyAtCorners(corner))
        XCTAssertFalse(MonitorSetupDraft.touchOnlyAtCorners([beside[0]]))
    }

    func testADraftIsMadeForExactlyItsDisplays() {
        let monitors = sideBySideMonitors()
        let draft = MonitorSetupDraft(monitors: monitors, workspaceConfigurations: [])
        let replacement = makeMonitor(
            displayId: 4, name: "Replacement", displayUUID: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC",
            frame: monitors[1].frame
        )
        let reusedRuntimeID = makeMonitor(
            displayId: monitors[1].displayId, name: monitors[1].name,
            displayUUID: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC", frame: monitors[1].frame
        )

        XCTAssertTrue(draft.isMade(for: monitors.reversed()))
        XCTAssertFalse(draft.isMade(for: [monitors[0], replacement]))
        XCTAssertFalse(draft.isMade(for: [monitors[0], reusedRuntimeID]))
    }

    func testWorkspaceReassignmentChangesDraftCoverageWithoutChangingConfigurationIdentity() {
        let monitors = sideBySideMonitors()
        let configurations = [
            WorkspaceConfiguration(name: "1", monitorAssignment: .main, layoutType: .niri),
            WorkspaceConfiguration(name: "2", monitorAssignment: .main, layoutType: .dwindle)
        ]
        var draft = MonitorSetupDraft(
            monitors: monitors,
            workspaceConfigurations: configurations
        )

        XCTAssertFalse(draft.hasWorkspaceCoverage(in: monitors))

        draft.setMonitorAssignment(.secondary, for: configurations[1].id)

        XCTAssertTrue(draft.hasWorkspaceCoverage(in: monitors))
        XCTAssertEqual(draft.workspaceConfigurations.map(\.id), configurations.map(\.id))
        XCTAssertEqual(draft.workspaceConfigurations.map(\.name), configurations.map(\.name))
        XCTAssertEqual(draft.workspaceConfigurations.map(\.layoutType), configurations.map(\.layoutType))
        XCTAssertEqual(configurations.map(\.monitorAssignment), [.main, .main])
    }

    func testAddingAndRemovingWorkspaceOnlyMutatesDraftCreatedRows() throws {
        let monitors = threeSideBySideMonitors()
        let configurations = [
            WorkspaceConfiguration(name: "1", monitorAssignment: .main),
            WorkspaceConfiguration(name: "3", monitorAssignment: .secondary)
        ]
        var draft = MonitorSetupDraft(
            monitors: monitors,
            workspaceConfigurations: configurations
        )
        XCTAssertFalse(draft.hasWorkspaceCoverage(in: monitors))
        XCTAssertEqual(draft.uncoveredMonitors(in: monitors).count, 1)
        let uncoveredMonitor = try XCTUnwrap(draft.uncoveredMonitors(in: monitors).first)
        XCTAssertEqual(
            Set(draft.uncoveredMonitors(in: monitors.reversed()).map(\.id)),
            [uncoveredMonitor.id]
        )

        draft.addWorkspace(for: uncoveredMonitor)

        XCTAssertEqual(draft.workspaceConfigurations.map(\.name), ["1", "2", "3"])
        let added = try XCTUnwrap(draft.workspaceConfigurations.first(where: { $0.name == "2" }))
        XCTAssertEqual(added.layoutType, .defaultLayout)
        XCTAssertEqual(
            added.monitorAssignment,
            .specificDisplay(OutputId(from: uncoveredMonitor))
        )
        XCTAssertTrue(draft.isDraftCreatedWorkspace(added.id))
        XCTAssertTrue(draft.hasWorkspaceCoverage(in: monitors))

        draft.removeDraftCreatedWorkspace(configurations[0].id)
        XCTAssertEqual(draft.workspaceConfigurations.count, 3)

        draft.removeDraftCreatedWorkspace(added.id)
        XCTAssertEqual(draft.workspaceConfigurations.map(\.name), ["1", "3"])
        XCTAssertFalse(draft.hasWorkspaceCoverage(in: monitors))
        XCTAssertFalse(draft.isDraftCreatedWorkspace(added.id))

        draft.removeDraftCreatedWorkspace(added.id)
        XCTAssertEqual(draft.workspaceConfigurations.map(\.name), ["1", "3"])
    }

    func testEmptyMonitorSetDoesNotHaveWorkspaceCoverage() {
        let draft = MonitorSetupDraft(
            monitors: [],
            workspaceConfigurations: [WorkspaceConfiguration(name: "1", monitorAssignment: .main)]
        )

        XCTAssertFalse(draft.hasWorkspaceCoverage(in: []))
        XCTAssertTrue(draft.uncoveredMonitors(in: []).isEmpty)
    }

    func testStaircaseFramesShrinkAndTouchAtEveryCorner() {
        let frames = MonitorSetupStaircaseGeometry.logicalFrames(displayCount: 6)

        XCTAssertEqual(frames.count, 6)
        for index in frames.indices.dropFirst() {
            XCTAssertLessThan(frames[index].width, frames[index - 1].width)
            XCTAssertLessThan(frames[index].height, frames[index - 1].height)
            XCTAssertEqual(frames[index].minX, frames[index - 1].maxX)
            XCTAssertEqual(frames[index].minY, frames[index - 1].maxY)
        }
    }

    func testStaircaseCanvasRectsFitTwoAndFourDisplays() {
        let canvas = CGSize(width: 420, height: 240)
        let padding: CGFloat = 12

        for count in [2, 4] {
            let rects = MonitorSetupStaircaseGeometry.canvasRects(
                displayCount: count,
                in: canvas,
                padding: padding
            )

            XCTAssertEqual(rects.count, count)
            XCTAssertGreaterThanOrEqual(rects.map(\.minX).min() ?? 0, padding)
            XCTAssertLessThanOrEqual(rects.map(\.maxX).max() ?? 0, canvas.width - padding)
            XCTAssertGreaterThanOrEqual(rects.map(\.minY).min() ?? 0, padding)
            XCTAssertLessThanOrEqual(rects.map(\.maxY).max() ?? 0, canvas.height - padding)
            XCTAssertGreaterThan(rects[0].width, rects[count - 1].width)
            XCTAssertGreaterThan(rects[0].minY, rects[count - 1].minY)
        }
    }

    func testTransitionUsesOneStableFitForBothArrangements() {
        let canvas = CGSize(width: 400, height: 240)
        let transition = MonitorSetupStaircaseGeometry.transition(
            displayCount: 4,
            in: canvas,
            padding: 10
        )

        XCTAssertEqual(transition.sideBySide.count, 4)
        XCTAssertEqual(transition.staircase.count, 4)
        for index in transition.sideBySide.indices {
            XCTAssertEqual(
                transition.sideBySide[index].size,
                transition.staircase[index].size
            )
            XCTAssertEqual(
                transition.sideBySide[index].minX,
                transition.staircase[index].minX
            )
        }
        let sideBySideBottom = transition.sideBySide[0].maxY
        for rect in transition.sideBySide {
            XCTAssertEqual(rect.maxY, sideBySideBottom, accuracy: .rounding(operations: 12, at: canvas.height))
        }
        XCTAssertTrue(
            zip(transition.staircase, transition.staircase.dropFirst()).allSatisfy {
                $0.minY > $1.minY
            }
        )
    }

    func testEmptyStaircaseGeometryIsEmpty() {
        XCTAssertTrue(MonitorSetupStaircaseGeometry.logicalFrames(displayCount: 0).isEmpty)
        let transition = MonitorSetupStaircaseGeometry.transition(
            displayCount: 0,
            in: CGSize(width: 300, height: 200),
            padding: 10
        )
        XCTAssertTrue(transition.sideBySide.isEmpty)
        XCTAssertTrue(transition.staircase.isEmpty)
    }

    private func sideBySideMonitors() -> [Monitor] {
        [
            makeMonitor(
                displayId: 2,
                name: "First",
                displayUUID: displayUUIDA,
                frame: CGRect(x: 0, y: 0, width: 1600, height: 900)
            ),
            makeMonitor(
                displayId: 3,
                name: "Second",
                displayUUID: displayUUIDB,
                frame: CGRect(x: 1600, y: 50, width: 1200, height: 800)
            )
        ]
    }

    private func threeSideBySideMonitors() -> [Monitor] {
        [
            makeMonitor(
                displayId: 2,
                name: "First",
                displayUUID: displayUUIDA,
                frame: CGRect(x: 0, y: 0, width: 1600, height: 900)
            ),
            makeMonitor(
                displayId: 3,
                name: "Second",
                displayUUID: displayUUIDB,
                frame: CGRect(x: 1600, y: 50, width: 1200, height: 800)
            ),
            makeMonitor(
                displayId: 4,
                name: "Third",
                displayUUID: "CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC",
                frame: CGRect(x: 2800, y: 100, width: 1000, height: 700)
            )
        ]
    }

    private func makeMonitor(
        displayId: CGDirectDisplayID,
        name: String,
        displayUUID: String,
        frame: CGRect
    ) -> Monitor {
        Monitor(
            id: .init(displayId: displayId),
            displayId: displayId,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            name: name,
            displayUUID: displayUUID
        )
    }
}
