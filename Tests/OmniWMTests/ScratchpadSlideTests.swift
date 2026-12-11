// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ScratchpadSlideTests: XCTestCase {
    private static let restoredFrame = CGRect(x: 120, y: 80, width: 900, height: 620)

    func testSlideIsOffByDefaultAndScratchpadsMoveAtOnce() throws {
        XCTAssertFalse(SettingsExport.defaults().slideScratchpads)
        let fixture = try makeFixture(slides: false)
        let token = addFloatingWindow(pid: 981_001, windowId: 981_101, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertNotNil(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId))
    }

    func testSettingDefaultsOffAndRoundTrips() throws {
        var export = SettingsExport.defaults()
        XCTAssertFalse(export.slideScratchpads)
        for enabled in [false, true] {
            export.slideScratchpads = enabled
            let data = try SettingsLuauDocument.initialSource(export)
            XCTAssertEqual(try SettingsLuauDocument(data).export.slideScratchpads, enabled)
        }

        let canonical = String(decoding: try SettingsLuauDocument.initialSource(.defaults()), as: UTF8.self)
        var lines = canonical.components(separatedBy: "\n")
        let index = try XCTUnwrap(
            lines.firstIndex { $0.trimmingCharacters(in: .whitespaces).hasPrefix("slideScratchpads = ") }
        )
        lines.remove(at: index)
        let omitted = try SettingsLuauDocument(Data(lines.joined(separator: "\n").utf8))
        XCTAssertFalse(omitted.export.slideScratchpads)
    }

    func testRescanDoesNotMistakeASlidingWindowForARevealedOne() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_099, windowId: 981_199, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        finishSlides(fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        let reveal = try XCTUnwrap(revealLanding(token, in: fixture))
        tick(fixture, fraction: 0.5)
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        var seenKeys: Set<WindowToken> = []

        fixture.refresh.preserveScratchpadHiddenWindowsDuringFullRescan(
            [entry],
            windowServerInfoByWindowId: [
                token.windowId: WindowServerInfo(
                    id: UInt32(token.windowId), pid: token.pid, level: 0,
                    frame: ScreenCoordinateSpace.toWindowServer(rect: Self.restoredFrame.offsetBy(dx: 600, dy: 0))
                )
            ],
            seenKeys: &seenKeys
        )

        XCTAssertEqual(seenKeys, [token])
        XCTAssertEqual(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId), reveal.transactionId)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertTrue(fixture.slides.isSliding(token.windowId))
    }

    func testDisabledAnimationsAndReduceMotionKeepScratchpadsInstant() throws {
        let mutations: [(String, (WMController) -> Void)] = [
            ("animations off", { $0.motionPolicy.animationsEnabled = false }),
            ("reduce motion", { $0.motionPolicy.systemReducesMotion = true })
        ]
        for (index, mutation) in mutations.enumerated() {
            let fixture = try makeFixture()
            mutation.1(fixture.controller)
            let token = addFloatingWindow(pid: 981_011 + Int32(index), windowId: 981_111 + index, to: fixture)

            XCTAssertEqual(assign(token, to: 1, in: fixture), .executed, mutation.0)
            XCTAssertTrue(fixture.slides.isIdle, mutation.0)
            XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed, mutation.0)
            XCTAssertTrue(fixture.slides.isIdle, mutation.0)
        }
    }

    func testRevealSlidesInThenWritesTheRestoredFrameBeforeStacking() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_021, windowId: 981_121, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertTrue(fixture.slides.isSliding(token.windowId))
        finishSlides(fixture)
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        let reveal = try XCTUnwrap(revealLanding(token, in: fixture))
        XCTAssertEqual(reveal.targetFrame, Self.restoredFrame)
        XCTAssertEqual(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId), reveal.transactionId)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        tick(fixture, fraction: 0.5)
        let midway = try XCTUnwrap(fixture.slides.book.presentedOrigin(for: token.windowId, at: fixture.clock.time))
        XCTAssertGreaterThan(midway.x, Self.restoredFrame.minX)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)

        finishSlides(fixture)

        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertEqual(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId), reveal.transactionId)
        try completeReveal(token, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        XCTAssertEqual(fixture.focusRecorder.focusedWindowIds, [UInt32(token.windowId)])
    }

    func testHideParksLogicallyAtOnceAndPhysicallyAtTheEnd() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_031, windowId: 981_131, to: fixture)
        try revealFully(token, in: fixture)

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        let park = try XCTUnwrap(parkLanding(token, in: fixture))
        XCTAssertNotEqual(park.frame.origin, Self.restoredFrame.origin)
        finishSlides(fixture)
        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertEqual(fixture.controller.workspaceManager.floatingState(for: token)?.lastFrame, Self.restoredFrame)
    }

    func testTogglingAgainMidRevealTurnsTheWindowBackToItsParkedFrame() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_041, windowId: 981_141, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        finishSlides(fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        let reveal = try XCTUnwrap(revealLanding(token, in: fixture))
        tick(fixture, fraction: 0.4)
        let presented = try XCTUnwrap(fixture.slides.book.presentedOrigin(for: token.windowId, at: fixture.clock.time))

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        let park = try XCTUnwrap(parkLanding(token, in: fixture))
        XCTAssertEqual(park.frame.origin, reveal.parkedFrame.origin)
        XCTAssertEqual(fixture.slides.book.presentedOrigin(for: token.windowId, at: fixture.clock.time), presented)
        XCTAssertNil(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId))
        XCTAssertNil(fixture.controller.workspaceManager.revealedScratchpadIndex())
        finishSlides(fixture)
        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
        XCTAssertEqual(fixture.controller.workspaceManager.floatingState(for: token)?.lastFrame, Self.restoredFrame)
    }

    func testTogglingAgainMidHideRevealsFromWhereTheWindowIs() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_051, windowId: 981_151, to: fixture)
        try revealFully(token, in: fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        tick(fixture, fraction: 0.4)
        let presented = try XCTUnwrap(fixture.slides.book.presentedOrigin(for: token.windowId, at: fixture.clock.time))

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        let reveal = try XCTUnwrap(revealLanding(token, in: fixture))
        XCTAssertEqual(reveal.targetFrame, Self.restoredFrame)
        XCTAssertEqual(fixture.slides.book.presentedOrigin(for: token.windowId, at: fixture.clock.time), presented)
        finishSlides(fixture)
        try completeReveal(token, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 1)
    }

    func testSwitchingScratchpadsMidRevealParksTheFirstAndRevealsTheSecond() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 981_061, windowId: 981_161, to: fixture)
        let second = addFloatingWindow(pid: 981_062, windowId: 981_162, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 2, in: fixture), .executed)
        finishSlides(fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        tick(fixture, fraction: 0.4)

        XCTAssertEqual(fixture.controller.toggleScratchpad(2), .executed)
        XCTAssertNotNil(revealLanding(second, in: fixture))
        tick(fixture, fraction: 0.5)

        XCTAssertNotNil(parkLanding(first, in: fixture))
        XCTAssertNil(fixture.refresh.pendingRevealTransactionId(forWindowId: first.windowId))
        finishSlides(fixture)
        XCTAssertTrue(fixture.slides.isIdle)
        try completeReveal(second, in: fixture)
        XCTAssertEqual(fixture.controller.workspaceManager.revealedScratchpadIndex(), 2)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: first)?.isScratchpad, true)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: second))
    }

    func testSeveralRevealedWindowsStackOnlyAfterEveryOneHasLanded() throws {
        let fixture = try makeFixture()
        let first = addFloatingWindow(pid: 981_071, windowId: 981_171, to: fixture)
        let second = addFloatingWindow(pid: 981_072, windowId: 981_172, to: fixture)
        XCTAssertEqual(assign(first, to: 1, in: fixture), .executed)
        XCTAssertEqual(assign(second, to: 1, in: fixture), .executed)
        finishSlides(fixture)
        fixture.focusRecorder.reset()

        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)

        XCTAssertNotNil(revealLanding(first, in: fixture))
        XCTAssertNotNil(revealLanding(second, in: fixture))
        tick(fixture, fraction: 0.7)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        finishSlides(fixture)
        XCTAssertTrue(fixture.slides.isIdle)
        try completeReveal(first, in: fixture, completeFronting: false)
        XCTAssertTrue(fixture.focusRecorder.focusedWindowIds.isEmpty)
        try completeReveal(second, in: fixture)
        XCTAssertEqual(
            Set(fixture.focusRecorder.focusedWindowIds),
            [UInt32(first.windowId), UInt32(second.windowId)]
        )
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: first))
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: second))
    }

    func testWindowWhosePathWouldCrossAnotherDisplayParksInstantly() throws {
        let middle = Monitor(
            id: .init(displayId: 981_902), displayId: 981_902,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false, name: "Middle"
        )
        let left = Monitor(
            id: .init(displayId: 981_903), displayId: 981_903,
            frame: CGRect(x: -2560, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: -2560, y: 0, width: 2560, height: 1410),
            hasNotch: false, name: "Left"
        )
        let right = Monitor(
            id: .init(displayId: 981_904), displayId: 981_904,
            frame: CGRect(x: 2560, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 2560, y: 0, width: 2560, height: 1410),
            hasNotch: false, name: "Right"
        )
        let base = try makeFixture(monitors: [middle, left, right])
        let manager = base.controller.workspaceManager
        let onMiddle = try fixture(base, on: middle)
        let between = addFloatingWindow(pid: 981_081, windowId: 981_181, to: onMiddle)

        XCTAssertEqual(assign(between, to: 1, in: onMiddle), .executed)

        XCTAssertTrue(base.slides.isIdle)
        XCTAssertEqual(manager.hiddenState(for: between)?.isScratchpad, true)

        let onLeft = try fixture(base, on: left)
        let outer = addFloatingWindow(pid: 981_082, windowId: 981_182, to: onLeft)
        manager.setFloatingState(
            FloatingState(
                lastFrame: Self.restoredFrame.offsetBy(dx: -2560, dy: 0),
                normalizedOrigin: CGPoint(x: 0.05, y: 0.05),
                referenceMonitorId: left.id,
                restoreToFloating: true
            ),
            for: outer
        )
        base.controller.layoutRefreshController.fastFrameProvider = { _, _ in
            Self.restoredFrame.offsetBy(dx: -2560, dy: 0)
        }

        XCTAssertEqual(assign(outer, to: 2, in: onLeft), .executed)

        let park = try XCTUnwrap(parkLanding(outer, in: onLeft))
        XCTAssertLessThan(park.frame.minX, left.frame.minX + 2)
        XCTAssertEqual(base.slides.book.flight(for: outer.windowId)?.displayId, left.displayId)
    }

    func testTurningTheSettingOffMidSlideFinishesTheWriteOnTheNextFrame() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_091, windowId: 981_191, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        finishSlides(fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        let reveal = try XCTUnwrap(revealLanding(token, in: fixture))
        tick(fixture, fraction: 0.3)

        fixture.controller.settings.slideScratchpads = false
        tick(fixture, fraction: 0.01)

        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertEqual(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId), reveal.transactionId)
        try completeReveal(token, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
    }

    func testReduceMotionMidSlideFinishesTheParkOnTheNextFrame() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_095, windowId: 981_195, to: fixture)
        try revealFully(token, in: fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        XCTAssertNotNil(parkLanding(token, in: fixture))
        tick(fixture, fraction: 0.3)

        fixture.controller.motionPolicy.systemReducesMotion = true
        tick(fixture, fraction: 0.01)

        XCTAssertTrue(fixture.slides.isIdle)
        XCTAssertEqual(fixture.controller.workspaceManager.hiddenState(for: token)?.isScratchpad, true)
    }

    func testClosingAWindowMidSlideDropsItsFlight() throws {
        let fixture = try makeFixture()
        let token = addFloatingWindow(pid: 981_097, windowId: 981_197, to: fixture)
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        XCTAssertTrue(fixture.slides.isSliding(token.windowId))

        _ = fixture.controller.workspaceManager.removeWindow(pid: token.pid, windowId: token.windowId)
        tick(fixture, fraction: 0.5)

        XCTAssertTrue(fixture.slides.isIdle)
    }
}

extension ScratchpadSlideTests {
    final class Clock {
        var time: TimeInterval = 100
    }

    @MainActor
    struct Fixture {
        let controller: WMController
        let monitor: Monitor
        let workspaceId: WorkspaceDescriptor.ID
        let focusRecorder: FocusRecorder
        let clock: Clock

        var refresh: LayoutRefreshController {
            controller.layoutRefreshController
        }

        var slides: ScratchpadSlideController {
            controller.layoutRefreshController.scratchpadSlides
        }
    }

    final class FocusRecorder {
        var focusedWindowIds: [UInt32] = []
        var frontmostPID: pid_t?

        func reset() {
            focusedWindowIds.removeAll()
        }
    }

    private func makeFixture(slides: Bool = true, monitors: [Monitor]? = nil) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMScratchpadSlideTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        let focusRecorder = FocusRecorder()
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { pid, windowId, _ in
                    focusRecorder.frontmostPID = pid
                    focusRecorder.focusedWindowIds.append(windowId)
                },
                raiseWindow: { _ in },
                orderWindow: { _ in }
            )
        )
        controller.scheduleScratchpadStackingContinuation = { $0() }
        controller.axEventHandler.frontmostApplicationPIDProvider = { focusRecorder.frontmostPID }
        controller.motionPolicy.animationsEnabled = true
        controller.motionPolicy.systemReducesMotion = false
        controller.settings.slideScratchpads = slides
        let clock = Clock()
        controller.layoutRefreshController.displayLinkActivationForTests = { _ in true }
        controller.layoutRefreshController.scratchpadSlides.now = { clock.time }
        addTeardownBlock { @MainActor in controller.layoutRefreshController.resetState() }
        let monitors = monitors ?? [Monitor(
            id: .init(displayId: 981_901),
            displayId: 981_901,
            frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            hasNotch: false,
            name: "ScratchpadSlide"
        )]
        controller.layoutRefreshController.fastFrameProvider = { [weak controller] token, _ in
            guard controller?.workspaceManager.hiddenState(for: token) != nil else { return Self.restoredFrame }
            return CGRect(origin: CGPoint(x: 2559, y: 80), size: Self.restoredFrame.size)
        }
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
        let workspaceId = try XCTUnwrap(
            controller.workspaceManager.workspaceId(for: "1", createIfMissing: true)
        )
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        return Fixture(
            controller: controller,
            monitor: monitors[0],
            workspaceId: workspaceId,
            focusRecorder: focusRecorder,
            clock: clock
        )
    }

    private func fixture(_ base: Fixture, on monitor: Monitor) throws -> Fixture {
        let workspaceId = try XCTUnwrap(base.controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id)
        return Fixture(
            controller: base.controller,
            monitor: monitor,
            workspaceId: workspaceId,
            focusRecorder: base.focusRecorder,
            clock: base.clock
        )
    }

    @discardableResult
    private func addFloatingWindow(pid: pid_t, windowId: Int, to fixture: Fixture) -> WindowToken {
        let token = fixture.controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
            pid: pid,
            windowId: windowId,
            to: fixture.workspaceId,
            mode: .floating
        )
        fixture.controller.workspaceManager.setFloatingState(
            FloatingState(
                lastFrame: Self.restoredFrame,
                normalizedOrigin: CGPoint(x: 0.05, y: 0.05),
                referenceMonitorId: fixture.monitor.id,
                restoreToFloating: true
            ),
            for: token
        )
        return token
    }

    private func assign(_ token: WindowToken, to index: ScratchpadIndex, in fixture: Fixture) -> ExternalCommandResult {
        let manager = fixture.controller.workspaceManager
        _ = manager.cancelCurrentManagedFocusRequest()
        XCTAssertTrue(
            manager.setManagedFocus(
                token,
                in: manager.workspace(for: token) ?? fixture.workspaceId,
                onMonitor: fixture.monitor.id
            )
        )
        return fixture.controller.assignFocusedWindowToScratchpad(index)
    }

    private func tick(_ fixture: Fixture, fraction: Double) {
        fixture.clock.time += ScratchpadSlideMotion.config.duration * fraction
        for monitor in fixture.controller.workspaceManager.monitors {
            fixture.slides.tick(displayId: monitor.displayId, targetTime: fixture.clock.time)
        }
    }

    private func finishSlides(_ fixture: Fixture) {
        tick(fixture, fraction: 10)
    }

    private func revealFully(_ token: WindowToken, in fixture: Fixture) throws {
        XCTAssertEqual(assign(token, to: 1, in: fixture), .executed)
        finishSlides(fixture)
        XCTAssertEqual(fixture.controller.toggleScratchpad(1), .executed)
        finishSlides(fixture)
        try completeReveal(token, in: fixture)
        XCTAssertNil(fixture.controller.workspaceManager.hiddenState(for: token))
    }

    private func revealLanding(_ token: WindowToken, in fixture: Fixture) -> ScratchpadSlideReveal? {
        guard case let .reveal(reveal) = fixture.slides.book.flight(for: token.windowId)?.payload else { return nil }
        return reveal
    }

    private func parkLanding(
        _ token: WindowToken,
        in fixture: Fixture
    ) -> LayoutRefreshController.WindowPositionPlan? {
        guard case let .park(plan) = fixture.slides.book.flight(for: token.windowId)?.payload else { return nil }
        return plan
    }

    private func completeReveal(_ token: WindowToken, in fixture: Fixture, completeFronting: Bool = true) throws {
        let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: token))
        let reference = try XCTUnwrap(entry.axRef)
        let transactionId = try XCTUnwrap(fixture.refresh.pendingRevealTransactionId(forWindowId: token.windowId))
        fixture.refresh.completePendingRevealTransaction(
            with: AXFrameApplyResult(
                pid: entry.pid,
                windowId: entry.windowId,
                expectedWindow: reference,
                targetFrame: Self.restoredFrame,
                currentFrameHint: nil,
                writeResult: AXFrameWriteResult(
                    observedFrame: Self.restoredFrame,
                    writeOrder: .sizeThenPosition,
                    sizeError: .success,
                    positionError: .success,
                    failureReason: nil
                )
            ),
            transactionId: transactionId
        )
        guard completeFronting else { return }
        var awaitingActivation = Set(fixture.controller.workspaceManager.allEntries().map(\.token))
        while let request = fixture.controller.intentLedger.activeManagedRequest {
            guard awaitingActivation.remove(request.token) != nil else {
                return XCTFail("Scratchpad fronting asked for \(request.token) again after its activation")
            }
            let entry = try XCTUnwrap(fixture.controller.workspaceManager.entry(for: request.token))
            fixture.controller.axEventHandler.handleManagedAppActivation(
                entry: entry,
                isWorkspaceActive: true,
                appFullscreen: false,
                source: .workspaceDidActivateApplication,
                activeRequestId: request.requestId
            )
        }
    }
}
