// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

final class SavedDwindlePathTests: XCTestCase {
    func testWindowStillOnItsSavedPathIsOnItAtAnyDepth() {
        for depth in [0, 1, 64, 65, 200] {
            let placement = Self.placement(depth: depth, lastTurn: 1)
            var intent = Self.intent(placement)
            intent.savedDwindlePath = SavedDwindlePath(placement.steps)

            XCTAssertFalse(intent.isOffSavedDwindlePath, "\(depth) steps")
        }
    }

    func testWindowThatTurnedAwayFromItsSavedPathIsOffItAtAnyDepth() {
        for depth in [1, 64, 65, 200] {
            var intent = Self.intent(Self.placement(depth: depth, lastTurn: 0))
            intent.savedDwindlePath = SavedDwindlePath(Self.placement(depth: depth, lastTurn: 1).steps)
            XCTAssertTrue(intent.isOffSavedDwindlePath, "\(depth) steps, last turn")

            intent.savedDwindlePath = SavedDwindlePath(Self.placement(depth: depth - 1, lastTurn: 0).steps)
            XCTAssertTrue(intent.isOffSavedDwindlePath, "\(depth) steps against \(depth - 1)")
        }
    }

    func testWindowWithoutASavedPathIsOffAnyPlacementAndOnNone() {
        var intent = Self.intent(Self.placement(depth: 2, lastTurn: 1))
        XCTAssertTrue(intent.isOffSavedDwindlePath)

        intent.dwindlePlacement = nil
        XCTAssertFalse(intent.isOffSavedDwindlePath)

        intent.savedDwindlePath = SavedDwindlePath([])
        XCTAssertTrue(intent.isOffSavedDwindlePath)
    }

    private static func placement(depth: Int, lastTurn: Int) -> PersistedDwindlePlacement {
        PersistedDwindlePlacement(
            steps: (0 ..< depth).map { level in
                PersistedDwindleSplitStep(
                    orientation: .horizontal,
                    ratio: 0.5,
                    childIndex: level == depth - 1 ? lastTurn : level % 2
                )
            },
            memberIndex: 0,
            isActiveMember: true
        )
    }

    private static func intent(_ placement: PersistedDwindlePlacement) -> RestoreIntent {
        RestoreIntent(
            topologyProfile: TopologyProfile(sortedMonitors: []),
            workspaceId: WorkspaceDescriptor.ID(),
            preferredMonitor: nil,
            floatingFrame: nil,
            normalizedFloatingOrigin: nil,
            restoreToFloating: false,
            rescueEligible: false,
            dwindlePlacement: placement
        )
    }
}
