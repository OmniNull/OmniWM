// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class QuitWithSheetTests: XCTestCase {
    private final class QuitRequests: NSObject, NSApplicationDelegate {
        private(set) var count = 0

        func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
            count += 1
            return .terminateCancel
        }
    }

    func testOmniWMIsAskedToQuitWhileSheetsAreOpen() {
        let app = NSApplication.shared
        let (original, requests, owner) = (app.delegate, QuitRequests(), AppDelegate())
        app.delegate = requests
        defer { app.delegate = original }
        owner.allowQuittingWithOpenSheets()
        let (parent, sheet, second) = (window(), window(), window())
        defer { [second, sheet, parent].forEach { $0.close() } }

        begin(sheet, on: parent)
        app.terminate(nil)
        XCTAssertEqual(requests.count, 1)

        begin(second, on: sheet)
        app.terminate(nil)
        XCTAssertEqual(requests.count, 2)

        sheet.endSheet(second)
        parent.endSheet(sheet)
    }

    private func begin(_ sheet: NSWindow, on parent: NSWindow) {
        XCTAssertTrue(sheet.preventsApplicationTerminationWhenModal)
        let allowed = keyValueObservingExpectation(
            for: sheet, keyPath: #keyPath(NSWindow.preventsApplicationTerminationWhenModal), expectedValue: false
        )
        parent.beginSheet(sheet)
        XCTAssertTrue(parent.attachedSheet === sheet)
        wait(for: [allowed], timeout: failureBound)
    }

    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        return window
    }
}
