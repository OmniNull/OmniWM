// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
@testable import OmniWM
import XCTest

private enum Route {
    static let point = CGPoint(x: 80, y: 12)
    static let itemApp: pid_t = 101
    static let menuBarAgent: pid_t = 102
    static let frontmostApp: pid_t = 103

    static let panel: UInt32 = 201
    static let window: UInt32 = 202
    static let above: UInt32 = 203
    static let noWindow: SkyLightWindowRouting.FindWindowFunc = { _, _, _, _, _, _, _, _ in .noneAvailable }

    static func records(_ connections: [Int32]) -> Unmanaged<CFDictionary> {
        Unmanaged.passRetained(["Routing Records": connections.map { ["Connection ID": $0] }] as CFDictionary)
    }
}

final class SkyLightWindowRoutingTests: XCTestCase {
    func testReceiversKeepTheOrderAClickTakes() {
        let routing = routing { connection, point in
            XCTAssertEqual(connection, getpid())
            XCTAssertEqual(point, Route.point)
            return Route.records([Route.itemApp, Route.menuBarAgent, Route.frontmostApp])
        }
        XCTAssertEqual(
            Array(routing.receivers(at: Route.point)), [Route.itemApp, Route.menuBarAgent, Route.frontmostApp]
        )
    }

    func testAnUnresolvedReceiverKeepsItsPlace() {
        let routing = SkyLightWindowRouting(
            mainConnectionID: { getpid() },
            copyRecords: { _, _ in Route.records([Route.frontmostApp, Route.itemApp, Route.menuBarAgent]) },
            connectionPID: { connection, pid in
                guard connection != Route.frontmostApp else { return .illegalArgument }
                pid.pointee = connection
                return .success
            },
            findWindow: Route.noWindow
        )
        XCTAssertEqual(Array(routing.receivers(at: Route.point)), [nil, Route.itemApp, Route.menuBarAgent])
        XCTAssertFalse(MenuBarItemLocator.receivesClick(
            Route.itemApp, in: Route.menuBarAgent, receivers: routing.receivers(at: Route.point)
        ))
    }

    func testAnUnknownRouteHasNoReceivers() {
        XCTAssertEqual(Array(routing { _, _ in nil }.receivers(at: Route.point)), [])
        XCTAssertEqual(
            Array(routing { _, _ in Unmanaged.passRetained([:] as CFDictionary) }.receivers(at: Route.point)), []
        )
        XCTAssertEqual(Array(routing { _, _ in Route.records([]) }.receivers(at: Route.point)), [])
    }

    func testOnlyAnIconInTheMenuBarReceivesAForwardedClick() {
        let cases: [(receivers: [pid_t?], receivesClick: Bool)] = [
            ([Route.itemApp, Route.menuBarAgent, Route.frontmostApp], true),
            ([Route.itemApp, Route.menuBarAgent, getpid()], true),
            ([getpid()], false),
            ([Route.frontmostApp], false),
            ([Route.frontmostApp, Route.menuBarAgent, Route.frontmostApp], false),
            ([Route.menuBarAgent, Route.frontmostApp], false),
            ([Route.itemApp], false),
            ([nil, Route.itemApp, Route.menuBarAgent], false),
            ([Route.itemApp, nil, Route.menuBarAgent], false),
            ([], false)
        ]
        for (receivers, receivesClick) in cases {
            XCTAssertEqual(
                MenuBarItemLocator.receivesClick(Route.itemApp, in: Route.menuBarAgent, receivers: receivers),
                receivesClick, "\(receivers)"
            )
        }
    }

    func testClicksGoBelowAPanelUnlessAWindowAboveItTakesThem() {
        let below = routing(findWindow: { _, _, order, _, _, _, window, _ in
            window.pointee = order == 1 ? Route.window : 0
            return .success
        }) { _, _ in nil }
        XCTAssertTrue(below.sendsClicksBelow(Route.panel, at: Route.point))
        let above = routing(findWindow: { _, start, _, _, _, _, window, _ in
            window.pointee = start == Route.panel ? Route.window : Route.above
            return .success
        }) { _, _ in nil }
        XCTAssertFalse(above.sendsClicksBelow(Route.panel, at: Route.point))
        XCTAssertTrue(routing { _, _ in nil }.sendsClicksBelow(Route.panel, at: Route.point))
    }

    private func routing(
        findWindow: @escaping SkyLightWindowRouting.FindWindowFunc = Route.noWindow,
        _ copyRecords: @escaping SkyLightWindowRouting.CopyRecordsFunc
    ) -> SkyLightWindowRouting {
        SkyLightWindowRouting(
            mainConnectionID: { getpid() },
            copyRecords: copyRecords,
            connectionPID: { connection, pid in
                pid.pointee = connection
                return .success
            },
            findWindow: findWindow
        )
    }
}
