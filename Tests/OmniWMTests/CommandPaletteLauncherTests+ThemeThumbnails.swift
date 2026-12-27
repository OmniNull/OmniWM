// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMShellCore
import XCTest

@MainActor
extension CommandPaletteLauncherTests {
    func testShellKeepsAThumbnailWhileAnotherThemeRowUsesIt() {
        let fixture = makeFixture(mode: .files, recorder: Recorder())
        defer { fixture.cleanup() }
        let wallpaper = LauncherFileResult(
            fileURL: URL(fileURLWithPath: "/tmp/shared-wallpaper.jpg"), displayName: "Shared wallpaper"
        )
        let first = fixture.palette.shellLauncherRow(
            .theme("First"), kind: .theme, title: "First", subtitle: "", symbol: "paintpalette"
        )
        let second = fixture.palette.shellLauncherRow(
            .theme("Second"), kind: .theme, title: "Second", subtitle: "", symbol: "paintpalette"
        )
        let points = CommandPaletteController.shellIconPoints
        fixture.palette.shellFileIconRequests = [first, second].map {
            .init(id: $0.id, item: wallpaper, points: points, scale: 1)
        }
        var cancelledIDs: [String] = []
        fixture.palette.finishShellFileIconDemand([second]) { cancelledIDs.append($0.id) }
        XCTAssertEqual(fixture.palette.shellFileIconRequests.map(\.id), [second.id])
        XCTAssertTrue(cancelledIDs.isEmpty)

        fixture.palette.finishShellFileIconDemand([]) { cancelledIDs.append($0.id) }
        XCTAssertEqual(cancelledIDs, [second.id])
    }
}
