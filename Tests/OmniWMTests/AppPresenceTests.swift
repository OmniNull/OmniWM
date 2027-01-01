// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class AppPresenceTests: XCTestCase {
    private var policies: [NSApplication.ActivationPolicy] = []

    private func makePresenter(_ presence: AppPresence) -> HostedWindowPresenter {
        HostedWindowPresenter(
            ownedWindowRegistry: OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator()), presence: presence
        ) { _ in }
    }

    private func open(_ presenter: HostedWindowPresenter, onWillClose: @escaping @MainActor () -> Void = {}) {
        presenter.present(
            title: "Test", styleMask: [.titled, .closable], contentSize: CGSize(width: 100, height: 100),
            minSize: .zero, onWillClose: onWillClose
        ) { EmptyView() }
    }

    func testOmniWMIsANormalAppWhileOneOfItsWindowsIsOpen() {
        let presence = AppPresence { self.policies.append($0) }
        let settings = makePresenter(presence), sponsors = makePresenter(presence)
        presence.launched()
        XCTAssertEqual(policies, [.accessory])
        open(settings)
        open(settings)
        open(sponsors)
        XCTAssertEqual(policies, [.accessory, .regular])
        settings.close()
        XCTAssertEqual(policies, [.accessory, .regular])
        sponsors.close()
        XCTAssertEqual(policies, [.accessory, .regular, .accessory])
    }

    func testAWindowThatFollowsAnotherLeavesNoGap() {
        let presence = AppPresence { self.policies.append($0) }
        let greeting = makePresenter(presence), setup = makePresenter(presence)
        presence.launched()
        open(greeting) { self.open(setup) }
        greeting.close()
        XCTAssertEqual(policies, [.accessory, .regular])
        setup.close()
        XCTAssertEqual(policies, [.accessory, .regular, .accessory])
    }

    func testHidingTakesOnlyTheWindowsOnScreenAndOpeningBringsThemBack() {
        let presence = AppPresence { self.policies.append($0) }
        var changes: [Bool] = []
        presence.hiddenChanged = { _, isHidden in changes.append(isHidden) }
        let screens = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }
        let windows = (0 ..< 2).map { _ in
            NSWindow(
                contentRect: CGRect(x: screens.minX - 1, y: screens.minY - 1, width: 1, height: 1),
                styleMask: .borderless, backing: .buffered, defer: false
            )
        }
        let settings = windows[0], practice = windows[1]
        for window in windows { window.isReleasedWhenClosed = false }
        presence.launched()
        presence.hide()
        presence.opened(settings)
        presence.opened(practice)
        presence.hide()
        XCTAssertEqual(policies, [.accessory, .regular])
        settings.orderFront(nil)
        presence.hide()
        XCTAssertFalse(settings.isVisible)
        XCTAssertEqual(policies, [.accessory, .regular, .accessory])
        presence.restore(practice)
        XCTAssertEqual(changes, [true])
        XCTAssertEqual(policies, [.accessory, .regular, .accessory])
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: settings)
        XCTAssertEqual(policies, [.accessory, .regular, .accessory])
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: practice)
        XCTAssertEqual(policies, [.accessory, .regular, .accessory, .regular])
        presence.restore(settings)
        XCTAssertEqual(changes, [true, false])
        XCTAssertEqual(policies, [.accessory, .regular, .accessory, .regular])
        windows.forEach(presence.closed)
        XCTAssertEqual(policies.last, .accessory)
        XCTAssertFalse(presence.comeForward())
    }

    func testWindowsOpenedBeforeTheLaunchCountFromTheLaunchOn() {
        let presence = AppPresence { self.policies.append($0) }
        let greeting = makePresenter(presence)
        open(greeting)
        defer { greeting.close() }
        XCTAssertEqual(policies, [])
        presence.launched()
        XCTAssertEqual(policies, [.regular])
    }

    func testHidingOmniWMHidesOnlyItsRealWindows() throws {
        let settings = makePresenter(AppPresence { _ in })
        open(settings)
        defer { settings.close() }
        XCTAssertTrue(try XCTUnwrap(settings.window).canHide)
        let coordinator = SurfaceCoordinator()
        for kind in SurfaceKind.allCases {
            let panel = NSPanel(
                contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true
            )
            panel.isReleasedWhenClosed = false
            XCTAssertTrue(panel.canHide, kind.rawValue)
            coordinator.register(
                window: panel, id: kind.rawValue,
                policy: SurfacePolicy(
                    kind: kind, hitTestPolicy: .passthrough, capturePolicy: .included,
                    suppressesManagedFocusRecovery: false
                )
            )
            XCTAssertFalse(panel.canHide, kind.rawValue)
        }
    }
}
