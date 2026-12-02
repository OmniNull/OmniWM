// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
@testable import OmniWM
import XCTest

@MainActor
final class WindowRelaunchRestoreSavedWidthTests: XCTestCase {
    private static let fullWidth = NiriContainerSizingState(
        width: .fixed(730),
        presetWidthIndex: 2,
        isFullWidth: true,
        savedWidth: .proportion(0.6),
        hasManualSingleWindowWidthOverride: false
    )

    func testRelaunchedWindowKeepsItsSavedColumnWidthWhenNewWindowsOpenAtAppWidth() throws {
        let fixture = try RelaunchFixture()
        fixture.controller.settings.niri.opensNewWindowsAtAppWidth = true
        fixture.controller.applyNiriStripPolicies()
        fixture.controller.axEventHandler.frameObservations.observedFrame = { _ in
            CGRect(x: 0, y: 0, width: 360, height: 240)
        }
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Thread A", to: fixture.first)
        fixture.engine?.noteOpeningWindow(relaunched)

        XCTAssertEqual(fixture.manager.workspace(for: relaunched), fixture.second)
        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
    }

    func testRelaunchedWindowKeepsItsSavedColumnWidthWhenExistingWindowsKeepTheirSizes() throws {
        let fixture = try RelaunchFixture()
        fixture.keepExistingWindowSizes(observedWidth: 360)
        let old = fixture.admit(pid: 901, windowId: 501, title: "Thread A", to: fixture.second)
        fixture.layout(fixture.second)
        try fixture.setColumnSizing(Self.fullWidth, of: old, in: fixture.second)

        fixture.controller.axEventHandler.handleAppTerminated(pid: old.pid)
        let relaunched = fixture.admit(pid: 903, windowId: 503, title: "Thread A", to: fixture.first)

        fixture.layout(fixture.second)
        XCTAssertEqual(fixture.engine?.containerSizingState(for: relaunched, in: fixture.second), Self.fullWidth)
    }

    func testWindowKeepsItsSavedColumnWidthAfterAnOmniWMRestartWhenExistingWindowsKeepTheirSizes() throws {
        let session = try RelaunchFixture()
        let old = session.admit(pid: 901, windowId: 501, title: "Thread A", to: session.second)
        session.layout(session.second)
        try session.setColumnSizing(Self.fullWidth, of: old, in: session.second)
        session.layout(session.second)
        session.manager.flushPersistedWindowRestoreCatalogNow()
        let catalog = session.controller.settings.loadPersistedWindowRestoreCatalog()

        for (pid, windowId, state) in [(901, 501, "still open"), (911, 511, "reopened")] {
            let fixture = try RelaunchFixture(bootRestoreCatalog: catalog)
            fixture.keepExistingWindowSizes(observedWidth: 360)
            let window = fixture.admit(pid: pid_t(pid), windowId: windowId, title: "Thread A", to: fixture.first)

            XCTAssertEqual(fixture.manager.workspace(for: window), fixture.second, state)
            fixture.layout(fixture.second)
            XCTAssertEqual(
                fixture.engine?.containerSizingState(for: window, in: fixture.second), Self.fullWidth, state
            )
        }
    }
}
