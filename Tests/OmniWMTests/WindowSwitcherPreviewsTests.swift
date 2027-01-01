// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WindowSwitcherPreviewsTests: XCTestCase {
    func testCachedPreviewRemainsStableUntilNextOpening() throws {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let cached = try makeOverviewPreviewFrame()
        let refreshed = try makeOverviewPreviewFrame(width: 160, height: 60)
        var previews = WindowSwitcherPreviews()

        XCTAssertTrue(previews.preview(for: handle, candidate: cached) === cached)
        XCTAssertTrue(previews.preview(for: handle, candidate: refreshed) === cached)
        XCTAssertTrue(previews.preview(for: handle, candidate: nil) === cached)
        previews.removeAll()
        XCTAssertTrue(previews.preview(for: handle, candidate: refreshed) === refreshed)
    }

    func testAPictureThatIsTooSmallGivesWayToASharperOneOnly() throws {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let small = try makeOverviewPreviewFrame(width: 144, height: 88)
        let sharp = try makeOverviewPreviewFrame(width: 424, height: 258)
        let later = try makeOverviewPreviewFrame(width: 848, height: 516)
        var previews = WindowSwitcherPreviews()

        previews.expect([OverviewPreviewRequest(handle: handle, pixelWidth: 424, pixelHeight: 258)])
        XCTAssertTrue(previews.preview(for: handle, candidate: small) === small)
        XCTAssertTrue(previews.preview(for: handle, candidate: nil) === small)
        XCTAssertTrue(previews.preview(for: handle, candidate: sharp) === sharp)
        XCTAssertTrue(previews.preview(for: handle, candidate: small) === sharp)
        XCTAssertTrue(previews.preview(for: handle, candidate: later) === sharp)
    }

    func testANewWindowBehindTheSameHandleGetsItsOwnPicture() throws {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let old = try makeOverviewPreviewFrame()
        let new = try makeOverviewPreviewFrame()
        var previews = WindowSwitcherPreviews()

        XCTAssertTrue(previews.preview(for: handle, candidate: old) === old)
        handle.id = WindowToken(pid: 1, windowId: 2)
        XCTAssertNil(previews.preview(for: handle, candidate: nil))
        XCTAssertTrue(previews.preview(for: handle, candidate: new) === new)
    }

    func testMissingPreviewCanArriveWithoutReplacingOtherWindows() throws {
        let first = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let second = WindowHandle(id: WindowToken(pid: 1, windowId: 2))
        let cached = try makeOverviewPreviewFrame()
        let arrived = try makeOverviewPreviewFrame()
        var previews = WindowSwitcherPreviews()

        XCTAssertTrue(previews.preview(for: first, candidate: cached) === cached)
        XCTAssertNil(previews.preview(for: second, candidate: nil))
        XCTAssertTrue(previews.preview(for: second, candidate: arrived) === arrived)
        XCTAssertTrue(previews.preview(for: first, candidate: arrived) === cached)
        XCTAssertTrue(previews.preview(for: second, candidate: cached) === arrived)
    }
}
