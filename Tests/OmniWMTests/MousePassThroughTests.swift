// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class MousePassThroughTests: XCTestCase {
    private let frame = CGRect(x: 300, y: 500, width: 600, height: 40)

    func testOnlyTheSpotIsCutOut() {
        let spot = MousePassThrough.spot(at: CGPoint(x: 420, y: 510))
        let parts = frame.cuttingOut(spot)
        XCTAssertTrue(parts.allSatisfy { !$0.intersects(spot) })
        XCTAssertEqual(area(parts), area([frame]) - area([spot]))
        XCTAssertEqual(parts.reduce(.null) { $0.union($1) }, frame)
    }

    func testASpotAtTheEdgeCutsOnlyWhatIsInside() {
        let spot = MousePassThrough.spot(at: frame.origin)
        XCTAssertEqual(area(frame.cuttingOut(spot)), area([frame]) - area([spot.intersection(frame)]))
        XCTAssertEqual(frame.cuttingOut(MousePassThrough.spot(at: .zero)), [frame])
    }

    func testOverlappingClicksKeepEachSpotOpenUntilItsOwnClickEnds() {
        let panel = ShellFocusPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let first = CGPoint(x: 420, y: 510), second = CGPoint(x: 700, y: 530)
        XCTAssertNil(panel.eventShape)

        panel.openSpot(at: first)
        panel.openSpot(at: second)
        panel.openSpot(at: second)
        XCTAssertFalse(takesClick(panel, at: first))
        XCTAssertFalse(takesClick(panel, at: second))
        XCTAssertTrue(takesClick(panel, at: frame.center))

        panel.closeSpot(at: first)
        panel.closeSpot(at: second)
        XCTAssertTrue(takesClick(panel, at: first))
        XCTAssertFalse(takesClick(panel, at: second))
        panel.closeSpot(at: second)
        XCTAssertNil(panel.eventShape)
    }

    func testAnOpenSpotStaysAtItsPointWhenThePanelMoves() {
        let panel = ShellFocusPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        let point = CGPoint(x: 420, y: 510)
        panel.openSpot(at: point)
        panel.setFrame(frame.insetBy(dx: -50, dy: 0), display: false)
        XCTAssertFalse(takesClick(panel, at: point))
        XCTAssertTrue(takesClick(panel, at: CGPoint(x: panel.frame.minX, y: point.y)))
        XCTAssertTrue(takesClick(panel, at: CGPoint(x: panel.frame.maxX - 1, y: point.y)))
        panel.closeSpot(at: point)
    }

    func testAnIslandTakesClicksOnlyWhereItIsPaintedWhileASpotIsOpen() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        panel.setEnvelope(frame)
        let painted = frame.divided(atDistance: 100, from: .minXEdge).slice
        panel.paintedRegions = { [painted] }
        panel.alphaValue = 0.6
        let opacity = panel.alphaValue

        panel.openSpot(at: painted.center)
        XCTAssertFalse(takesClick(panel, at: painted.center))
        XCTAssertTrue(takesClick(panel, at: CGPoint(x: painted.minX + 1, y: painted.midY)))
        XCTAssertFalse(takesClick(panel, at: frame.center))
        XCTAssertEqual(panel.alphaValue, opacity)
        XCTAssertFalse(panel.ignoresMouseEvents)
        panel.closeSpot(at: painted.center)
        XCTAssertNil(panel.eventShape)
    }

    func testOnlyVisiblePanelsAtThePointAreOpened() {
        let panel = ShellIslandPanel(content: NSView())
        defer { panel.close() }
        panel.setEnvelope(frame)
        let point = ScreenCoordinateSpace.toWindowServer(point: frame.center)
        let hidden = MousePassThrough(at: point)
        XCTAssertNil(panel.eventShape)
        hidden.end()

        panel.orderFrontRegardless()
        let beside = MousePassThrough(at: ScreenCoordinateSpace.toWindowServer(point: .zero))
        XCTAssertNil(panel.eventShape)
        beside.end()

        let passThrough = MousePassThrough(at: point)
        XCTAssertFalse(takesClick(panel, at: frame.center))
        passThrough.end()
        XCTAssertNil(panel.eventShape)
        passThrough.end()
        XCTAssertNil(panel.eventShape)
    }

    private func takesClick(_ panel: ShellFocusPanel, at point: CGPoint) -> Bool {
        guard let shape = panel.eventShape else { return true }
        let point = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
        return shape.contains { $0.contains(point) }
    }

    private func area(_ rects: [CGRect]) -> CGFloat {
        rects.reduce(0) { $0 + $1.width * $1.height }
    }
}
