// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class NewYearGreetingTests: XCTestCase {
    private let utc = TimeZone.gmt

    func testGreetingIsDueOnceAndOnlyUntilTheEndOfJanuary() throws {
        let release = try date(NewYearGreeting.year - 1, 12, 31)
        let lastDay = try date(NewYearGreeting.year, 1, 31)
        let tooLate = try date(NewYearGreeting.year, 2, 1)
        XCTAssertTrue(NewYearGreeting.isDue(greetedYear: nil, now: release, timeZone: utc))
        XCTAssertTrue(NewYearGreeting.isDue(greetedYear: nil, now: lastDay, timeZone: utc))
        XCTAssertFalse(NewYearGreeting.isDue(greetedYear: nil, now: tooLate, timeZone: utc))
        XCTAssertFalse(NewYearGreeting.isDue(greetedYear: NewYearGreeting.year, now: release, timeZone: utc))
    }

    func testLetterCountsTheNamesItShows() {
        let greeting = NewYearGreeting.shipped
        XCTAssertFalse(greeting.names.isEmpty)
        XCTAssertEqual(Set(greeting.names.map { $0.lowercased() }).count, greeting.names.count)
        XCTAssertEqual(greeting.names, greeting.names.sorted { $0.lowercased() < $1.lowercased() })
        XCTAssertEqual(greeting.paragraphs.count { $0.contains("all \(greeting.names.count) names") }, 1)
    }

    func testPictureAndCreditsShip() {
        for appearance in ["light", "dark"] {
            let picture = SponsorArt.file(NewYearGreeting.resource(appearance)).flatMap(NSImage.init(contentsOf:))
            XCTAssertNotNil(picture, appearance)
        }
        XCTAssertFalse(NewYearGreeting.pictureCredits.isEmpty)
    }

    func testPictureShrinksToFitASmallDisplayAndNeverGrows() {
        let picture = NewYearGreetingController.pictureSize
        let half = CGSize(width: picture.width / 2, height: picture.height)
        XCTAssertEqual(NewYearGreetingController.scale(fitting: half), 0.5)
        XCTAssertEqual(
            NewYearGreetingController.scale(fitting: CGSize(width: picture.width * 2, height: picture.height * 2)), 1
        )
    }

    func testLetterStaysAboveOrdinaryAppWindows() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let presenter = try greetOnReleaseDay(fixture)
        fixture.delegate.newYearGreeting.showIfDue(fixture.runtimeState, animates: false) {}
        let letter = try XCTUnwrap(presenter.window)
        for level in [NSWindow.Level.normal, .floating, .modalPanel, .mainMenu, .statusBar] {
            XCTAssertGreaterThan(letter.level.rawValue, level.rawValue)
        }
        presenter.close()
    }

    func testSomebodyNewIsGreetedBeforeTheWelcomeAndOnlyOnce() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let presenter = try greetOnReleaseDay(fixture)

        fixture.delegate.greetThenWelcome(runtimeState: fixture.runtimeState, permissions: fixture.permissionsModel())
        XCTAssertTrue(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertFalse(fixture.welcome.isVisible)

        presenter.close()
        XCTAssertFalse(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertEqual(fixture.welcome.flow?.reason, .firstRun)

        fixture.welcome.close()
        fixture.delegate.greetThenWelcome(
            runtimeState: fixture.reloadedRuntimeState(), permissions: fixture.permissionsModel()
        )
        XCTAssertFalse(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertEqual(fixture.welcome.flow?.reason, .firstRun)
    }

    func testQuittingDuringTheGreetingLeadsStraightToTheWelcomeNextTime() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let presenter = try greetOnReleaseDay(fixture)
        fixture.delegate.greetThenWelcome(runtimeState: fixture.runtimeState, permissions: fixture.permissionsModel())
        XCTAssertTrue(fixture.delegate.newYearGreeting.isVisible)

        let nextLaunch = Fixture()
        defer { nextLaunch.cleanup() }
        _ = try greetOnReleaseDay(nextLaunch)
        nextLaunch.delegate.greetThenWelcome(
            runtimeState: fixture.reloadedRuntimeState(), permissions: nextLaunch.permissionsModel()
        )
        XCTAssertFalse(nextLaunch.delegate.newYearGreeting.isVisible)
        XCTAssertEqual(nextLaunch.welcome.flow?.reason, .firstRun)
        presenter.close()
    }

    func testAMissingPermissionComesBeforeTheGreeting() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.permissions.accessibility = false
        _ = try greetOnReleaseDay(fixture)

        fixture.delegate.greetThenWelcome(runtimeState: fixture.runtimeState, permissions: fixture.permissionsModel())
        XCTAssertFalse(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertEqual(fixture.welcome.flow?.reason, .permissionsOnly)
        XCTAssertNil(fixture.runtimeState.greetedYear)
    }

    func testEverythingAfterTheLaunchWaitsForTheGreetingWhichShowsOnce() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        let presenter = try greetOnReleaseDay(fixture)
        let lifecycle = fixture.controller.serviceLifecycleManager

        fixture.finishLaunchOverlay()
        fixture.delegate.scheduleMonitorSetupEvaluation()
        XCTAssertTrue(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertNil(lifecycle.offerDisplayArrangement)

        presenter.close()
        XCTAssertFalse(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
        XCTAssertNotNil(lifecycle.offerDisplayArrangement)
        XCTAssertEqual(fixture.reloadedRuntimeState().greetedYear, NewYearGreeting.year)

        fixture.finishLaunchOverlay()
        XCTAssertFalse(fixture.delegate.newYearGreeting.isVisible)
    }

    private func greetOnReleaseDay(_ fixture: Fixture) throws -> HostedWindowPresenter {
        let presenter = HostedWindowPresenter(ownedWindowRegistry: OwnedWindowRegistry()) { _ in }
        let release = try date(NewYearGreeting.year - 1, 12, 31)
        fixture.delegate.newYearGreeting = NewYearGreetingController(presenter: presenter) { release }
        return presenter
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day)))
    }
}

@MainActor
private final class Fixture {
    final class Permissions {
        var accessibility = true
    }

    let permissions = Permissions()
    let runtimeState: RuntimeStateStore
    let controller: WMController
    let welcome: WelcomeWindowController
    let delegate = AppDelegate()
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMNewYear-\(UUID().uuidString)", isDirectory: true)
        runtimeState = RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false)
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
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
        welcome = WelcomeWindowController(registry: controller.ownedWindowRegistry) { _ in }
        delegate.welcomeWindowController = welcome
    }

    func permissionsModel() -> LaunchPermissionsModel {
        let permissions = permissions
        return LaunchPermissionsModel(
            environment: LaunchPermissionEnvironment(
                accessibilityGranted: { permissions.accessibility }, requestAccessibility: {},
                inputMonitoringGranted: { true }, requestInputMonitoring: {},
                screenRecordingGranted: { true }, requestScreenRecording: {}
            ),
            runtimeState: runtimeState
        )
    }

    func finishLaunchOverlay() {
        delegate.startMonitorSetupPresentationObservation()
        delegate.launchOverlayDidFinish(runtimeState: runtimeState, controller: controller)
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
