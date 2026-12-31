// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
@testable import OmniWM
@testable import OmniWMCtl
import OmniWMIPC
import XCTest

private func onDisplay(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    let outsideEveryDisplay: CGFloat = 40000
    return CGRect(x: outsideEveryDisplay + x, y: outsideEveryDisplay + y, width: width, height: height)
}

@MainActor
final class WindowSwitcherControllerTests: XCTestCase {
    func testWindowOrderControlsDisplayedCardsAndCyclingWithinEachScope() throws {
        for order in [WindowSwitcherOrder.omniLayout, .lastUsed] {
            for scope in WindowSwitcherScope.allCases {
                let fixture = try makePresentationFixture(windowCount: 3)
                defer {
                    fixture.switcher.shutdown()
                    fixture.driver.finish()
                    fixture.controller.layoutRefreshController.resetState()
                    fixture.controller.surfaceReconciler.cleanup()
                }
                let manager = fixture.controller.workspaceManager
                let workspaceId = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: false))
                let otherWorkspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
                    named: "2", layoutType: .niri, controller: fixture.controller
                ))
                let otherToken = WindowToken(pid: 81_001, windowId: 81_104)
                _ = WindowAdmissionTestSupport.track(otherToken, in: otherWorkspaceId, controller: fixture.controller)
                manager.setManagedFocus(fixture.tokens[1], in: workspaceId)
                manager.setManagedFocus(otherToken, in: otherWorkspaceId)
                manager.setManagedFocus(fixture.tokens[2], in: workspaceId)
                manager.setManagedFocus(fixture.tokens[0], in: workspaceId)
                fixture.controller.settings.windowSwitcher.order = order

                fixture.switcher.handle(.begin(reverse: false, scope: scope))

                let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
                let content = try XCTUnwrap(panel.contentView)
                let expected: [WindowToken]
                switch order {
                case .omniLayout:
                    expected = fixture.tokens + (scope == .allWorkspaces ? [otherToken] : [])
                case .lastUsed:
                    expected = [fixture.tokens[0], fixture.tokens[2]]
                        + (scope == .allWorkspaces ? [otherToken] : []) + [fixture.tokens[1]]
                }
                XCTAssertEqual(tiles(in: content).map(\.handle.id), expected)
                XCTAssertEqual(
                    tiles(in: content).filter(\.isSelected)
                        .map(\.handle.id),
                    [fixture.tokens[2]]
                )

                fixture.switcher.handle(.cycle(reverse: false))

                let selectedIndex = try XCTUnwrap(expected.firstIndex(of: fixture.tokens[2]))
                XCTAssertEqual(
                    tiles(in: content).filter(\.isSelected)
                        .map(\.handle.id),
                    [expected[(selectedIndex + 1) % expected.count]]
                )
                XCTAssertEqual(manager.nativeManagedFocusToken, fixture.tokens[0])
            }
        }
    }

    func testSingleAndTwoWindowScopesPresentCardsWithoutChangingFocusAndCanCancel() throws {
        for windowCount in [1, 2] {
            for scope in WindowSwitcherScope.allCases {
                for reverse in [false, true] {
                    let fixture = try makePresentationFixture(windowCount: windowCount)
                    defer {
                        fixture.switcher.shutdown()
                        fixture.driver.finish()
                        fixture.controller.layoutRefreshController.resetState()
                        fixture.controller.surfaceReconciler.cleanup()
                    }

                    fixture.switcher.handle(.begin(reverse: reverse, scope: scope))

                    XCTAssertTrue(fixture.switcher.isVisible)
                    XCTAssertEqual(fixture.registry.visibleSurfaceIDs(), ["window-switcher"])
                    let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
                    let cards = tiles(in: try XCTUnwrap(panel.contentView))
                    XCTAssertEqual(cards.map(\.handle.id), fixture.tokens)
                    XCTAssertEqual(
                        cards.filter(\.isSelected)
                            .map(\.handle.id),
                        [fixture.tokens[windowCount - 1]]
                    )
                    XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, fixture.tokens[0])

                    fixture.switcher.handle(.cycle(reverse: reverse))
                    XCTAssertTrue(fixture.switcher.isVisible)
                    fixture.switcher.handle(.cancel)

                    XCTAssertFalse(fixture.switcher.isVisible)
                    XCTAssertTrue(fixture.registry.visibleWindows().isEmpty)
                    XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, fixture.tokens[0])
                    XCTAssertNil(fixture.controller.focusPolicyEngine.activeLease)
                }
            }
        }
    }

    func testMinimizedCardSurvivesAnEarlierOrderOutWhileWithdrawnOnlyWindowsStayExcluded() throws {
        let fixture = try makePresentationFixture(windowCount: 3)
        defer { fixture.close() }
        let handler = fixture.controller.axEventHandler
        for token in fixture.tokens.dropFirst() {
            XCTAssertTrue(handler.updateWindowNativeWithdrawalState(true, token: token, requestRefresh: false))
        }
        let minimized = fixture.tokens[1]
        XCTAssertTrue(handler.updateWindowMinimizedState(true, token: minimized, requestRefresh: false))

        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))

        XCTAssertEqual(try fixture.cardTokens(), Array(fixture.tokens.prefix(2)))
        XCTAssertEqual(try fixture.selectedTokens(), [minimized])
    }

    func testSingleWindowScopeCanExpandToWindowsOnAnotherWorkspace() throws {
        let fixture = try makePresentationFixture(windowCount: 1)
        defer {
            fixture.switcher.shutdown()
            fixture.driver.finish()
            fixture.controller.layoutRefreshController.resetState()
            fixture.controller.surfaceReconciler.cleanup()
        }
        let otherWorkspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: fixture.controller
        ))
        let otherToken = WindowToken(pid: 81_001, windowId: 81_102)
        _ = WindowAdmissionTestSupport.track(otherToken, in: otherWorkspaceId, controller: fixture.controller)

        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))

        XCTAssertTrue(fixture.switcher.isVisible)
        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        XCTAssertEqual(tiles(in: try XCTUnwrap(panel.contentView)).map(\.handle.id), fixture.tokens)

        fixture.switcher.handle(.cycleScope)

        XCTAssertTrue(fixture.switcher.isVisible)
        XCTAssertEqual(
            Set(tiles(in: try XCTUnwrap(panel.contentView)).map(\.handle.id)),
            Set(fixture.tokens + [otherToken])
        )
        XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, fixture.tokens[0])
    }

    func testVisibleWorkspacesScopeListsTheWorkspaceShownOnEachMonitor() throws {
        let fixture = try makePresentationFixture(windowCount: 2, monitorCount: 2)
        defer {
            fixture.switcher.shutdown()
            fixture.driver.finish()
            fixture.controller.layoutRefreshController.resetState()
            fixture.controller.surfaceReconciler.cleanup()
        }
        let manager = fixture.controller.workspaceManager
        let shownId = try showWorkspaceOnSecondMonitor(fixture)
        let hiddenId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "3", layoutType: .niri, controller: fixture.controller
        ))
        let shownToken = WindowToken(pid: 81_002, windowId: 81_201)
        let hiddenToken = WindowToken(pid: 81_003, windowId: 81_301)
        _ = WindowAdmissionTestSupport.track(shownToken, in: shownId, controller: fixture.controller)
        _ = WindowAdmissionTestSupport.track(hiddenToken, in: hiddenId, controller: fixture.controller)
        XCTAssertFalse(manager.visibleWorkspaceIds().contains(hiddenId))

        fixture.switcher.handle(.begin(reverse: false, scope: .visibleWorkspaces))

        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        let cards = tiles(in: try XCTUnwrap(panel.contentView))
        XCTAssertEqual(cards.map(\.handle.id), fixture.tokens + [shownToken])
        XCTAssertEqual(cards.map(\.item.workspace.name), ["1", "1", "Right"])
        XCTAssertEqual(Set(cards.map(\.item.workspace.index)).count, 2)
    }

    func testScopeCycleOffersVisibleWorkspacesOnlyWhenAnotherWorkspaceIsShown() throws {
        for monitorCount in [1, 2] {
            let fixture = try makePresentationFixture(windowCount: 1, monitorCount: monitorCount)
            defer {
                fixture.switcher.shutdown()
                fixture.driver.finish()
                fixture.controller.layoutRefreshController.resetState()
                fixture.controller.surfaceReconciler.cleanup()
            }
            if monitorCount == 2 { _ = try showWorkspaceOnSecondMonitor(fixture) }
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))

            let scopes = (0 ..< 3).map { _ in
                fixture.switcher.handle(.cycleScope)
                return fixture.controller.settings.windowSwitcher.scope
            }

            XCTAssertEqual(
                scopes,
                monitorCount == 2
                    ? [.visibleWorkspaces, .allWorkspaces, .activeWorkspace]
                    : [.allWorkspaces, .activeWorkspace, .allWorkspaces],
                "monitors: \(monitorCount)"
            )
        }
    }

    func testVisibleWorkspacesIsOfferedOnlyWhereItAddsToTheActiveWorkspace() throws {
        for opensOnUnassignedMonitor in [true, false] {
            let fixture = try makePresentationFixture(windowCount: 1, monitorCount: 2)
            defer { fixture.close() }

            let controller = fixture.controller
            let manager = controller.workspaceManager
            let primary = fixture.monitors[0]
            let secondary = fixture.monitors[1]
            controller.settings.workspaces.configurations = [
                WorkspaceConfiguration(name: "1", monitorAssignment: .main, layoutType: .niri),
                WorkspaceConfiguration(name: "2", monitorAssignment: .main, layoutType: .niri)
            ]
            manager.applySettings()
            let shownId = try XCTUnwrap(manager.workspaceId(for: "1", createIfMissing: false))
            let hiddenId = try XCTUnwrap(manager.workspaceId(for: "2", createIfMissing: false))
            let hiddenToken = WindowToken(pid: 81_002, windowId: 81_201)
            _ = WindowAdmissionTestSupport.track(hiddenToken, in: hiddenId, controller: controller)

            XCTAssertEqual(manager.visibleWorkspaceId(on: primary.id), shownId)
            XCTAssertNil(manager.visibleWorkspaceId(on: secondary.id))
            XCTAssertEqual(manager.visibleWorkspaceIds(), [shownId])
            if opensOnUnassignedMonitor {
                controller.mouseWarpHandler.notePointerEdgeCrossing(to: secondary.id)
                XCTAssertEqual(controller.monitorForInteraction()?.id, secondary.id)
                XCTAssertNil(controller.activeWorkspace())
            } else {
                XCTAssertEqual(controller.monitorForInteraction()?.id, primary.id)
                XCTAssertEqual(controller.activeWorkspace()?.id, shownId)
            }

            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            XCTAssertEqual(try fixture.cardTokens(), opensOnUnassignedMonitor ? [] : fixture.tokens)
            fixture.switcher.handle(.cycleScope)
            XCTAssertEqual(
                controller.settings.windowSwitcher.scope,
                opensOnUnassignedMonitor ? .visibleWorkspaces : .allWorkspaces
            )
            XCTAssertEqual(
                try fixture.cardTokens(),
                opensOnUnassignedMonitor ? fixture.tokens : fixture.tokens + [hiddenToken]
            )
        }
    }

    func testRememberedVisibleScopeOnOneMonitorOpensThenMovesToAllWorkspaces() throws {
        let fixture = try makePresentationFixture(windowCount: 1)
        defer {
            fixture.switcher.shutdown()
            fixture.driver.finish()
            fixture.controller.layoutRefreshController.resetState()
            fixture.controller.surfaceReconciler.cleanup()
        }
        fixture.controller.settings.windowSwitcher.scope = .visibleWorkspaces

        fixture.switcher.handle(.begin(reverse: false))

        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        XCTAssertTrue(buttonTitles(in: try XCTUnwrap(panel.contentView)).contains("What’s on Screen"))

        fixture.switcher.handle(.cycleScope)

        XCTAssertEqual(fixture.controller.settings.windowSwitcher.scope, .allWorkspaces)
        XCTAssertTrue(buttonTitles(in: try XCTUnwrap(panel.contentView)).contains("All Workspaces"))
    }

    func testHiddenSwitcherRefreshDoesNotPinRetainedPreviews() async throws {
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowSwitcherControllerTests",
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        controller.settings.windowSwitcher.enabled = true
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        let token = controller.workspaceManager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(81_001), windowId: 81_002),
            pid: 81_001,
            windowId: 81_002,
            to: workspaceId
        )
        let handle = try XCTUnwrap(controller.workspaceManager.handle(for: token))
        let driver = OverviewPreviewTestDriver()
        let capture = driver.makeCapture(consumer: .windowSwitcher)
        let switcher = WindowSwitcherController(controller: controller, previewCapture: capture, marker: .unseen())
        defer {
            capture.clear()
            driver.finish()
        }

        capture.reconcile(represented: [handle], visible: [
            OverviewPreviewRequest(handle: handle, pixelWidth: 80, pixelHeight: 60)
        ])
        try await driver.waitForStarts(1)
        driver.completeAllStarts()
        let frame = try makeOverviewPreviewFrame()
        let published = expectation(description: "frame published")
        capture.onPreview = { _, preview in if preview === frame { published.fulfill() } }
        driver.streams[0].output.offer(frame)
        guard await XCTWaiter.fulfillment(of: [published], timeout: failureBound) == .completed else {
            XCTFail("Expected preview publication")
            throw OverviewPreviewTestWaitError.publication
        }
        switcher.dismiss()
        XCTAssertFalse(capture.isPresenting)
        XCTAssertTrue(capture.preview(for: handle) === frame)

        switcher.refreshWindows()
        XCTAssertFalse(capture.isPresenting)
        driver.coordinator.releaseCaches(reason: .memoryPressure)
        XCTAssertEqual(capture.cachedByteCount, 0)
        XCTAssertNil(capture.preview(for: handle))
    }

    func testItOpensWithNamesBeforeAnyPictureArrives() async throws {
        let fixture = try makePresentationFixture(windowCount: 3, hasCaptureAccess: true)
        defer { fixture.close() }

        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))

        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(try fixture.cardTokens(), fixture.tokens)
        XCTAssertTrue(panel.tiles.allSatisfy { !$0.hasPreview && !$0.name.text.isEmpty })
        try await fixture.driver.waitForStarts(1)
        fixture.driver.completeAllStarts()
        let arrived = expectation(description: "The first picture shows")
        let first = try XCTUnwrap(fixture.driver.streams.first)
        let tile = try XCTUnwrap(panel.tiles.first { $0.handle === first.request.handle })
        let show = fixture.capture.onPreview
        fixture.capture.onPreview = { handle, frame in
            show(handle, frame)
            if frame != nil { arrived.fulfill() }
        }
        first.output.offer(try makeOverviewPreviewFrame())
        await fulfillment(of: [arrived], timeout: failureBound)
        XCTAssertTrue(tile.hasPreview)
    }

    func testANewIdBehindTheSameWindowDropsTheOldPictureAndKeepsTheChoice() throws {
        let fixture = try makePresentationFixture(windowCount: 2, hasCaptureAccess: true)
        defer { fixture.close() }
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        let old = fixture.tokens[1]
        let handle = try XCTUnwrap(fixture.controller.workspaceManager.handle(for: old))
        fixture.capture.onPreview(handle, try makeOverviewPreviewFrame())
        XCTAssertTrue(try XCTUnwrap(panel.tile(for: old)).hasPreview)
        let new = WindowToken(pid: old.pid, windowId: old.windowId + 500)

        XCTAssertNotNil(fixture.controller.workspaceManager.rekeyWindow(
            from: old, to: new, newAXRef: WindowAdmissionTestSupport.axRef(for: new)
        ))
        fixture.switcher.refreshWindows()

        let tile = try XCTUnwrap(panel.tile(for: new))
        XCTAssertFalse(tile.hasPreview)
        XCTAssertEqual(try fixture.selectedTokens(), [new])
    }

    func testClosingACardWhoseWindowLeftTheListClosesNothing() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller
        let other = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        let moved = fixture.tokens[1]
        let card = try XCTUnwrap(panel.tile(for: moved))
        controller.workspaceManager.setWorkspace(for: moved, to: other)

        card.onClose()

        XCTAssertTrue(fixture.closing.requested.isEmpty)
        XCTAssertEqual(try fixture.cardTokens(), [fixture.tokens[0]])
        XCTAssertTrue(fixture.switcher.isVisible)
        panel.tiles[0].onClose()
        XCTAssertEqual(fixture.closing.requested, [fixture.tokens[0]])
    }

    func testTheRingShowsOnlyAWindowThatIsOnScreen() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller
        let hiddenWorkspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        let elsewhere = WindowToken(pid: 81_002, windowId: 81_201)
        _ = WindowAdmissionTestSupport.track(elsewhere, in: hiddenWorkspace, controller: controller)
        let place = onDisplay(x: 600, y: 20, width: 500, height: 700)
        controller.borderLiveBoundsProviderForTesting = { $0 == fixture.tokens[1].windowId ? place : nil }

        fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))

        XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
        XCTAssertEqual(fixture.marker.ring.shown?.token, fixture.tokens[1])
        XCTAssertEqual(fixture.marker.ring.shown?.frame, place)
        fixture.switcher.handle(.cycle(reverse: false))
        XCTAssertEqual(try fixture.selectedTokens(), [elsewhere])
        XCTAssertNil(fixture.marker.ring.shown)
        fixture.switcher.handle(.cycle(reverse: true))
        XCTAssertEqual(fixture.marker.ring.shown?.token, fixture.tokens[1])
        fixture.switcher.handle(.cancel)
        XCTAssertNil(fixture.marker.ring.shown)
    }

    func testTheListOfNamesShowsNoRing() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        fixture.controller.borderLiveBoundsProviderForTesting = { _ in
            onDisplay(x: 600, y: 20, width: 500, height: 700)
        }
        fixture.controller.settings.windowSwitcher.look = .name

        fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))

        XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
        XCTAssertNil(fixture.marker.ring.shown)
        fixture.controller.settings.windowSwitcher.look = .picture
        fixture.switcher.refreshWindows()
        XCTAssertNil(fixture.marker.ring.shown, "An open switcher keeps its look")
        fixture.switcher.handle(.cancel)
        fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))
        XCTAssertEqual(fixture.marker.ring.shown?.token, fixture.tokens[1])
    }

    func testTheChosenWindowLightsUpWhereItIsAndOneElsewhereAppearsInTheMiddle() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        controller.settings.windowSwitcher.look = .place
        let hiddenWorkspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        let elsewhere = WindowToken(pid: 81_002, windowId: 81_201)
        _ = WindowAdmissionTestSupport.track(elsewhere, in: hiddenWorkspace, controller: controller)
        let place = onDisplay(x: 600, y: 200, width: 500, height: 500)
        controller.borderLiveBoundsProviderForTesting = { $0 == fixture.tokens[1].windowId ? place : nil }

        fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))

        XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
        XCTAssertEqual(spotlight.stage?.lit, place)
        XCTAssertEqual(spotlight.stage?.isPicture, false)
        XCTAssertNil(fixture.marker.ring.shown)
        fixture.switcher.handle(.cycle(reverse: false))
        XCTAssertEqual(try fixture.selectedTokens(), [elsewhere])
        XCTAssertEqual(spotlight.target?.item.handle.id, elsewhere)
        XCTAssertEqual(spotlight.stage?.isPicture, true)
        fixture.switcher.handle(.cancel)
        XCTAssertNil(spotlight.target)
        XCTAssertNil(spotlight.stage)
    }

    func testByPlaceTakesPicturesOfTheChosenAndTheNextHiddenWindowOnly() async throws {
        let fixture = try makePresentationFixture(windowCount: 2, hasCaptureAccess: true)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        controller.settings.windowSwitcher.look = .place
        let hiddenWorkspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        let hidden = (1 ... 4).map { WindowToken(pid: 81_002, windowId: 81_200 + $0) }
        for token in hidden {
            _ = WindowAdmissionTestSupport.track(token, in: hiddenWorkspace, controller: controller)
        }
        controller.borderLiveBoundsProviderForTesting = { id in
            fixture.tokens.contains { $0.windowId == id } ? onDisplay(x: 600, y: 200, width: 500, height: 500) : nil
        }

        fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))
        XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
        try await fixture.driver.waitForStarts(1)
        XCTAssertEqual(fixture.driver.streams.map(\.request.handle.id), [hidden[0]])

        fixture.switcher.handle(.cycle(reverse: false))
        XCTAssertEqual(try fixture.selectedTokens(), [hidden[0]])
        try await fixture.driver.waitForStarts(2)
        XCTAssertEqual(fixture.driver.streams.map(\.request.handle.id), [hidden[0], hidden[1]])
        let size = try XCTUnwrap(spotlight.pictureSize(for: nil))
        let scale = CGFloat(fixture.driver.streams[0].request.pixelWidth) / size.width
        XCTAssertEqual(fixture.driver.streams[0].request.pixelHeight, Int(size.height * scale))
        XCTAssertGreaterThanOrEqual(scale, 1)

        for step in 1 ..< hidden.count {
            fixture.driver.completeAllStarts()
            let arrived = expectation(description: "Picture \(step)")
            arrived.expectedFulfillmentCount = 1
            let show = fixture.capture.onPreview
            fixture.capture.onPreview = { handle, frame in
                show(handle, frame)
                if frame != nil, handle.id == hidden[step - 1] { arrived.fulfill() }
            }
            let stream = try XCTUnwrap(fixture.driver.streams.first { $0.request.handle.id == hidden[step - 1] })
            stream.output.offer(try makeOverviewPreviewFrame())
            await fulfillment(of: [arrived], timeout: failureBound)
            fixture.capture.onPreview = show
            fixture.switcher.handle(.cycle(reverse: false))
        }
        XCTAssertEqual(try fixture.selectedTokens(), [hidden[hidden.count - 1]])
        let kept = hidden.filter { token in
            controller.workspaceManager.handle(for: token).flatMap { fixture.capture.preview(for: $0) } != nil
        }
        XCTAssertEqual(kept, [hidden[hidden.count - 2]], "Only the neighbors of the chosen window keep a picture")
    }

    func testPicturesGoWhenScreenRecordingIsWithdrawnAndLateOnesStayOut() async throws {
        for look in [WindowSwitcherLook.picture, .place] {
            let fixture = try makePresentationFixture(windowCount: 2, hasCaptureAccess: true)
            defer { fixture.close() }
            fixture.controller.settings.windowSwitcher.look = look
            fixture.controller.borderLiveBoundsProviderForTesting = { _ in nil }
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            let panel = try XCTUnwrap(fixture.registry.visibleWindows().compactMap { $0 as? WindowSwitcherPanel }.first)
            let chosen = try XCTUnwrap(panel.tile(for: fixture.tokens[1]))
            let showsPicture = {
                look == .place ? fixture.server.shades.contains(where: \.showsPicture) : chosen.hasPreview
            }
            try await fixture.driver.waitForStarts(1)
            XCTAssertFalse(showsPicture())
            fixture.capture.onPreview(chosen.handle, try makeOverviewPreviewFrame())
            XCTAssertTrue(showsPicture())

            fixture.server.allowsCapture = false
            fixture.capture.onReadinessChange()
            XCTAssertFalse(showsPicture())
            fixture.capture.onPreview(chosen.handle, try makeOverviewPreviewFrame())
            XCTAssertFalse(showsPicture())
        }
    }

    func testByPlaceFetchesNothingWhileEveryWindowIsOnScreen() async throws {
        let fixture = try makePresentationFixture(windowCount: 3, hasCaptureAccess: true)
        defer { fixture.close() }
        let controller = fixture.controller
        controller.settings.windowSwitcher.look = .place
        let place = onDisplay(x: 600, y: 200, width: 500, height: 500)
        controller.borderLiveBoundsProviderForTesting = { _ in place }
        let handle = try XCTUnwrap(controller.workspaceManager.handle(for: fixture.tokens[1]))
        let overview = fixture.driver.makeCapture()
        defer { overview.releaseCache(reason: .shutdown) }
        let arrived = expectation(description: "Overview has a picture")
        overview.onPreview = { _, frame in if frame != nil { arrived.fulfill() } }
        overview.reconcile(
            represented: [handle],
            visible: [OverviewPreviewRequest(handle: handle, pixelWidth: 10, pixelHeight: 10)]
        )
        try await fixture.driver.waitForStarts(1)
        fixture.driver.completeAllStarts()
        fixture.driver.streams[0].output.offer(try makeOverviewPreviewFrame())
        await fulfillment(of: [arrived], timeout: failureBound)

        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
        for _ in fixture.tokens { fixture.switcher.handle(.cycle(reverse: false)) }

        XCTAssertEqual(fixture.driver.streams.count, 1)
        XCTAssertEqual(fixture.capture.cachedByteCount, 0)
        overview.clear()
    }

    func testAWindowScrolledOutOfViewAppearsInTheMiddleInItsOwnShape() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller, display = fixture.monitors[0].frame
        let size = CGSize(width: 580, height: 760), pixel: CGFloat = 1
        for (visible, isLit) in [(size.width, true), (size.width * 0.6, true), (size.width * 0.4, false), (1, false)] {
            let place = CGRect(origin: CGPoint(x: display.maxX - visible, y: display.minY + 20), size: size)
            controller.borderLiveBoundsProviderForTesting = { _ in place }
            controller.settings.windowSwitcher.look = .place
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            let stage = try XCTUnwrap(fixture.marker.spotlight.stage)
            XCTAssertEqual(stage.isPicture, !isLit)
            if isLit {
                XCTAssertEqual(stage.lit, place)
            } else {
                XCTAssertTrue(display.contains(stage.lit))
                XCTAssertEqual(stage.lit.width, stage.lit.height * size.width / size.height, accuracy: pixel)
            }
            fixture.switcher.handle(.cancel)

            controller.settings.windowSwitcher.look = .picture
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            XCTAssertEqual(fixture.marker.ring.shown?.frame, isLit ? place : nil)
            fixture.switcher.handle(.cancel)
        }
    }

    func testByPlaceFollowsAWindowOutOfViewAndBackWithoutAskingMacOS() async throws {
        let fixture = try makePresentationFixture(windowCount: 2, hasCaptureAccess: true)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        let chosen = fixture.tokens[1], display = fixture.monitors[0].frame
        let place = onDisplay(x: 600, y: 20, width: 500, height: 700)
        let outside = place.offsetBy(dx: display.maxX - place.minX - 1, dy: 0)
        controller.settings.windowSwitcher.look = .place
        for token in fixture.tokens { controller.axManager.confirmFrameWrite(for: token.windowId, frame: place) }
        var questions = 0, now = place
        controller.borderLiveBoundsProviderForTesting = { _ in
            questions += 1
            return now
        }
        let move = { (frame: CGRect) in
            now = frame
            controller.axManager.confirmFrameWrite(for: chosen.windowId, frame: frame)
            questions = 0
            controller.surfaceReconciler.reconcileAnimationTick()
            XCTAssertEqual(questions, 0, "A tick must not ask macOS where the window is")
        }
        fixture.server.ranks = [UInt32(chosen.windowId): 0]
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        XCTAssertEqual(spotlight.stage?.lit, place)
        XCTAssertTrue(fixture.driver.streams.isEmpty)

        move(outside)
        XCTAssertEqual(spotlight.stage?.isPicture, true)
        try await fixture.driver.waitForStarts(1)
        XCTAssertEqual(fixture.driver.streams.first?.request.handle.id, chosen)

        move(place)
        XCTAssertEqual(spotlight.stage?.lit, place)
    }

    func testMovingOverAnotherWindowAsksForTheOrderOnlyOnceItSettles() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        let chosen = fixture.tokens[1], other = fixture.tokens[0]
        let left = onDisplay(x: 20, y: 200, width: 500, height: 500)
        var now = onDisplay(x: 600, y: 200, width: 500, height: 500)
        controller.settings.windowSwitcher.look = .place
        controller.borderLiveBoundsProviderForTesting = { $0 == chosen.windowId ? now : left }
        controller.axManager.confirmFrameWrite(for: other.windowId, frame: left)
        controller.axManager.confirmFrameWrite(for: chosen.windowId, frame: now)
        fixture.server.ranks = [UInt32(other.windowId): 0, UInt32(chosen.windowId): 1]
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        XCTAssertEqual(spotlight.stage?.lit, now)
        XCTAssertEqual(fixture.server.rankQuestions, 0)

        now = left
        controller.axManager.confirmFrameWrite(for: chosen.windowId, frame: now)
        controller.surfaceReconciler.reconcileAnimationTick()
        XCTAssertEqual(spotlight.stage?.lit, now)
        XCTAssertEqual(fixture.server.rankQuestions, 0)
        controller.surfaceReconciler.reconcileNow()
        XCTAssertEqual(spotlight.stage?.isPicture, true)
        XCTAssertEqual(fixture.server.rankQuestions, 1)
    }

    func testTheNextWindowIsMeasuredOnlyWhenItsPictureMayBeTaken() throws {
        for hasCaptureAccess in [true, false] {
            let fixture = try makePresentationFixture(windowCount: 2, hasCaptureAccess: hasCaptureAccess)
            defer { fixture.close() }
            let controller = fixture.controller
            controller.settings.windowSwitcher.look = .place
            let hiddenWorkspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
                named: "2", layoutType: .niri, controller: controller
            ))
            let next = WindowToken(pid: 81_002, windowId: 81_201)
            _ = WindowAdmissionTestSupport.track(next, in: hiddenWorkspace, controller: controller)
            let place = onDisplay(x: 600, y: 20, width: 500, height: 700)
            var asked: Set<Int> = []
            controller.borderLiveBoundsProviderForTesting = {
                asked.insert($0)
                return place
            }
            fixture.switcher.handle(.begin(reverse: false, scope: .allWorkspaces))
            XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
            XCTAssertEqual(asked.contains(next.windowId), hasCaptureAccess)
        }
    }

    func testAWindowWiderThanItsDisplayLightsUpWhileItFillsIt() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let display = fixture.monitors[0].frame
        let place = display.insetBy(dx: -display.width, dy: 0)
        fixture.controller.borderLiveBoundsProviderForTesting = { _ in place }
        fixture.controller.settings.windowSwitcher.look = .place
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        XCTAssertEqual(fixture.marker.spotlight.stage?.lit, place)
    }

    func testAWindowMostlyBehindAFloatingOneAppearsInTheMiddle() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        controller.settings.windowSwitcher.look = .place
        let place = onDisplay(x: 600, y: 200, width: 500, height: 500)
        controller.borderLiveBoundsProviderForTesting = { $0 == fixture.tokens[1].windowId ? place : nil }
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: false))
        let floating = WindowToken(pid: 81_003, windowId: 81_301)
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
            to: workspaceId, mode: .floating
        )
        let front = UInt32(floating.windowId), chosen = UInt32(fixture.tokens[1].windowId)
        for (frame, ranks, isPicture) in [
            (place, [front: 0, chosen: 1], true), (place, [chosen: 0, front: 1], false),
            (place.offsetBy(dx: place.width * 0.6, dy: 0), [front: 0, chosen: 1], false)
        ] {
            controller.workspaceManager.updateFloatingGeometry(frame: frame, for: floating)
            fixture.server.ranks = ranks
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            XCTAssertEqual(try fixture.selectedTokens(), [fixture.tokens[1]])
            XCTAssertEqual(spotlight.stage?.isPicture, isPicture)
            fixture.switcher.handle(.cancel)
        }
    }

    func testAFloatingWindowBehindTiledOnesAppearsInTheMiddle() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller, spotlight = fixture.marker.spotlight
        controller.settings.windowSwitcher.look = .place
        let place = onDisplay(x: 400, y: 200, width: 500, height: 500)
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: false))
        let floating = WindowToken(pid: 81_003, windowId: 81_301)
        _ = controller.workspaceManager.addWindow(
            WindowAdmissionTestSupport.axRef(for: floating), pid: floating.pid, windowId: floating.windowId,
            to: workspaceId, mode: .floating
        )
        controller.workspaceManager.updateFloatingGeometry(frame: place, for: floating)
        controller.borderLiveBoundsProviderForTesting = { $0 == floating.windowId ? place : nil }
        let share = place.width * 0.4
        let sides = [place.offsetBy(dx: share - place.width, dy: 0), place.offsetBy(dx: place.width - share, dy: 0)]
        for (token, side) in zip(fixture.tokens, sides) {
            controller.axManager.confirmFrameWrite(for: token.windowId, frame: side)
        }
        let left = UInt32(fixture.tokens[0].windowId), right = UInt32(fixture.tokens[1].windowId)
        let chosen = UInt32(floating.windowId)
        for (ranks, isPicture) in [
            ([left: 0, right: 1, chosen: 2], true), ([left: 0, chosen: 1, right: 2], false),
            ([chosen: 0, left: 1, right: 2], false)
        ] {
            fixture.server.ranks = ranks
            fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
            while try fixture.selectedTokens() != [floating] { fixture.switcher.handle(.cycle(reverse: false)) }
            XCTAssertEqual(spotlight.stage?.isPicture, isPicture)
            fixture.switcher.handle(.cancel)
        }
    }

    func testTheRingFollowsItsWindowAndGoesWithItsWorkspaceWhileTheSwitcherIsOpen() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller
        _ = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        var place = onDisplay(x: 600, y: 20, width: 500, height: 700)
        var questions = 0
        controller.borderLiveBoundsProviderForTesting = { _ in
            questions += 1
            return place
        }
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        XCTAssertEqual(fixture.marker.ring.shown?.frame, place)
        questions = 0
        controller.surfaceReconciler.reconcileAnimationTick()
        XCTAssertEqual(fixture.marker.ring.shown?.frame, place)
        XCTAssertEqual(questions, 0, "A tick must not ask macOS where the window is")

        place.origin.x -= 300
        controller.surfaceReconciler.reconcileNow()
        XCTAssertEqual(fixture.marker.ring.shown?.frame, place)
        _ = controller.workspaceManager.focusWorkspace(named: "2")
        controller.surfaceReconciler.reconcileNow()
        XCTAssertTrue(fixture.switcher.isVisible)
        XCTAssertNil(fixture.marker.ring.shown)

        fixture.switcher.handle(.cancel)
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.surfaceReconciler.reconcileNow()
        XCTAssertNil(fixture.marker.ring.shown)
        XCTAssertNil(controller.surfaceReconciler.onPlacesChanged)
    }

    func testAWindowThatClosesLeavesTheOpenSwitcherAndCannotBeChosen() throws {
        let fixture = try makePresentationFixture(windowCount: 3)
        defer { fixture.close() }
        fixture.switcher.handle(.begin(reverse: false, scope: .activeWorkspace))
        let panel = try XCTUnwrap(fixture.registry.visibleWindows().first as? WindowSwitcherPanel)
        let gone = fixture.tokens[2]
        let card = try XCTUnwrap(panel.tile(for: gone))

        _ = fixture.controller.workspaceManager.removeWindow(pid: gone.pid, windowId: gone.windowId)

        XCTAssertEqual(try fixture.cardTokens(), Array(fixture.tokens.prefix(2)))
        card.onSelect()
        XCTAssertTrue(fixture.switcher.isVisible)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[0])
    }

    func testDisablingSwitcherReleasesItsController() {
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowSwitcherControllerTests",
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        controller.settings.windowSwitcher.enabled = true
        _ = controller.windowSwitcherController
        XCTAssertNotNil(controller.windowSwitcherControllerStorage)
        controller.settings.windowSwitcher.enabled = false
        controller.updateWindowSwitcherSettings()
        XCTAssertNil(controller.windowSwitcherControllerStorage)
    }

    func testQueuedBeginAfterDisableDoesNotRecreateController() async {
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowSwitcherControllerTests",
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        controller.settings.windowSwitcher.enabled = true
        controller.hotkeys.onWindowSwitcherAction?(.begin(reverse: false), 1)
        controller.settings.windowSwitcher.enabled = false
        controller.updateWindowSwitcherSettings()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertNil(controller.windowSwitcherControllerStorage)
    }

    func testCommandWithoutHeldModifierSwitchesOnceWithShortcutsAndHotkeysOff() async throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        fixture.controller.hotkeysEnabled = false
        fixture.controller.settings.windowSwitcher.commandTab = .disabled
        fixture.controller.settings.windowSwitcher.optionTab = .disabled
        await fixture.enableFocusNavigation()
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .previous, scope: nil))), .executed)

        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertTrue(fixture.registry.visibleWindows().isEmpty)
        XCTAssertNil(fixture.controller.focusPolicyEngine.activeLease)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[1])
    }

    func testCommandsWhileModifierIsHeldCycleOneSessionAndReleaseCommits() async throws {
        let fixture = try makePresentationFixture(windowCount: 3)
        defer { fixture.close() }
        fixture.modifiers.flags = [.maskControl, .maskShift]
        let otherWorkspaceId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: fixture.controller
        ))
        let otherToken = WindowToken(pid: 81_001, windowId: 81_104)
        _ = WindowAdmissionTestSupport.track(otherToken, in: otherWorkspaceId, controller: fixture.controller)
        await fixture.enableFocusNavigation()
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")
        let input = { fixture.controller.hotkeys.windowSwitcherInput }

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .previous, scope: .allWorkspaces))), .executed)
        let generation = input().generation
        XCTAssertTrue(fixture.switcher.isVisible)
        let cards = try fixture.cardTokens()
        XCTAssertEqual(Set(cards), Set(fixture.tokens + [otherToken]))
        XCTAssertEqual(cards.first, fixture.tokens[0])
        XCTAssertEqual(try fixture.selectedTokens(), [cards[cards.count - 1]])

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .previous, scope: .activeWorkspace))), .executed)
        let target = cards[cards.count - 2]
        XCTAssertEqual(input().generation, generation)
        XCTAssertEqual(try fixture.cardTokens(), cards)
        XCTAssertEqual(try fixture.selectedTokens(), [target])
        XCTAssertEqual(fixture.controller.workspaceManager.nativeManagedFocusToken, fixture.tokens[0])

        let release = fixture.controller.hotkeys.windowSwitcherInput.handle(
            type: .flagsChanged, keyCode: kVK_Control, flags: [.maskShift], isRepeat: false, canBegin: false,
            source: .external
        )
        fixture.switcher.handle(try XCTUnwrap(release.action), generation: generation)

        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertFalse(input().isActive)
        await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
        XCTAssertNotEqual(target, fixture.tokens[0])
        XCTAssertEqual(fixture.focusTarget, target)
    }

    func testCommandIsIgnoredWhileTheSwitcherIsDisabled() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        fixture.controller.settings.windowSwitcher.enabled = false
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: nil))), .ignoredDisabled)

        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[0])
    }

    func testCommandSwitchesOnceWhenTheReleaseCannotBeWatched() async throws {
        for (tapAvailable, releasesWhenArmed) in [(false, false), (true, true)] {
            let fixture = try makePresentationFixture(windowCount: 2)
            defer { fixture.close() }
            fixture.modifiers.flags = [.maskAlternate]
            fixture.modifiers.tapAvailable = tapAvailable
            fixture.modifiers.releasesWhenArmed = releasesWhenArmed
            await fixture.enableFocusNavigation()
            let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")

            XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: nil))), .executed)

            let label = tapAvailable ? "released before the tap was armed" : "no tap"
            XCTAssertFalse(fixture.switcher.isVisible, label)
            XCTAssertFalse(fixture.controller.hotkeys.windowSwitcherInput.isActive, label)
            await WindowAdmissionTestSupport.drainLayoutRefreshes(fixture.controller)
            XCTAssertEqual(fixture.focusTarget, fixture.tokens[1], label)
        }
    }

    func testModifierReleaseCommitsBeforeAQueuedCommandCanAdvanceTheOldSession() async throws {
        let fixture = try makePresentationFixture(windowCount: 3)
        defer { fixture.close() }
        let controller = fixture.controller
        let hiddenWorkspace = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "2", layoutType: .niri, controller: controller
        ))
        let hiddenWindow = WindowToken(pid: 81_002, windowId: 81_201)
        _ = WindowAdmissionTestSupport.track(hiddenWindow, in: hiddenWorkspace, controller: controller)
        await fixture.enableFocusNavigation()
        controller.eventIntake.open(sink: controller.eventInterpreter)
        defer { controller.eventIntake.close() }
        fixture.modifiers.flags = .maskControl
        let router = IPCCommandRouter(controller: controller, sessionToken: "test")
        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: .activeWorkspace))), .executed)
        let committed = try XCTUnwrap(fixture.selectedTokens().first)
        let generation = controller.hotkeys.windowSwitcherInput.generation

        let release = try XCTUnwrap(CGEvent(source: nil))
        release.type = .flagsChanged
        release.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_Control))
        release.flags = []
        fixture.modifiers.flags = []
        XCTAssertFalse(controller.hotkeys.handleWindowSwitcherEvent(
            type: .flagsChanged,
            event: release,
            source: .external
        ))
        XCTAssertTrue(fixture.switcher.isVisible)

        let next = IPCCommandIntake(perform: { controller in
            XCTAssertFalse(controller.windowSwitcherController.isVisible)
            fixture.modifiers.flags = .maskAlternate
            return IPCCommandRouter(controller: controller, sessionToken: "test")
                .handle(.init(.windowSwitcher(direction: .next, scope: .allWorkspaces)))
        }, completion: { XCTAssertEqual($0, .executed) })
        XCTAssertTrue(controller.eventIntake.enqueue(.ipcCommand(next)))
        controller.eventIntake.drainNow()

        XCTAssertTrue(fixture.switcher.isVisible)
        XCTAssertNotEqual(controller.hotkeys.windowSwitcherInput.generation, generation)
        XCTAssertEqual(Set(try fixture.cardTokens()), Set(fixture.tokens + [hiddenWindow]))
        await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        XCTAssertEqual(fixture.focusTarget, committed)
    }

    func testOneShotCommandInAnEmptyWorkspaceReturnsNotFoundThroughIPC() async throws {
        let fixture = try makePresentationFixture(windowCount: 1)
        defer { fixture.close() }
        let controller = fixture.controller
        let window = fixture.tokens[0]
        _ = controller.workspaceManager.removeWindow(pid: window.pid, windowId: window.windowId)
        let focusBefore = fixture.focusTarget
        let bridge = IPCApplicationBridge(
            controller: controller, sessionToken: "test", authorizationToken: "test"
        )
        let response = await bridge.response(for: IPCRequest(
            id: "test", command: .init(.windowSwitcher(direction: .next, scope: .activeWorkspace)),
            authorizationToken: "test"
        ))

        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.code, .notFound)
        XCTAssertNotEqual(CLIRenderer.exitCode(for: response), .success)
        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertTrue(fixture.registry.visibleWindows().isEmpty)
        XCTAssertEqual(fixture.focusTarget, focusBefore)
    }

    func testOneShotCommandWithOnlyTheFocusedWindowReturnsNoChange() throws {
        let fixture = try makePresentationFixture(windowCount: 1)
        defer { fixture.close() }
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: .activeWorkspace))), .noChange)
        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[0])
    }

    func testCommandWhileLockedReturnsIgnoredDisabled() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        fixture.controller.isLockScreenActive = true
        fixture.modifiers.flags = .maskControl
        let router = IPCCommandRouter(controller: fixture.controller, sessionToken: "test")

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: nil))), .ignoredDisabled)
        XCTAssertFalse(fixture.controller.hotkeys.windowSwitcherInput.isActive)
        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[0])
    }

    func testCommandWhileTheCommandPaletteIsOpenReturnsNoChange() throws {
        let fixture = try makePresentationFixture(windowCount: 2)
        defer { fixture.close() }
        let controller = fixture.controller
        let palette = CommandPaletteFocusFixture()
        defer { palette.cleanup() }
        controller.commandPaletteController = palette.palette
        palette.palette.show(wmController: controller, mode: .windows)
        defer { palette.palette.dismiss(reason: .cancel) }
        XCTAssertTrue(palette.palette.isVisible)
        fixture.modifiers.flags = .maskAlternate
        let router = IPCCommandRouter(controller: controller, sessionToken: "test")

        XCTAssertEqual(router.handle(.init(.windowSwitcher(direction: .next, scope: nil))), .noChange)
        XCTAssertFalse(controller.hotkeys.windowSwitcherInput.isActive)
        XCTAssertFalse(fixture.switcher.isVisible)
        XCTAssertEqual(fixture.focusTarget, fixture.tokens[0])
    }

    private final class ClosingRecorder {
        var requested: [WindowToken] = []
    }

    @MainActor
    private final class WindowServerState {
        var ranks: [UInt32: Int] = [:]
        var rankQuestions = 0
        var allowsCapture: Bool
        var shades: [WindowSwitcherShade] = []

        init(allowsCapture: Bool) {
            self.allowsCapture = allowsCapture
        }
    }

    private final class ModifierState {
        var flags: CGEventFlags = []
        var tapAvailable = true
        var releasesWhenArmed = false
    }

    @MainActor
    private struct PresentationFixture {
        let controller: WMController
        let switcher: WindowSwitcherController
        let registry: OwnedWindowRegistry
        let driver: OverviewPreviewTestDriver
        let tokens: [WindowToken]
        let monitors: [Monitor]
        let modifiers: ModifierState
        let marker: WindowSwitcherMarker
        let server: WindowServerState
        let capture: OverviewThumbnailCapture
        let closing: ClosingRecorder

        var focusTarget: WindowToken? {
            controller.workspaceManager.pendingFocusedToken ?? controller.workspaceManager.nativeManagedFocusToken
        }

        func cardTokens() throws -> [WindowToken] {
            try cards().map(\.handle.id)
        }

        func selectedTokens() throws -> [WindowToken] {
            try cards().filter(\.isSelected).map(\.handle.id)
        }

        func enableFocusNavigation() async {
            controller.niriLayoutHandler.enableNiriLayout()
            await WindowAdmissionTestSupport.drainLayoutRefreshes(controller)
        }

        func close() {
            switcher.shutdown()
            driver.finish()
            controller.layoutRefreshController.resetState()
            controller.surfaceReconciler.cleanup()
        }

        private func cards() throws -> [WindowSwitcherTile] {
            let panel = try XCTUnwrap(registry.visibleWindows().compactMap { $0 as? WindowSwitcherPanel }.first)
            return Self.tiles(in: try XCTUnwrap(panel.contentView))
        }

        private static func tiles(in view: NSView) -> [WindowSwitcherTile] {
            if let tile = view as? WindowSwitcherTile { return [tile] }
            return view.subviews.flatMap { tiles(in: $0) }
        }
    }

    private func makePresentationFixture(
        windowCount: Int, monitorCount: Int = 1, hasCaptureAccess: Bool = false
    ) throws -> PresentationFixture {
        let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())
        let controller = WindowAdmissionTestSupport.controller(
            prefix: "OmniWMWindowSwitcherPresentationTests", ownedWindowRegistry: registry
        )
        controller.settings.windowSwitcher.enabled = true
        let monitors = (0 ..< monitorCount).map { index in
            let frame = onDisplay(x: CGFloat(index) * 1200, y: 0, width: 1200, height: 800)
            let displayId = CGDirectDisplayID(81_000 + index)
            return Monitor(
                id: .init(displayId: displayId), displayId: displayId,
                frame: frame, visibleFrame: frame, hasNotch: false, name: "Window Switcher Tests \(index)"
            )
        }
        let monitor = monitors[0]
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        let tokens = (1 ... windowCount).map { WindowToken(pid: 81_001, windowId: 81_100 + $0) }
        for token in tokens {
            _ = WindowAdmissionTestSupport.track(token, in: workspaceId, controller: controller)
        }
        XCTAssertTrue(controller.workspaceManager.confirmManagedFocus(
            tokens[0], in: workspaceId, onMonitor: monitor.id, activateWorkspaceOnMonitor: true
        ))
        controller.commandHandler.frontmostAppPidProvider = { tokens[0].pid }
        controller.commandHandler.frontmostFocusedWindowTokenProvider = { tokens[0] }
        let driver = OverviewPreviewTestDriver()
        let server = WindowServerState(allowsCapture: hasCaptureAccess)
        let capture = driver.makeCapture(consumer: .windowSwitcher, hasCaptureAccess: { server.allowsCapture })
        let modifiers = ModifierState()
        let marker = WindowSwitcherMarker.unseen(windowRanks: {
            server.rankQuestions += 1
            return server.ranks
        }, makeShade: { frame in
            let shade = WindowSwitcherShade(display: frame)
            server.shades.append(shade)
            return shade
        })
        let closing = ClosingRecorder()
        let switcher = WindowSwitcherController(
            controller: controller,
            previewCapture: capture,
            marker: marker,
            hasCaptureAccess: { server.allowsCapture },
            closeWindow: { _, handle in
                closing.requested.append(handle.id)
                return true
            },
            modifierFlags: { modifiers.flags },
            armExternalSession: { hotkeys, flags in
                guard modifiers.tapAvailable else { return nil }
                hotkeys.windowSwitcherInput.beginExternalSession(holding: flags)
                if modifiers.releasesWhenArmed { modifiers.flags = [] }
                return hotkeys.windowSwitcherInput.generation
            }
        )
        controller.windowSwitcherControllerStorage = switcher
        return PresentationFixture(
            controller: controller, switcher: switcher, registry: registry, driver: driver, tokens: tokens,
            monitors: monitors, modifiers: modifiers, marker: marker, server: server, capture: capture, closing: closing
        )
    }

    private func showWorkspaceOnSecondMonitor(_ fixture: PresentationFixture) throws -> WorkspaceDescriptor.ID {
        let manager = fixture.controller.workspaceManager
        let secondMonitor = try XCTUnwrap(fixture.monitors.last)
        fixture.controller.settings.workspaces.configurations.removeAll { $0.name == "6" }
        fixture.controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: "6", displayName: "Right", monitorAssignment: .secondary, layoutType: .niri)
        )
        manager.applySettings()
        let workspaceId = try XCTUnwrap(manager.workspaceId(for: "6", createIfMissing: true))
        XCTAssertEqual(manager.monitorId(for: workspaceId), secondMonitor.id)
        XCTAssertTrue(manager.setActiveWorkspace(workspaceId, on: secondMonitor.id, updateInteractionMonitor: false))
        return workspaceId
    }

    private func tiles(in view: NSView) -> [WindowSwitcherTile] {
        if let tile = view as? WindowSwitcherTile { return [tile] }
        return view.subviews.flatMap { tiles(in: $0) }
    }

    private func buttonTitles(in view: NSView) -> [String] {
        ((view as? NSButton).map { [$0.title] } ?? []) + view.subviews.flatMap { buttonTitles(in: $0) }
    }
}
