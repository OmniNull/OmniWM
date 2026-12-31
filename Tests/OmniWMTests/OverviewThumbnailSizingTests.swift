// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

final class OverviewThumbnailSizingTests: XCTestCase {
    func testVisibleCardsShareOneCaptureAtLargestDisplaySize() {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let first = projection(handle: handle, frame: CGRect(x: 20, y: 20, width: 200.25, height: 160.25), scale: 1)
        let second = projection(handle: handle, frame: CGRect(x: 20, y: 20, width: 200.25, height: 160.25), scale: 2)

        let requests = OverviewThumbnailSizing.captureRequests(projections: [first, second])

        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.handle, handle)
        XCTAssertEqual(requests.first?.pixelWidth, 401)
        XCTAssertEqual(requests.first?.pixelHeight, 321)
    }

    func testScrollingStartsOnlyCardsIntersectingTheViewport() {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let hidden = projection(handle: handle, frame: CGRect(x: 20, y: -300, width: 200, height: 160))
        var scrolledLayout = hidden.layout
        scrolledLayout.scrollOffset = CGPoint(x: 0, y: -350)
        let scrolled = OverviewPreviewProjection(
            layout: scrolledLayout,
            viewportFrame: hidden.viewportFrame,
            backingScaleFactor: 1
        )

        XCTAssertTrue(OverviewThumbnailSizing.captureRequests(projections: [hidden]).isEmpty)
        XCTAssertEqual(OverviewThumbnailSizing.captureRequests(projections: [scrolled]).first?.handle, handle)
    }

    func testWindowsWithoutAPictureAreNotCaptured() {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let limit = OverviewMetrics().compactSize
        for (size, isCaptured) in [
            (CGSize(width: limit, height: limit), true), (CGSize(width: limit - 1, height: limit), false),
            (CGSize(width: limit, height: limit - 1), false)
        ] {
            let projection = projection(handle: handle, frame: CGRect(origin: CGPoint(x: 20, y: 20), size: size))
            XCTAssertEqual(OverviewThumbnailSizing.captureRequests(projections: [projection]).count, isCaptured ? 1 : 0)
        }
    }

    func testCaptureSizeUsesSettledCardGeometryDuringAnimation() {
        let handle = WindowHandle(id: WindowToken(pid: 1, windowId: 1))
        let projection = projection(handle: handle, frame: CGRect(x: 20, y: 20, width: 200, height: 160))

        let requests = OverviewThumbnailSizing.captureRequests(projections: [projection])

        XCTAssertEqual(requests.first?.pixelWidth, 200)
        XCTAssertEqual(requests.first?.pixelHeight, 160)
        XCTAssertEqual(projection.layout.window(for: handle)?.originalFrame.width, 1200)
    }

    private func projection(handle: WindowHandle, frame: CGRect, scale: CGFloat = 1) -> OverviewPreviewProjection {
        let workspaceId = UUID()
        let window = OverviewWindowItem(
            handle: handle,
            windowId: handle.windowId,
            workspaceId: workspaceId,
            title: "Window",
            appName: "App",
            appIcon: nil,
            originalFrame: CGRect(x: 0, y: 0, width: 1200, height: 900),
            overviewFrame: frame,
            matchesSearch: true
        )
        var layout = OverviewLayout()
        layout.replaceWorkspaceSections([OverviewWorkspaceSection(
            workspaceId: workspaceId,
            number: "1",
            name: "Workspace",
            windows: [window],
            sectionFrame: frame,
            labelFrame: .zero,
            contentFrame: frame,
            isActive: true
        )])
        return OverviewPreviewProjection(
            layout: layout,
            viewportFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
            backingScaleFactor: scale
        )
    }
}
