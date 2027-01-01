// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WindowSwitcherRingTests: XCTestCase {
    private struct Order: Equatable {
        let level: Int
        let mode: NSWindow.OrderingMode
        let target: UInt32
    }

    @MainActor
    private final class Recorder {
        var orders: [Order] = []
        var hides = 0
        var info: WindowServerInfo?
        var onOrder: (() -> Void)?

        var operations: BorderWindow.Operations {
            BorderWindow.Operations(
                createLayerPanel: { BorderLayerPanel(frame: $0) },
                excludeFromScreencaptureSelection: { _ in },
                queryWindowInfoDeferred: { [self] _ in info },
                backingScaleForFrame: { _ in .init(scale: 2, screenFrame: .infinite) },
                orderWindow: { [self] _, _, order in if order == .out { hides += 1 } },
                orderPanel: { [self] panel, mode, target in
                    orders.append(Order(level: panel.level.rawValue, mode: mode, target: target))
                    onOrder?()
                }
            )
        }
    }

    private let frame = CGRect(x: 40000, y: 40000, width: 400, height: 300)
    private let token = WindowToken(pid: 1234, windowId: 77)

    private func surface(_ frame: CGRect) -> DesiredBorderSurface {
        DesiredBorderSurface(token: token, frame: frame, config: BorderConfig(enabled: true))
    }

    func testItStandsAboveItsWindowOnTheLevelOfThatWindow() async {
        let recorder = Recorder()
        let raised: Int32 = 8
        recorder.info = WindowServerInfo(
            id: UInt32(token.windowId), pid: token.pid, level: raised, frame: .zero
        )
        let ring = WindowSwitcherRing(operations: recorder.operations)
        ring.show(surface(frame))
        let target = UInt32(token.windowId)
        XCTAssertEqual(recorder.orders, [Order(level: 0, mode: .above, target: target)])
        let moved = expectation(description: "It moves to the level of its window")
        recorder.onOrder = { moved.fulfill() }
        await fulfillment(of: [moved], timeout: failureBound)
        XCTAssertEqual(recorder.orders.last, Order(level: Int(raised), mode: .above, target: target))
        recorder.onOrder = nil
        ring.show(nil)
        XCTAssertEqual(recorder.hides, 1)
    }

    func testAskingForTheSamePlaceAgainDoesNothing() {
        let recorder = Recorder()
        let ring = WindowSwitcherRing(operations: recorder.operations)
        ring.show(surface(frame))
        let orders = recorder.orders.count
        ring.show(surface(frame))
        XCTAssertEqual(recorder.orders.count, orders)
        let moved = frame.offsetBy(dx: 50, dy: 0)
        ring.show(surface(moved))
        XCTAssertEqual(ring.shown?.frame, moved)
        ring.show(nil)
        ring.show(nil)
        XCTAssertNil(ring.shown)
        XCTAssertEqual(recorder.hides, 1)
    }
}
