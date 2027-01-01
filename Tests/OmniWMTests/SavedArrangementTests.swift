// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class SavedArrangementTests: XCTestCase {
    private let displays = [FakeDisplays.main, FakeDisplays.side]

    private func mode(_ id: CGDirectDisplayID) -> DisplayMode? {
        displays.first { $0.id == id }.map {
            DisplayMode(width: $0.frame.width, height: $0.frame.height, scale: 2, refreshRate: 60, rotation: 0)
        }
    }

    private func entry(
        _ display: ConnectedDisplay,
        _ change: [String: Any] = [:],
        rotation: Double = 0
    ) -> [String: Any] {
        let info: [String: Any] = [
            "OriginX": Double(display.frame.minX), "OriginY": Double(display.frame.minY),
            "Wide": Double(display.frame.width), "High": Double(display.frame.height), "Scale": 2.0, "Hz": 60.0
        ]
        return [
            "UUID": (display.uuid ?? "").lowercased(), "Rotation": rotation,
            "CurrentInfo": info.merging(change) { $1 }
        ]
    }

    private func sets(_ sets: [[[String: Any]]]) -> [String: Any] {
        ["Configs": sets.map { ["DisplayConfig": $0] }]
    }

    private func arrangement(in sets: Any?) -> SavedArrangement? {
        SavedArrangement(of: displays, in: sets, mode: mode)
    }

    func testTheSetOfExactlyTheseDisplaysCounts() {
        let other = ConnectedDisplay(
            id: 9, uuid: "00000000-0000-0000-0000-00000000000D", frame: FakeDisplays.side.frame,
            isMain: false, isMirrored: false
        )
        let found = arrangement(in: sets([
            [entry(FakeDisplays.main)], [entry(FakeDisplays.main), entry(FakeDisplays.side), entry(other)],
            [entry(FakeDisplays.main), entry(other)], displays.map { entry($0) }
        ]))

        XCTAssertEqual(found, SavedArrangement(
            origins: Dictionary(uniqueKeysWithValues: displays.map { ($0.uuid ?? "", $0.frame.origin) }),
            hasModesOnScreen: true
        ))
        XCTAssertEqual(
            arrangement(in: sets([[entry(FakeDisplays.main)], [entry(FakeDisplays.main), entry(other)]])),
            SavedArrangement(origins: [:], hasModesOnScreen: false)
        )
    }

    func testAModeUnlikeTheOneOnScreenShows() {
        let changes: [String: Any] = ["Wide": 1280.0, "High": 720.0, "Scale": 1.0, "Hz": 24.0]
        for (key, value) in changes {
            let found = arrangement(in: sets([[entry(FakeDisplays.main), entry(FakeDisplays.side, [key: value])]]))
            XCTAssertEqual(found?.hasModesOnScreen, false, key)
        }
        let turned = arrangement(in: sets([[entry(FakeDisplays.main), entry(FakeDisplays.side, rotation: 90)]]))
        XCTAssertEqual(turned?.hasModesOnScreen, false)
    }

    func testSettingsInAnotherFormAreNotRead() {
        let missing = displays.map { entry($0).filter { $0.key != "CurrentInfo" } }
        for unknown: Any? in [nil, "text", ["Configs": "text"], sets([missing])] {
            XCTAssertNil(arrangement(in: unknown))
        }
    }
}
