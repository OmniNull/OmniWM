// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceBarPanelPolicyTests: XCTestCase {
    private let monitor = Monitor(
        id: .init(displayId: 7),
        displayId: 7,
        frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
        hasNotch: false,
        name: "Plain"
    )

    func testExistingPanelRestoresConfiguredPolicyWhenLeavingFillMode() {
        let normal = makeResolved(notchMode: .off, windowLevel: .screensaver)
        let island = makeIsland(resolved: normal)
        defer { island.panel.close() }
        XCTAssertEqual(island.panel.level, .screenSaver)
        XCTAssertEqual(island.panel.collectionBehavior, [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary])

        island.applySettings(
            resolved: makeResolved(notchMode: .fillLeftOfNotch, windowLevel: .screensaver),
            monitor: monitor
        )
        XCTAssertEqual(island.panel.level.rawValue, NSWindow.Level.statusBar.rawValue + 1)
        XCTAssertEqual(island.panel.collectionBehavior, [.canJoinAllSpaces, .stationary])

        island.applySettings(
            resolved: makeResolved(notchMode: .off, windowLevel: .floating, position: .belowMenuBar),
            monitor: monitor
        )
        XCTAssertEqual(island.panel.level, .floating)
        XCTAssertEqual(island.panel.collectionBehavior, [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary])
    }

    func testTheBarShowsHoverTextWhileAnotherAppIsInFront() {
        let island = makeIsland(resolved: makeResolved(notchMode: .off, windowLevel: .status))
        defer { island.panel.close() }
        XCTAssertTrue(island.panel.allowsToolTipsWhenApplicationIsInactive)
    }

    func testPartialNotificationSubscriptionsRetryOnlyTheMissingEvent() throws {
        let visible = try [visibleBanner()]
        var subscriptions = NativeNotificationBannerSubscriptions()
        subscriptions.register { name in
            switch name {
            case kAXWindowCreatedNotification: .success
            case kAXUIElementDestroyedNotification: .cannotComplete
            default: .notificationUnsupported
            }
        }
        XCTAssertEqual(subscriptions.pending, [kAXUIElementDestroyedNotification])
        XCTAssertNil(subscriptions.pollInterval(after: []))
        for _ in 0 ..< 6 {
            subscriptions.register { _ in .cannotComplete }
            XCTAssertEqual(
                subscriptions.pollInterval(after: visible),
                NativeNotificationBannerSubscriptions.fallbackPollInterval
            )
        }
        var retried: [String] = []
        subscriptions.register { name in
            retried.append(name)
            return .notificationAlreadyRegistered
        }
        XCTAssertEqual(retried, [kAXUIElementDestroyedNotification])
        XCTAssertTrue(subscriptions.pending.isEmpty)
        XCTAssertNil(subscriptions.pollInterval(after: visible))
        XCTAssertNil(subscriptions.pollInterval(after: []))
    }

    func testAFailedBannerReadKeepsPollingUntilAReadSucceeds() {
        var subscriptions = NativeNotificationBannerSubscriptions()
        subscriptions.register { _ in .success }
        XCTAssertTrue(subscriptions.pending.isEmpty)
        XCTAssertEqual(
            subscriptions.pollInterval(after: nil),
            NativeNotificationBannerSubscriptions.fallbackPollInterval
        )
        XCTAssertNil(subscriptions.pollInterval(after: []))
    }

    private func visibleBanner() throws -> NativeNotificationBanner {
        let host = CGRect(x: 0, y: 0, width: 800, height: 600)
        return try XCTUnwrap(NativeNotificationBanner(
            axFrame: CGRect(x: host.midX, y: host.minY, width: host.width / 2, height: host.height / 10),
            hostFrame: host,
            level: 23
        ))
    }

    func testAnUnreachableNotificationAgentCannotConfirmBannerDismissal() {
        let absent = AXUIElementCreateApplication(Int32.max)
        XCTAssertThrowsError(try NativeNotificationBanner.windows(of: absent))
    }

    func testPanelYieldsWhenTheBannerEntersItsDisplayBand() throws {
        let popup = makeResolved(notchMode: .off, windowLevel: .popup)
        let island = makeIsland(resolved: popup)
        defer { island.panel.close() }
        let bar = CGRect(x: 20, y: 500, width: 800, height: 60)
        let move: (WorkspaceBarPanel, NSRect) -> Void = { $0.setFrame($1, display: false) }
        island.applyFrame(bar, using: move)
        let frame = ScreenCoordinateSpace.toWindowServer(rect: island.panel.frame)
        let host = frame.insetBy(dx: -40, dy: -100)
        let banner = try XCTUnwrap(NativeNotificationBanner(
            axFrame: CGRect(x: host.maxX + 20, y: frame.maxY - 8, width: 344, height: 58),
            hostFrame: host,
            level: 23
        ))

        island.applyNotificationBanners([banner])
        XCTAssertEqual(island.panel.level.rawValue, banner.level - 1)
        island.applySettings(resolved: popup, monitor: monitor)
        XCTAssertEqual(island.panel.level.rawValue, banner.level - 1)
        island.applyFrame(bar.offsetBy(dx: -1_000, dy: 0), using: move)
        XCTAssertEqual(island.panel.level, .popUpMenu)
        island.applyFrame(bar.offsetBy(dx: 0, dy: -140), using: move)
        XCTAssertEqual(island.panel.level, .popUpMenu)
        island.applyFrame(bar, using: move)
        XCTAssertEqual(island.panel.level.rawValue, banner.level - 1)
        island.applySettings(
            resolved: makeResolved(notchMode: .off, windowLevel: .floating, position: .belowMenuBar),
            monitor: monitor
        )
        XCTAssertEqual(island.panel.level, .floating)
        island.applySettings(resolved: popup, monitor: monitor)
        island.applyNotificationBanners([])
        XCTAssertEqual(island.panel.level, .popUpMenu)
    }

    private func makeIsland(resolved: ResolvedBarSettings) -> WorkspaceBarIslandPanel {
        let snapshot = WorkspaceBarSnapshot(
            projection: WorkspaceBarProjection(items: [], scratchpads: []),
            backgroundOpacity: 0.6,
            barHeight: 24
        )
        return WorkspaceBarIslandPanel(
            panel: WorkspaceBarPanel.defaultPanel(),
            rootView: WorkspaceBarView(
                model: WorkspaceBarModel(snapshot: snapshot),
                motionPolicy: MotionPolicy(animationsEnabled: false)
            ),
            resolved: resolved,
            monitor: monitor,
            appearance: nil
        )
    }

    private func makeResolved(
        notchMode: WorkspaceBarNotchMode,
        windowLevel: WorkspaceBarWindowLevel,
        position: WorkspaceBarPosition = .overlappingMenuBar
    ) -> ResolvedBarSettings {
        ResolvedBarSettings(
            enabled: true,
            showLabels: true,
            showFloatingWindows: false,
            deduplicateAppIcons: false,
            hideEmptyWorkspaces: false,
            excludedBundleIDs: [],
            reserveLayoutSpace: false,
            notchMode: notchMode,
            notchActiveZoneWidth: 180,
            systemStatsButton: false,
            position: position,
            windowLevel: windowLevel,
            height: 24,
            backgroundOpacity: 0.6,
            inactiveIconOpacity: nil,
            transparentBackground: false,
            solidBlackBackground: false,
            showItemBackgrounds: true,
            showAccentHighlights: true,
            xOffset: 0,
            yOffset: 0,
            accentColor: nil,
            textColor: nil
        )
    }
}
