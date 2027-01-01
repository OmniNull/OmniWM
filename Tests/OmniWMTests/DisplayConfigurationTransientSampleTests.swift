// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DisplayConfigurationTransientSampleTests: XCTestCase {
    private var sampledMonitors: [Monitor] = []

    func testMenuBarTransitionsReconcileOnlyTheStaleTopEdge() {
        let screen = CGRect(x: 1440, y: 900, width: 1680, height: 1050)
        let bounds = CGRect(x: 1440, y: -1050, width: 1680, height: 1050)
        let hidden = CGRect(x: 1480, y: 934, width: 1640, height: 1016)
        let shown = CGRect(x: 1480, y: 934, width: 1640, height: 986)
        func window(_ owner: String, _ frame: CGRect) -> [String: Any] {
            [
                kCGWindowOwnerName as String: owner,
                kCGWindowLayer as String: CGWindowLevelForKey(.mainMenuWindow),
                kCGWindowBounds as String: frame.dictionaryRepresentation
            ]
        }
        let menu = CGRect(origin: bounds.origin, size: CGSize(width: bounds.width, height: 30))
        let overlay = window("Overlay", CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 35))
        let otherDisplay = window("Window Server", menu.offsetBy(dx: -bounds.minX, dy: -bounds.minY))
        var restoring = MenuBarInsetSample(autoHides: false) {
            [overlay, otherDisplay, window("Window Server", menu)]
        }
        var hiding = MenuBarInsetSample(autoHides: true) {
            [window("Window Server", menu.offsetBy(dx: 0, dy: -menu.height))]
        }
        XCTAssertEqual(restoring.visibleFrame(hidden, screen: screen, safeAreaTop: 0, displayBounds: bounds), shown)
        XCTAssertEqual(hiding.visibleFrame(shown, screen: screen, safeAreaTop: 0, displayBounds: bounds), hidden)
        XCTAssertEqual(hiding.visibleFrame(shown, screen: screen, safeAreaTop: 30, displayBounds: bounds), shown)
        let reserved = shown.insetBy(dx: 0, dy: 5)
        XCTAssertEqual(hiding.visibleFrame(reserved, screen: screen, safeAreaTop: 0, displayBounds: bounds), reserved)

        var missing = MenuBarInsetSample(autoHides: false) {
            [overlay, otherDisplay, window("Window Server", menu.offsetBy(dx: 0, dy: -menu.height))]
        }
        XCTAssertEqual(missing.visibleFrame(hidden, screen: screen, safeAreaTop: 0, displayBounds: bounds), hidden)
    }

    func testMissingOrUnrelatedWindowDataKeepsTheReportedFrame() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bar = CGRect(origin: screen.origin, size: CGSize(width: screen.width, height: 30))
        let window: [String: Any] = [
            kCGWindowOwnerName as String: "Window Server",
            kCGWindowLayer as String: CGWindowLevelForKey(.normalWindow),
            kCGWindowBounds as String: bar.dictionaryRepresentation
        ]
        var menu = window
        menu[kCGWindowLayer as String] = Int64(CGWindowLevelForKey(.mainMenuWindow))
        var malformed = menu
        malformed[kCGWindowBounds as String] = NSNull()
        var unrelated = MenuBarInsetSample(autoHides: false) { [window, malformed] }
        var missing = MenuBarInsetSample(autoHides: false) { nil }
        var matching = MenuBarInsetSample(autoHides: false) { [window, malformed, menu] }
        var expected = screen
        expected.size.height -= bar.height

        XCTAssertEqual(unrelated.visibleFrame(screen, screen: screen, safeAreaTop: 0, displayBounds: screen), screen)
        XCTAssertEqual(missing.visibleFrame(screen, screen: screen, safeAreaTop: 0, displayBounds: screen), screen)
        XCTAssertEqual(matching.visibleFrame(screen, screen: screen, safeAreaTop: 0, displayBounds: screen), expected)
    }

    func testWindowInventoryIsLazyAndSharedAcrossDisplaysInOneSample() {
        var reads = 0
        var sample = MenuBarInsetSample(autoHides: false) {
            reads += 1
            return []
        }
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 870)
        XCTAssertEqual(sample.visibleFrame(visible, screen: screen, safeAreaTop: 0, displayBounds: screen), visible)
        XCTAssertEqual(sample.visibleFrame(screen, screen: screen, safeAreaTop: 30, displayBounds: screen), screen)
        XCTAssertEqual(reads, 0)

        for display in [screen, screen.offsetBy(dx: screen.width, dy: 0)] {
            XCTAssertEqual(
                sample.visibleFrame(display, screen: display, safeAreaTop: 0, displayBounds: display),
                display
            )
        }
        XCTAssertEqual(reads, 1)
    }

    func testStartingObservationReconcilesMenuBarInsetThatSettledAfterServiceStart() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "DisplayConfigurationTransientSampleTests")
        let lifecycle = controller.serviceLifecycleManager
        let withMenuBar = makeMonitor(displayId: 1, name: "External", originX: 0, width: 1440, menuBarHeight: 30)
        let withoutMenuBar = makeMonitor(displayId: 1, name: "External", originX: 0, width: 1440)
        let bar = controller.settings.workspaceBar
        bar.position = .left
        bar.fullWidth = true
        controller.settings.gaps.outerGapTop = 0
        controller.settings.borders.enabled = false

        lifecycle.monitorConfiguration.refreshForServiceStart(currentMonitors: [withMenuBar])
        XCTAssertEqual(controller.workspaceManager.monitors, [withMenuBar])
        lifecycle.monitorConfiguration.currentMonitorsProvider = { [withoutMenuBar] }
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer {
            lifecycle.monitorConfiguration.stopObserving()
            lifecycle.topologyInventory.cancel()
            controller.eventIntake.close()
            controller.layoutRefreshController.resetState()
        }

        lifecycle.monitorConfiguration.startObserving()
        controller.eventIntake.drainNow()

        let monitor = try XCTUnwrap(controller.workspaceManager.monitors.first)
        XCTAssertEqual(monitor.visibleFrame, withoutMenuBar.frame)
        let resolved = bar.resolved(for: monitor)
        let barFrame = WorkspaceBarGeometry.resolve(monitor: monitor, resolved: resolved, isVisible: true)
            .frame(fittingLength: 100, monitor: monitor, resolved: resolved)
        XCTAssertEqual(barFrame.height, withoutMenuBar.frame.height)
        XCTAssertEqual(controller.layoutFrames(for: monitor, scale: 1).workingFrame.maxY, withoutMenuBar.frame.maxY)
    }

    func testTransientUnusableResampleDoesNotTearDownPresentMonitor() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "DisplayConfigurationTransientSampleTests")
        let manager = controller.serviceLifecycleManager
        defer { controller.layoutRefreshController.resetState() }
        manager.topologyInventory.sampleProvider = { nil }
        manager.topologyInventory.sleeper = { _ in await Task.yield() }

        let first = makeMonitor(displayId: 1, name: "First", originX: 0, width: 1440)
        let second = makeMonitor(displayId: 2, name: "Second", originX: 1440, width: 1440)
        controller.workspaceManager.applyMonitorConfigurationChange([first, second])
        controller.niriLayoutHandler.enableNiriLayout()
        controller.syncMonitorsToNiriEngine()
        let niriSecond = try XCTUnwrap(controller.niriEngine?.monitor(for: second.id))
        let seq = controller.workspaceManager.worldSeq

        manager.monitorConfiguration.currentMonitorsProvider = { [
            first,
            self.makeMonitor(displayId: 2, name: "Second", originX: 1440, width: 1)
        ] }
        manager.monitorConfiguration.handle(.disconnected(second.id))

        XCTAssertTrue(controller.niriEngine?.monitor(for: second.id) === niriSecond)
        XCTAssertEqual(controller.workspaceManager.monitors, [first, second])
        XCTAssertEqual(controller.workspaceManager.worldSeq, seq)

        let moved = makeMonitor(displayId: 2, name: "Second", originX: 1540, width: 1440)
        manager.monitorConfiguration.currentMonitorsProvider = { [first, moved] }
        manager.monitorConfiguration.handle(.reconfigured(moved))

        XCTAssertEqual(controller.workspaceManager.monitors, [first, moved])
        XCTAssertNotNil(controller.niriEngine?.monitor(for: second.id))
        XCTAssertGreaterThan(controller.workspaceManager.worldSeq, seq)
    }

    func testObserverIgnoresUnusableSampleAsBaseline() {
        let first = makeMonitor(displayId: 1, name: "First", originX: 0, width: 1440)
        let second = makeMonitor(displayId: 2, name: "Second", originX: 1440, width: 1440)
        sampledMonitors = [first, second]
        let observer = DisplayConfigurationObserver(initialMonitors: sampledMonitors) { self.sampledMonitors }
        var events: [DisplayConfigurationObserver.DisplayEvent] = []
        var samplesWithoutChange = 0
        observer.setEventHandler { events.append($0) }
        observer.onSampleWithoutChange = { samplesWithoutChange += 1 }

        sampledMonitors = [makeMonitor(displayId: 1, name: "First", originX: 0, width: 1), second]
        observer.sampleNow()
        XCTAssertEqual(samplesWithoutChange, 0)
        sampledMonitors = [first, second]
        observer.sampleNow()

        XCTAssertTrue(events.isEmpty)
        XCTAssertEqual(samplesWithoutChange, 1)
    }

    func testSafeApertureChangeResamplesNotchMetadata() async {
        let plain = makeMonitor(displayId: 1, name: "Built-in", originX: 0, width: 1512)
        let notched = makeMonitor(displayId: 1, name: "Built-in", originX: 0, width: 1512, notchRange: 666 ... 846)
        let external = makeMonitor(displayId: 2, name: "External", originX: 1512, width: 1440)
        sampledMonitors = [plain, external]
        let observer = DisplayConfigurationObserver(initialMonitors: sampledMonitors) { self.sampledMonitors }
        var reconfigured: [Monitor] = []
        var resampled: XCTestExpectation?
        observer.setEventHandler { event in
            guard case let .reconfigured(monitor) = event else {
                XCTFail("Unexpected display event \(event)")
                return
            }
            reconfigured.append(monitor)
            resampled?.fulfill()
        }

        for builtIn in [notched, plain] {
            sampledMonitors = [builtIn, external]
            let notified = expectation(description: "Resampled after safe aperture change")
            resampled = notified
            NotificationCenter.default.post(name: .screenSafeApertureDidChange, object: nil)
            await fulfillment(of: [notified], timeout: failureBound)
        }
        observer.sampleNow()

        XCTAssertEqual(reconfigured, [notched, plain])
    }

    func testObserverReportsMainDisplaySwapWithUnchangedGeometry() {
        sampledMonitors = [
            makeMonitor(displayId: 1, name: "First", originX: 0, width: 1440, isMain: true),
            makeMonitor(displayId: 2, name: "Second", originX: 1440, width: 1440, isMain: false)
        ]
        let observer = DisplayConfigurationObserver(initialMonitors: sampledMonitors) { self.sampledMonitors }
        var reconfigured: [Monitor] = []
        observer.setEventHandler { event in
            guard case let .reconfigured(monitor) = event else {
                XCTFail("Unexpected display event \(event)")
                return
            }
            reconfigured.append(monitor)
        }
        let swapped = [
            makeMonitor(displayId: 1, name: "First", originX: 0, width: 1440, isMain: false),
            makeMonitor(displayId: 2, name: "Second", originX: 1440, width: 1440, isMain: true)
        ]

        sampledMonitors = swapped
        observer.sampleNow()
        observer.sampleNow()

        XCTAssertEqual(reconfigured.sorted { $0.displayId < $1.displayId }, swapped)
    }

    private func makeMonitor(
        displayId: CGDirectDisplayID,
        name: String,
        originX: CGFloat,
        width: CGFloat,
        notchRange: ClosedRange<CGFloat>? = nil,
        isMain: Bool? = nil,
        menuBarHeight: CGFloat = 0
    ) -> Monitor {
        let frame = CGRect(x: originX, y: 0, width: width, height: 900)
        return Monitor(
            id: .init(displayId: displayId),
            displayId: displayId,
            frame: frame,
            visibleFrame: CGRect(x: originX, y: 0, width: width, height: frame.height - menuBarHeight),
            hasNotch: notchRange != nil,
            notchRange: notchRange,
            name: name,
            isMain: isMain
        )
    }
}
