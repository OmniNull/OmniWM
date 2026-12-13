// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMIPC
import XCTest

@MainActor
final class WindowIdQueryFieldTests: XCTestCase {
    private func makeRouter() throws -> IPCQueryRouter {
        let controller = WindowAdmissionTestSupport.controller(prefix: "WindowIdQueryFieldTests")
        let frame = CGRect(x: 0, y: 0, width: 1600, height: 900)
        let monitor = Monitor(
            id: .init(displayId: 1),
            displayId: 1,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            name: "Window Id"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let token = WindowToken(pid: 880_140, windowId: 880_132)
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: token),
            pid: token.pid,
            windowId: token.windowId,
            to: workspaceId
        )
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: "window-id-tests")
        router.windowOrderedInProvider = { _ in true }
        return router
    }

    func testWindowsQueryIncludesWindowIdByDefaultAndHonorsFieldToken() throws {
        let router = try makeRouter()
        let bounds = CGRect(x: 100, y: 50, width: 600, height: 350)
        var batches: [[UInt32]] = []
        router.windowBoundsProvider = { ids in
            batches.append(ids)
            return [880_132: bounds]
        }
        let defaultWindow = try XCTUnwrap(router.windowsResult(IPCQueryRequest(name: .windows)).windows.first)
        XCTAssertEqual(defaultWindow.windowId, 880_132)
        XCTAssertEqual(defaultWindow.frame, IPCRect(ScreenCoordinateSpace.toAppKit(rect: bounds)))
        XCTAssertEqual(batches, [[880_132]])
        XCTAssertTrue(
            String(decoding: try IPCWire.makeEncoder().encode(defaultWindow), as: UTF8.self)
                .contains("\"windowId\":880132")
        )

        let pidOnly = try XCTUnwrap(
            router.windowsResult(IPCQueryRequest(name: .windows, fields: ["pid"])).windows
                .first
        )
        XCTAssertNil(pidOnly.windowId)
        XCTAssertEqual(pidOnly.pid, 880_140)

        let windowIdOnly = try XCTUnwrap(
            router.windowsResult(IPCQueryRequest(name: .windows, fields: ["window-id"])).windows.first
        )
        XCTAssertEqual(windowIdOnly.windowId, 880_132)
        XCTAssertNil(windowIdOnly.pid)
        XCTAssertNil(windowIdOnly.frame)
        XCTAssertEqual(batches, [[880_132]])
        XCTAssertTrue(IPCAutomationManifest.windowFieldCatalog.contains("window-id"))
    }

    func testWindowsChangedUsesTheSameFramesAsTheDefaultQuery() throws {
        let router = try makeRouter()
        let bounds = CGRect(x: -100, y: 50, width: 600, height: 350)
        var batches: [[UInt32]] = []
        router.windowBoundsProvider = { ids in
            batches.append(ids)
            return [880_132: bounds]
        }

        let event = IPCResult(channel: .windowsChanged, queryRouter: router, eventId: UUID())
        let query = IPCResult(query: IPCQueryRequest(name: .windows), queryRouter: router)
        XCTAssertEqual(event, query)
        XCTAssertEqual(batches, [[880_132], [880_132]])
    }

    func testFrameQuerySkipsBoundsWhenVisibilityRejectsEveryWindow() throws {
        let router = try makeRouter()
        router.windowOrderedInProvider = { _ in false }
        router.windowBoundsProvider = { _ in
            XCTFail("No visible windows need bounds")
            return [:]
        }
        let request = IPCQueryRequest(name: .windows, selectors: IPCQuerySelectors(visible: true), fields: ["frame"])
        XCTAssertTrue(router.windowsResult(request).windows.isEmpty)
    }

    func testFrameQueryBatchesMatchingWindowsAcrossWorkspacesAndRefreshesEveryRequest() throws {
        let router = try makeRouter()
        let manager = router.controller.workspaceManager
        let first = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: true))
        let second = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: true))
        let left = WindowToken(pid: 880_141, windowId: 880_133)
        let right = WindowToken(pid: 880_141, windowId: 880_134)
        for (token, workspace) in [(left, first), (right, second)] {
            _ = manager.addWindow(
                WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId,
                to: workspace, mode: .floating
            )
        }
        let steam = WindowToken(pid: 880_142, windowId: 880_135)
        let observed = CGRect(x: 50, y: 230, width: 500, height: 180)
        XCTAssertTrue(manager.addSteamUpdaterWindow(steam, to: first, frame: observed))
        _ = manager.setManagedFocus(left, in: first)
        _ = manager.setManagedFocus(right, in: second)

        let nativeBounds = CGRect(x: -300, y: 40, width: 200, height: 100)
        let steamBounds = CGRect(x: 80, y: 90, width: 420, height: 140)
        var batches: [[UInt32]] = []
        router.windowBoundsProvider = { ids in
            batches.append(ids.sorted())
            if batches.count == 1 {
                return [UInt32(steam.windowId): steamBounds, UInt32(left.windowId): nativeBounds]
            }
            return [UInt32(right.windowId): nativeBounds]
        }
        let request = IPCQueryRequest(
            name: .windows, selectors: IPCQuerySelectors(floating: true), fields: ["window-id", "frame"], sort: .mru
        )
        let expected = [left, right, steam].map { UInt32($0.windowId) }
        let nativeFrame = IPCRect(ScreenCoordinateSpace.toAppKit(rect: nativeBounds))
        let steamFrame = IPCRect(ScreenCoordinateSpace.toAppKit(rect: steamBounds))
        let windows = router.windowsResult(request).windows
        XCTAssertEqual(batches, [expected])
        XCTAssertEqual(windows.compactMap(\.windowId), [right.windowId, left.windowId, steam.windowId])
        XCTAssertEqual(windows.map(\.frame), [nil, nativeFrame, steamFrame])

        let refreshed = router.windowsResult(request).windows
        XCTAssertEqual(batches, [expected, expected])
        XCTAssertEqual(refreshed.map(\.frame), [nativeFrame, nil, IPCRect(observed)])
    }
}
