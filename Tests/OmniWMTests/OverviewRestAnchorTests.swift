// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class OverviewRestAnchorTests: XCTestCase {
    private func rooms() -> OverviewMapFixture {
        var fixture = OverviewMapFixture()
        fixture.addNiri("Code", shares: [0.5, 0.5, 0.5], scrolledBy: 0.5)
        fixture.addDwindle("Design", tiles: [
            CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        ])
        fixture.addEmpty()
        return fixture
    }

    func testTheShownWorkspaceStartsFromItsRealWindowsAndTheOthersAroundIt() throws {
        var layout = rooms().layout()
        for section in layout.workspaceSections where !section.isEmpty {
            let anchor = try XCTUnwrap(OverviewRenderGeometry.restAnchor(for: section))
            layout.settleRestFrames(anchorWorkspaceId: section.workspaceId)

            XCTAssertEqual(layout.anchorWorkspaceId, section.workspaceId)
            for window in layout.allWindows {
                let isAnchored = window.workspaceId == section.workspaceId
                XCTAssertEqual(window.restFrame == nil, isAnchored)
                XCTAssertEqual(
                    window.interpolatedFrame(progress: 1).minX, window.overviewFrame.minX,
                    accuracy: .rounding(operations: 8, at: OverviewMapFixture.display.width)
                )
                XCTAssertEqual(
                    window.interpolatedFrame(progress: 0),
                    isAnchored
                        ? window.originalFrame
                        : OverviewRenderGeometry.restFrame(for: window.overviewFrame, anchor: anchor)
                )
            }
        }
    }

    func testMissingAndEmptyAnchorsUseTheRealFrames() throws {
        var layout = rooms().layout()
        layout.settleRestFrames(anchorWorkspaceId: layout.workspaceSections.first?.workspaceId)
        XCTAssertTrue(layout.allWindows.contains { $0.restFrame != nil })

        for anchorId in [nil, WorkspaceDescriptor.ID()] {
            layout.settleRestFrames(anchorWorkspaceId: anchorId)
            XCTAssertTrue(layout.allWindows.allSatisfy { $0.restFrame == nil })
            XCTAssertTrue(layout.allWindows.allSatisfy { $0.interpolatedFrame(progress: 0) == $0.originalFrame })
        }
        var empty = try XCTUnwrap(layout.workspaceSections.last)
        XCTAssertNotNil(OverviewRenderGeometry.restAnchor(for: empty))
        empty.visibleFrame = .zero
        XCTAssertNil(OverviewRenderGeometry.restAnchor(for: empty))
    }

    func testEveryDisplayKeepsItsSearchFieldBelowItsOwnNotch() throws {
        let directory = TestTemporaryDirectory.make(prefix: "OmniWMOverviewNotch")
        let controller = WMController(settings: SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        ))
        let monitors = [CGFloat(0), 32].enumerated().map { index, notchHeight in
            let displayId = CGDirectDisplayID(93_001 + index)
            let frame = CGRect(x: index * 1_512, y: 200, width: 1_512, height: 982)
            return Monitor(
                id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
                hasNotch: notchHeight > 0, notchHeight: notchHeight, name: "Notch \(index)"
            )
        }
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
        let projection = OverviewViewportProjection(wmController: controller, snapshot: OverviewSnapshot(
            wmController: controller,
            facts: OverviewWindowFacts(wmController: controller, environment: OverviewEnvironment())
        ))

        projection.rebuildProjectedLayouts()

        let fields = try monitors.map { try XCTUnwrap(projection.layoutsByMonitor[$0.id]).searchBarFrame }
        XCTAssertEqual(fields[1], fields[0].offsetBy(dx: 0, dy: -monitors[1].notchHeight))
    }
}
