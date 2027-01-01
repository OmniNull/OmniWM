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

    func testWindowIsExactlyAsLargeAsThePicture() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let presenter = try greetOnReleaseDay(fixture)
        fixture.delegate.newYearGreeting.showIfDue(fixture.runtimeState, animates: false) {}
        let window = try XCTUnwrap(presenter.window)
        window.contentView?.updateConstraintsForSubtreeIfNeeded()
        window.layoutIfNeeded()
        let picture = NewYearGreetingController.pictureSize
        let scale = NewYearGreetingController.scale(fitting: NSScreen.main?.visibleFrame.size ?? picture)
        XCTAssertEqual(
            window.contentRect(forFrameRect: window.frame).size,
            CGSize(width: picture.width * scale, height: picture.height * scale)
        )
        presenter.close()
    }

    func testLetterStaysAboveOrdinaryAppWindows() throws {
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let presenter = try greetOnReleaseDay(fixture)
        fixture.delegate.greetThenWelcome(runtimeState: fixture.runtimeState, permissions: fixture.permissionsModel())
        XCTAssertTrue(fixture.delegate.newYearGreeting.isVisible)

        let nextLaunch = WelcomeFixture()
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
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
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

    func testAnUnfinishedSetupContinuesAfterTheGreeting() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.runtimeState.featureAccessPlace = FeatureAccessPlace(selected: .previews)
        let presenter = try greetOnReleaseDay(fixture)

        fixture.finishLaunchOverlay()
        XCTAssertTrue(fixture.delegate.newYearGreeting.isVisible)
        XCTAssertFalse(fixture.welcome.isVisible)

        presenter.close()
        XCTAssertEqual(fixture.welcome.flow?.reason, .reopened)
    }

    private func greetOnReleaseDay(_ fixture: WelcomeFixture) throws -> HostedWindowPresenter {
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
