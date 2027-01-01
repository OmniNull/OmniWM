// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
import IOKit.hid
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class WelcomeFixture {
    @MainActor
    final class MacOS {
        var accessibility = true
        var features = Set(FeatureAccess.allCases)
        var listeningEntry: Bool?
        var restarts = 0
        private(set) lazy var remembered = listening
        private(set) var prompts = 0
        private(set) var opened: [PrivacyPage] = []

        private var listening: IOHIDAccessType {
            if let listeningEntry { return listeningEntry ? kIOHIDAccessTypeGranted : kIOHIDAccessTypeDenied }
            return accessibility ? kIOHIDAccessTypeGranted : kIOHIDAccessTypeUnknown
        }

        var listed: PrivacyAccess {
            [kIOHIDAccessTypeGranted: .granted, kIOHIDAccessTypeDenied: .denied][listening] ?? .unknown
        }

        func startAgain() {
            remembered = listening
        }

        func requestListening() -> Bool {
            if listening == kIOHIDAccessTypeUnknown {
                prompts += 1
                listeningEntry = false
            }
            remembered = listening
            return remembered == kIOHIDAccessTypeGranted
        }

        func open(_ page: PrivacyPage) {
            opened.append(page)
        }
    }

    @MainActor
    final class Shown {
        var windows: [NSWindow] = []
        weak var explore: ExploreWindowController?
        weak var welcome: WelcomeWindowController?
    }

    let root: URL
    let permissions = MacOS()
    let runtimeState: RuntimeStateStore
    let settings: SettingsStore
    let controller: WMController
    let explore: ExploreWindowController
    let welcome: WelcomeWindowController
    let delegate: AppDelegate
    var obstacles: [WelcomeObstacle] = []
    var playsLaunchAnimation = false
    private(set) var starts = 0
    private(set) var quits = 0
    private let recorder = Shown()

    var shown: [NSWindow] {
        recorder.windows
    }

    convenience init(settingsFile: String) throws {
        let root = Self.newRoot()
        let config = root.appendingPathComponent("config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try settingsFile.write(
            to: config.appendingPathComponent("settings.luau"), atomically: true, encoding: .utf8
        )
        self.init(root: root)
    }

    static func newRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMWelcome-\(UUID().uuidString)", isDirectory: true)
    }

    init(root: URL = WelcomeFixture.newRoot()) {
        self.root = root
        let recorder = recorder
        runtimeState = RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false)
        settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: runtimeState,
            autosaveEnabled: false
        )
        controller = WMController(
            settings: settings,
            clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        let permissions = permissions
        explore = ExploreWindowController(presenter: HostedWindowPresenter(
            ownedWindowRegistry: controller.ownedWindowRegistry, orderFront: { recorder.windows.append($0) }
        ), orderFront: { recorder.windows.append($0) }, setup: { recorder.welcome ?? .shared })
        welcome = WelcomeWindowController(registry: controller.ownedWindowRegistry, permissions: {
            Self.permissionsModel(permissions)
        }, access: { _ in
            .init(
                current: { permissions.features.contains($0) ? .granted : .unknown }, ask: { _, _ in },
                restart: { permissions.restarts += 1 }, questionsBlocked: false
            )
        }, closeExplore: { recorder.explore?.close() }, orderFront: { recorder.windows.append($0) })
        recorder.explore = explore
        recorder.welcome = welcome
        delegate = AppDelegate()
        delegate.welcomeWindowController = welcome
        delegate.newYearGreeting = NewYearGreetingController { .distantFuture }
    }

    @discardableResult
    func begin(_ reason: WelcomeReason = .firstRun, isNewSetup: Bool = false) -> WelcomeFlow {
        let model = permissionsModel()
        let plan = runtimeState.welcomePresented ? nil : runtimeState.welcomePlan
        let flow = WelcomeFlow(
            reason: reason, permissions: model, plan: plan, isNewSetup: isNewSetup
        ) { [unowned self] in obstacles }
        flow.remember = { [runtimeState] in runtimeState.welcomePlan = $0 }
        welcome.begin(flow, runtimeState: runtimeState, start: { [unowned self] in
            starts += 1
            welcome.flow?.apply(to: settings)
            if !playsLaunchAnimation { finishLaunchOverlay() }
        }, quit: { [unowned self] in quits += 1 })
        return flow
    }

    func permissionsModel() -> LaunchPermissionsModel {
        Self.permissionsModel(permissions)
    }

    private static func permissionsModel(_ macOS: MacOS) -> LaunchPermissionsModel {
        LaunchPermissionsModel(environment: LaunchPermissionEnvironment(
            snapshot: {
                LaunchPermissionSnapshot(
                    control: macOS.accessibility ? .everyApp : .none,
                    listening: PrivacyAnswer(here: HotkeyCenter.inputMonitoringAccess(
                        remembered: macOS.remembered, isCovered: { macOS.accessibility }, ask: macOS.requestListening
                    ), listed: macOS.listed)
                )
            },
            askForControl: {}, open: macOS.open, restart: { macOS.restarts += 1 }
        ))
    }

    func pressMainButton() throws {
        let window = try XCTUnwrap(shown.last { !($0 is NSPanel) })
        window.contentView?.layoutSubtreeIfNeeded()
        let press = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: UInt16(kVK_Return)
        ))
        XCTAssertTrue(window.performKeyEquivalent(with: press))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func assertTheWindowFitsItsPage(line: UInt = #line) throws {
        let flow = try XCTUnwrap(welcome.flow), window = try XCTUnwrap(shown.last { !($0 is NSPanel) })
        XCTAssertEqual(
            window.contentRect(forFrameRect: window.frame).size,
            WelcomeView.size(of: flow.step, in: flow, extras: welcome.extras), "\(flow.step)", line: line
        )
    }

    func endLikeAProcess() {
        let stored = reloadedRuntimeState()
        let place = stored.featureAccessPlace, plan = stored.welcomePlan
        welcome.close()
        runtimeState.featureAccessPlace = place
        runtimeState.welcomePlan = plan
    }

    func finishLaunchOverlay() {
        delegate.startMonitorSetupPresentationObservation()
        delegate.launchOverlayDidFinish(runtimeState: runtimeState, controller: controller)
    }

    func reopen() {
        delegate.presentWelcome(settings: settings, controller: controller)
    }

    func evaluateDisplayGuide() {
        let bootstrap = AppBootstrapState()
        bootstrap.settings = settings
        bootstrap.controller = controller
        let previous = AppDelegate.sharedBootstrap
        AppDelegate.sharedBootstrap = bootstrap
        defer { AppDelegate.sharedBootstrap = previous }
        let displays = (0 ..< 2).map { index in
            let frame = CGRect(x: CGFloat(index) * 1_000, y: 0, width: 1_000, height: 900)
            return Monitor(
                id: .init(displayId: CGDirectDisplayID(index + 1)),
                displayId: CGDirectDisplayID(index + 1),
                frame: frame,
                visibleFrame: frame,
                hasNotch: false,
                name: "Display \(index + 1)"
            )
        }
        XCTAssertTrue(MonitorSetupPresentationPolicy.shouldAutomaticallyPresent(
            status: settings.monitorSetupStatus, monitors: displays, launchOverlayFinished: true
        ))
        delegate.evaluateMonitorSetupPresentation(monitors: displays)
    }

    func reloadedRuntimeState() -> RuntimeStateStore {
        RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false)
    }

    func cleanup() {
        welcome.close()
        explore.close()
        delegate.stopMonitorSetupPresentationObservation()
        try? FileManager.default.removeItem(at: root)
    }
}

extension WelcomeFlow {
    func arrange(_ profile: WelcomeProfile) {
        choose(profile)
        arrangeWindows()
    }

    func arrangeUntilExtras(_ profile: WelcomeProfile) {
        choose(profile)
        XCTAssertEqual(step, .extras)
    }
}
