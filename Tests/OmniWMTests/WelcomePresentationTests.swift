// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class WelcomePresentationTests: XCTestCase {
    private static let formula = "return { general = { defaultLayoutType = \"ni\" .. \"ri\" } }"

    func testTheFirstPageComesBeforeOmniWMStartsAndTheFlagAfterwards() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        let flow = fixture.begin()

        XCTAssertEqual(flow.step, .choose)
        XCTAssertEqual(fixture.starts, 0)
        XCTAssertFalse(fixture.runtimeState.welcomePresented)
        let window = try XCTUnwrap(fixture.shown.last)
        XCTAssertEqual(window.title, "Welcome to OmniWM")
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeChoose.size)

        flow.choose(.tiling)

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .focus)
        XCTAssertTrue(fixture.reloadedRuntimeState().welcomePresented)
        XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .dwindle)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testAMissingPermissionKeepsTheChoiceAndGoesOnByItself() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.permissions.inputMonitoring = false
        let flow = fixture.begin()

        flow.choose(.scrolling)
        flow.permissionsChanged()

        XCTAssertEqual(flow.step, .allow)
        XCTAssertEqual(fixture.starts, 0)
        XCTAssertNotNil(flow.plan)
        XCTAssertEqual(fixture.reloadedRuntimeState().welcomePlan, flow.plan)

        fixture.permissions.inputMonitoring = true
        flow.permissionsChanged()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .focus)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
    }

    func testALaunchAfterTheLastPermissionGoesStraightOnWithTheChoice() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePlan = WelcomePlan(
            preset: WelcomePreset(.scrolling, animations: true, replaceShortcuts: true), practices: false
        )

        let flow = fixture.begin()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .read)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
        XCTAssertNil(fixture.runtimeState.welcomePlan)
    }

    func testASecondNoticeDuringTheLaunchAnimationChangesNothing() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.permissions.accessibility = false
        fixture.playsLaunchAnimation = true
        let flow = fixture.begin()
        flow.choose(.tiling)
        fixture.permissions.accessibility = true

        flow.permissionsChanged()
        flow.permissionsChanged()
        flow.continueAfterPermissions()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .allow)
        fixture.finishLaunchOverlay()
        XCTAssertEqual(flow.step, .focus)
        XCTAssertNotNil(fixture.welcome.practice)
    }

    func testSkippingSurvivesTheRestartMacOSAsksFor() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.permissions.accessibility = false
        let before = fixture.settings.toExport()
        fixture.begin().skip()
        XCTAssertEqual(fixture.reloadedRuntimeState().welcomePlan, .skipped)
        fixture.welcome.close()

        fixture.permissions.accessibility = true
        fixture.begin()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertFalse(fixture.welcome.isVisible)
        XCTAssertEqual(fixture.settings.toExport(), before)
    }

    func testARestartStillLooksForSomethingInTheWay() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.sharedSpaces]
        fixture.begin().choose(.tiling)
        fixture.welcome.close()

        let flow = fixture.begin()

        XCTAssertEqual(flow.step, .allow)
        XCTAssertEqual(flow.obstacles, [.sharedSpaces])
        XCTAssertEqual(fixture.starts, 0)
    }

    func testTheChoiceIsForgottenOnceOmniWMRuns() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let flow = fixture.begin()
        flow.choose(.tiling)
        flow.endPractice()
        flow.undoEverything()
        XCTAssertEqual(flow.step, .choose)

        flow.choose(.scrolling)

        XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
        XCTAssertEqual(fixture.starts, 1)
    }

    func testAChoiceThatCannotBeWrittenStaysAndSaysWhy() throws {
        let fixture = try Fixture(settingsFile: Self.formula)
        defer { fixture.cleanup() }
        let flow = WelcomeFlow(
            reason: .reopened, permissions: fixture.permissionsModel(), setup: WelcomeSetup(settings: fixture.settings)
        ) { [] }

        flow.choose(.tiling)

        XCTAssertEqual(flow.step, .choose)
        XCTAssertNotNil(flow.setup?.errorMessage)
        XCTAssertEqual(flow.layout, .scrolling)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)

        var finished = 0
        flow.finish = { finished += 1 }
        flow.skip()
        XCTAssertEqual(finished, 1)
        XCTAssertNil(flow.setup?.errorMessage)
    }

    func testAFirstChoiceThatCannotBeWrittenComesBackToItsPage() throws {
        for step in [WelcomeStep.choose, .quick] {
            let fixture = try Fixture(settingsFile: Self.formula)
            defer { fixture.cleanup() }
            let flow = fixture.begin()
            if step == .quick {
                flow.openQuickSetup()
                flow.use(flow.quickPreset)
            } else {
                flow.choose(.tiling)
            }

            XCTAssertEqual(fixture.starts, 1, "\(step)")
            XCTAssertEqual(flow.step, step)
            XCTAssertNotNil(flow.setup?.errorMessage, "\(step)")
            XCTAssertNil(fixture.welcome.practice, "\(step)")

            flow.skip()
            XCTAssertFalse(fixture.welcome.isVisible, "\(step)")
        }
    }

    func testARestoredChoiceThatCannotBeWrittenComesBackToItsPage() throws {
        for (practices, page) in [(true, WelcomeStep.choose), (false, .quick)] {
            let fixture = try Fixture(settingsFile: Self.formula)
            defer { fixture.cleanup() }
            fixture.runtimeState.welcomePlan = WelcomePlan(preset: WelcomePreset(.tiling), practices: practices)

            let flow = fixture.begin()

            XCTAssertEqual(fixture.starts, 1)
            XCTAssertEqual(flow.step, page)
            XCTAssertNotNil(flow.setup?.errorMessage)
        }
    }

    func testOpeningItAgainDuringTheLaunchAnimationWaits() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.playsLaunchAnimation = true
        let flow = fixture.begin()
        flow.choose(.tiling)
        let shown = fixture.shown.count

        fixture.reopen()
        flow.choose(.scrolling)

        XCTAssertEqual(fixture.shown.count, shown)
        XCTAssertEqual(flow.layout, .tiling)
        fixture.finishLaunchOverlay()
        XCTAssertEqual(flow.step, .focus)
        XCTAssertNotNil(fixture.welcome.practice)
    }

    func testSomethingInTheWayWaitsForThePerson() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.stageManager]
        let flow = fixture.begin()

        flow.choose(.tiling)
        flow.permissionsChanged()

        XCTAssertEqual(flow.step, .allow)
        XCTAssertEqual(flow.obstacles, [.stageManager])
        XCTAssertEqual(fixture.starts, 0)

        flow.continueAfterPermissions()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .focus)
    }

    func testOnlyAMissingPermissionAsksPeopleWhoKnowOmniWM() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.permissions.accessibility = false
        fixture.obstacles = WelcomeObstacle.allCases
        let flow = fixture.begin(.permissionsOnly)
        XCTAssertEqual(flow.step, .allow)
        XCTAssertFalse(flow.asksForPictures)

        fixture.permissions.accessibility = true
        flow.permissionsChanged()

        XCTAssertTrue(flow.obstacles.isEmpty)
        XCTAssertEqual(fixture.starts, 1)
        XCTAssertNil(fixture.welcome.flow)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testGoingOnWithoutPicturesIsNotAskedAgain() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.permissions.screenRecording = false
        let flow = fixture.begin(.permissionsOnly)
        XCTAssertTrue(flow.asksForPictures)

        flow.permissionsChanged()
        XCTAssertEqual(fixture.starts, 0)
        flow.continueAfterPermissions()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertTrue(fixture.reloadedRuntimeState().screenRecordingPromptDeclined)
    }

    func testTheCloseButtonDoesWhatEachPageSuggests() throws {
        for step in [WelcomeStep.choose, .quick, .allow, .read] {
            let fixture = Fixture()
            defer { fixture.cleanup() }
            let flow = fixture.begin()
            switch step {
            case .quick: flow.openQuickSetup()
            case .allow:
                fixture.permissions.accessibility = false
                flow.choose(.tiling)
            case .read: flow.use(flow.quickPreset)
            default: break
            }
            XCTAssertEqual(flow.step, step)

            let window = try XCTUnwrap(fixture.shown.last { !($0 is NSPanel) })
            try XCTUnwrap(window.standardWindowButton(.closeButton)).performClick(nil)

            XCTAssertEqual(fixture.quits, step == .allow ? 1 : 0, "\(step)")
            XCTAssertEqual(fixture.starts, step == .allow ? 0 : 1, "\(step)")
            XCTAssertEqual(fixture.welcome.isVisible, step == .allow, "\(step)")
        }
    }

    func testSkippingChangesNothing() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let before = fixture.settings.toExport()
        let flow = fixture.begin()

        flow.skip()

        XCTAssertEqual(fixture.settings.toExport(), before)
        XCTAssertFalse(fixture.welcome.isVisible)
        XCTAssertTrue(fixture.runtimeState.welcomePresented)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testLaterLaunchesShowNothingAndLookAtTheDisplays() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true

        fixture.finishLaunchOverlay()

        XCTAssertTrue(fixture.shown.isEmpty)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testTheDisplayGuideWaitsUntilTheWelcomeCloses() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.finishLaunchOverlay()
        let queued = try XCTUnwrap(fixture.delegate.monitorSetupEvaluationTask)

        fixture.reopen()
        fixture.delegate.scheduleMonitorSetupEvaluation()
        fixture.evaluateDisplayGuide()

        XCTAssertTrue(queued.isCancelled)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)
        XCTAssertNotNil(fixture.delegate.monitorSetupScreenObserver)

        fixture.welcome.close()

        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testAScreenChangeQueuedAfterTheObservationStopsSchedulesNothing() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.finishLaunchOverlay()

        fixture.delegate.stopMonitorSetupPresentationObservation()
        fixture.delegate.scheduleMonitorSetupEvaluation()

        XCTAssertNil(fixture.delegate.monitorSetupScreenObserver)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertEqual(fixture.settings.monitorSetupStatus, .notPresented)
    }

    func testTheMenuOpensItAgainOnce() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let model = StatusMenuModel(settings: fixture.settings, controller: fixture.controller)
        fixture.controller.commandHandler.openWelcome = { [unowned fixture] in fixture.reopen() }

        model.openWelcome()
        let window = try XCTUnwrap(fixture.shown.last)
        XCTAssertEqual(fixture.welcome.flow?.reason, .reopened)
        model.openWelcome()

        XCTAssertEqual(fixture.shown, [window, window])
        XCTAssertFalse(fixture.runtimeState.welcomePresented)
    }
}

@MainActor
private final class Fixture {
    final class Permissions {
        var accessibility = true
        var inputMonitoring = true
        var screenRecording = true
    }

    final class Shown {
        var windows: [NSWindow] = []
    }

    let root: URL
    let permissions = Permissions()
    let runtimeState: RuntimeStateStore
    let settings: SettingsStore
    let controller: WMController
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

    init(root: URL = Fixture.newRoot()) {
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
        welcome = WelcomeWindowController(registry: controller.ownedWindowRegistry) { recorder.windows.append($0) }
        delegate = AppDelegate()
        delegate.welcomeWindowController = welcome
        delegate.newYearGreeting = NewYearGreetingController { .distantFuture }
    }

    @discardableResult
    func begin(_ reason: WelcomeReason = .firstRun) -> WelcomeFlow {
        let model = permissionsModel()
        let plan = runtimeState.welcomePresented ? nil : runtimeState.welcomePlan
        let flow = WelcomeFlow(reason: reason, permissions: model, plan: plan) { [unowned self] in obstacles }
        flow.remember = { [runtimeState] in runtimeState.welcomePlan = $0 }
        welcome.begin(flow, start: { [unowned self] in
            starts += 1
            welcome.flow?.apply(to: settings)
            if !playsLaunchAnimation { finishLaunchOverlay() }
        }, quit: { [unowned self] in quits += 1 })
        return flow
    }

    func permissionsModel() -> LaunchPermissionsModel {
        let permissions = permissions
        return LaunchPermissionsModel(
            environment: LaunchPermissionEnvironment(
                accessibilityGranted: { permissions.accessibility }, requestAccessibility: {},
                inputMonitoringGranted: { permissions.inputMonitoring }, requestInputMonitoring: {},
                screenRecordingGranted: { permissions.screenRecording }, requestScreenRecording: {}
            ),
            runtimeState: runtimeState
        )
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
        delegate.stopMonitorSetupPresentationObservation()
        try? FileManager.default.removeItem(at: root)
    }
}
