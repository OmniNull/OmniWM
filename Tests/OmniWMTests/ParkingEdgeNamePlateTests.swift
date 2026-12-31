// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class ParkingEdgeNamePlateTests: XCTestCase {
    @MainActor private final class Edge {
        let bounds = CGRect(x: 90_000, y: 92_000, width: 1_600, height: 900)
        let key = ParkingEdgeMaskKey(monitorId: .init(displayId: 989_002), side: .right)
        let workspaceId = WorkspaceDescriptor.ID()
        let pause = ParkingEdgeInteractionTests.Dwell()
        let manager: ParkingEdgeMaskManager
        var pointer: CGPoint
        var isAllowed = true

        var atTheEdge: CGPoint {
            key.side.frame(in: bounds).center
        }

        init() {
            let pause = pause
            pointer = key.side.frame(in: bounds).center
            weak var edge: Edge?
            manager = ParkingEdgeMaskManager(
                pointerLocation: { edge?.pointer ?? .zero }, pause: { try await pause.sleep($0) }
            )
            edge = self
            let bounds = bounds
            manager.animationsEnabled = { false }
            manager.canInteract = { _ in edge?.isAllowed == true }
            manager.describe = { _, navigation in
                ParkingEdgeDestination(
                    title: "window \(navigation.target.windowId)", icon: nil, following: navigation.following,
                    display: bounds
                )
            }
        }

        func apply(target: Int?, following: Int = 0) {
            manager.apply([DesiredParkingEdgeMask(
                key: key, frame: key.side.frame(in: bounds),
                navigation: target.map {
                    .init(
                        workspaceId: workspaceId, target: .init(pid: 989_002, windowId: $0), hoverEnabled: false,
                        following: following
                    )
                }
            )])
        }

        func window() throws -> ParkingEdgeMaskWindow {
            try XCTUnwrap(SurfaceCoordinator.shared.visibleSurfaceInfos().first {
                $0.id == "parking-edge-mask-989002-right"
            }?.window as? ParkingEdgeMaskWindow)
        }

        func enter(_ window: ParkingEdgeMaskWindow) async throws -> Task<Void, Never> {
            let started = XCTestExpectation(description: "The short moment began")
            pause.onStart = { started.fulfill() }
            window.updateHover()
            let task = try XCTUnwrap(window.nameTask)
            await XCTWaiter().fulfillment(of: [started])
            return task
        }

        func rest(_ window: ParkingEdgeMaskWindow) async throws {
            let task = try await enter(window)
            XCTAssertNil(window.namePlate)
            pause.complete()
            await task.value
        }

        func destroy() {
            manager.removeAll()
            pause.cancelAll()
        }
    }

    func testThePlateNamesTheNextWindowAfterAShortMomentAndGoesWithThePointer() async throws {
        let edge = Edge()
        defer { edge.destroy() }
        edge.apply(target: 1, following: 2)
        let window = try edge.window()
        try await edge.rest(window)
        XCTAssertEqual(edge.pause.durations, [ParkingEdgeNamePlate.delay])
        let plate = try XCTUnwrap(window.namePlate)
        XCTAssertTrue(plate.isVisible)
        XCTAssertTrue(plate.ignoresMouseEvents)
        XCTAssertEqual(plate.destination?.title, "window 1")
        XCTAssertEqual(plate.destination?.detail, "and 2 more after it")

        edge.apply(target: 2, following: 0)
        XCTAssertEqual(plate.destination?.title, "window 2")
        XCTAssertEqual(plate.destination?.detail, "")

        edge.pointer = edge.bounds.center
        window.updateHover()
        XCTAssertFalse(plate.isVisible)
        XCTAssertNil(plate.destination)
    }

    func testPassingTheEdgeOrLosingTheTargetShowsNoPlate() async throws {
        let edge = Edge()
        defer { edge.destroy() }
        edge.apply(target: 1)
        let window = try edge.window()
        let passing = try await edge.enter(window)
        edge.pointer = edge.bounds.center
        window.updateHover()
        XCTAssertTrue(passing.isCancelled)
        XCTAssertNil(window.nameTask)
        edge.pause.cancelAll()
        await passing.value
        XCTAssertNil(window.namePlate)

        edge.pointer = edge.atTheEdge
        try await edge.rest(window)
        XCTAssertEqual(window.namePlate?.isVisible, true)
        edge.apply(target: nil)
        XCTAssertEqual(window.namePlate?.isVisible, false)
    }

    func testNoPlateWhileSomethingElseUsesThePointer() async throws {
        let edge = Edge()
        defer { edge.destroy() }
        edge.apply(target: 1)
        let window = try edge.window()
        let task = try await edge.enter(window)
        edge.isAllowed = false
        edge.pause.complete()
        await task.value
        XCTAssertNil(window.namePlate)

        edge.isAllowed = true
        edge.pointer = edge.bounds.center
        window.updateHover()
        edge.pointer = edge.atTheEdge
        try await edge.rest(window)
        XCTAssertEqual(window.namePlate?.isVisible, true)
        edge.isAllowed = false
        edge.apply(target: 1)
        XCTAssertEqual(window.namePlate?.isVisible, false)
    }

    func testThePlateStaysBesideTheFinAndOnItsDisplay() {
        let display = CGRect(x: -1_200, y: 100, width: 1_200, height: 900), size = CGSize(width: 320, height: 60)
        for side in [ParkingEdgeMaskKey.Side.left, .right, .top, .bottom] {
            for pointer in [display.origin, display.center, CGPoint(x: display.maxX, y: display.maxY)] {
                let fin = ParkingEdgeFinWindow.frame(at: pointer, maskFrame: side.frame(in: display), side: side)
                let plate = ParkingEdgeNamePlate.frame(size: size, beside: fin, side: side, on: display)
                XCTAssertTrue(display.contains(plate))
                XCTAssertFalse(plate.intersects(fin))
                XCTAssertEqual(plate.size, size)
            }
        }
    }
}
