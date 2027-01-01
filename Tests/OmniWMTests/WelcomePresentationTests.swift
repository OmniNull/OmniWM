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
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }

        let flow = fixture.begin()

        XCTAssertEqual(flow.step, .choose)
        XCTAssertEqual(fixture.starts, 0)
        XCTAssertFalse(fixture.runtimeState.welcomePresented)
        let window = try XCTUnwrap(fixture.shown.last)
        XCTAssertEqual(window.title, "Welcome to OmniWM")
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeChoose.size)

        flow.choose(.tiling)

        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(fixture.starts, 0)

        flow.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .focus)
        XCTAssertTrue(fixture.reloadedRuntimeState().welcomePresented)
        XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .dwindle)
        XCTAssertNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testABlockedPermissionKeepsTheChoiceThroughTheRestart() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.listeningEntry = false
        let flow = fixture.begin()

        flow.choose(.scrolling)
        flow.permissionsChanged()

        XCTAssertEqual(flow.stage, .shortcutsBlocked)

        XCTAssertEqual(flow.step, .allow)
        XCTAssertEqual(fixture.starts, 0)
        XCTAssertNotNil(flow.plan)
        XCTAssertEqual(fixture.reloadedRuntimeState().welcomePlan, flow.plan)

        fixture.permissions.listeningEntry = true
        flow.permissionsChanged()

        XCTAssertEqual(flow.stage, .afterRestart)
        XCTAssertEqual(fixture.starts, 0)

        fixture.permissions.startAgain()
        fixture.endLikeAProcess()
        let again = fixture.begin()
        XCTAssertEqual(again.step, .ready)
        again.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(again.step, .focus)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
    }

    func testTheHelperStandsBesideSystemSettingsWhileMacOSDecides() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.accessibility = false
        let flow = fixture.begin()
        flow.choose(.tiling)
        let window = try XCTUnwrap(fixture.shown.last)
        let area = try XCTUnwrap(window.screen).visibleFrame
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeAllow.size)
        XCTAssertEqual(window.standardWindowButton(.closeButton)?.isHidden, true)

        flow.ask()

        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeSettingsHelper.size)
        XCTAssertLessThan(window.frame.midX, area.midX)
        XCTAssertEqual(window.level, .floating)
        XCTAssertEqual(window.standardWindowButton(.closeButton)?.isHidden, false)

        fixture.permissions.accessibility = true
        flow.permissionsChanged()

        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, WelcomeAllow.size)
        XCTAssertEqual(window.frame.midX, area.midX, accuracy: 1)
        XCTAssertEqual(window.level, .normal)
        XCTAssertEqual(fixture.starts, 0)
    }

    func testThePracticeHearsWhenOverviewOpensAndCloses() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let flow = fixture.begin()
        flow.arrange(.tiling)
        flow.next()
        flow.next()
        XCTAssertEqual(flow.step, .overview)
        let model = try XCTUnwrap(fixture.welcome.practice).model
        let handler = fixture.controller.windowActionHandler
        let changed = handler.overviewController.onPresentationChanged

        model.noteOverview(.open)
        XCTAssertFalse(model.hasSeenOverview)
        changed?()

        XCTAssertFalse(handler.isOverviewOpen())
        XCTAssertTrue(model.hasSeenOverview)
    }

    func testTheExtrasComeBeforeAnyWindowMovesAndBeforeThePractice() {
        for features in [Set<FeatureAccess>(), Set(FeatureAccess.allCases)] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            fixture.permissions.features = features
            fixture.permissions.accessibility = false
            let flow = fixture.begin()
            flow.choose(.tiling)
            XCTAssertEqual(flow.step, .allow)

            fixture.permissions.accessibility = true
            flow.permissionsChanged()
            if features.isEmpty {
                XCTAssertEqual(flow.step, .extras)
                flow.next()
            }
            XCTAssertEqual(flow.step, .ready)
            XCTAssertEqual(fixture.starts, 0)
            flow.arrangeWindows()
            XCTAssertEqual(fixture.starts, 1)

            for step in [WelcomeStep.focus, .move, .overview, .tour, .read] {
                XCTAssertEqual(flow.step, step)
                flow.next()
            }
            XCTAssertFalse(fixture.welcome.isVisible)
        }
    }

    func testOnlyThePicturesAreOfferedWithoutTheBar() throws {
        for showBar in [true, false] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            fixture.permissions.features = []
            let flow = fixture.begin()
            var preset = flow.quickPreset
            preset.showBar = showBar
            flow.openQuickSetup()
            flow.use(preset)

            XCTAssertEqual(flow.step, .extras)
            let extras = try XCTUnwrap(fixture.welcome.extras)
            XCTAssertEqual(extras.features, showBar ? FeatureAccess.allCases : [.previews])
        }
    }

    func testThePracticeLeavesOutAnOverviewThatIsOff() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.settings.overview.enabled = false
        let flow = fixture.begin()
        flow.arrange(.tiling)

        for step in [WelcomeStep.focus, .move] {
            XCTAssertEqual(flow.step, step)
            flow.next()
        }

        XCTAssertEqual(flow.step, .tour)
    }

    func testARestartForAnExtraComesBackToItWithTheChoice() throws {
        for isFirstRun in [true, false] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            fixture.permissions.features = []
            if !isFirstRun {
                fixture.runtimeState.welcomePresented = true
                fixture.reopen()
            }
            let flow = try isFirstRun ? fixture.begin() : XCTUnwrap(fixture.welcome.flow)
            if isFirstRun { flow.choose(.tiling) } else { flow.arrangeUntilExtras(.tiling) }
            let extras = try XCTUnwrap(fixture.welcome.extras)
            extras.startTour()
            extras.ask(.previews)
            XCTAssertEqual(extras.waiting, .previews)
            let all = FeatureAccess.allCases
            XCTAssertEqual(
                fixture.reloadedRuntimeState().featureAccessPlace,
                FeatureAccessPlace(selected: .previews, tour: all, remaining: all)
            )

            fixture.permissions.features = [.previews]
            fixture.endLikeAProcess()
            if isFirstRun { fixture.begin() } else { fixture.finishLaunchOverlay() }

            let returned = try XCTUnwrap(fixture.welcome.flow)
            XCTAssertEqual(returned.step, .extras, "\(isFirstRun)")
            XCTAssertEqual(returned.layout, .tiling)
            XCTAssertEqual(fixture.welcome.extras?.selected, all[1])
            XCTAssertEqual(fixture.welcome.extras?.tourPosition, 2)
            returned.next()
            XCTAssertNil(fixture.reloadedRuntimeState().featureAccessPlace)
            returned.arrangeWindows()
            XCTAssertEqual(returned.step, .focus)
            XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .dwindle)
            XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        }
    }

    func testARestartFromTheMenuSurvivesAMissingPermission() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.features = []
        fixture.runtimeState.welcomePresented = true
        fixture.reopen()
        fixture.welcome.flow?.arrangeUntilExtras(.tiling)
        fixture.welcome.extras?.ask(.notifications)
        fixture.endLikeAProcess()
        fixture.permissions.accessibility = false

        let repair = fixture.begin(.permissionsOnly)
        XCTAssertEqual(repair.step, .allow)
        fixture.permissions.accessibility = true
        repair.permissionsChanged()

        let returned = try XCTUnwrap(fixture.welcome.flow)
        XCTAssertEqual(returned.reason, .reopened)
        XCTAssertEqual(returned.step, .extras)
        XCTAssertEqual(returned.layout, .tiling)
        XCTAssertEqual(fixture.welcome.extras?.selected, .notifications)
    }

    func testClosingTheWelcomeFromTheMenuLeavesNothingBehind() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.features = []
        fixture.runtimeState.welcomePresented = true
        fixture.reopen()
        fixture.welcome.flow?.arrangeUntilExtras(.tiling)
        fixture.welcome.extras?.ask(.previews)

        fixture.welcome.close()

        XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        XCTAssertNil(fixture.reloadedRuntimeState().featureAccessPlace)
    }

    func testANewSetupUsesTheShortcutsChosenThere() {
        for (preset, start) in [
            (WelcomePreset(.scrolling), HotkeySet()), (WelcomePreset(.tiling), HotkeySet()),
            (WelcomePreset(.tiling, animations: true), HotkeySet(directions: .vim)),
            (WelcomePreset(.scrolling, animations: true), HotkeySet())
        ] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            let flow = fixture.begin(isNewSetup: true)
            flow.use(preset)
            XCTAssertEqual(flow.shortcuts, WelcomeShortcuts(set: start))

            var chosen = WelcomeShortcuts(set: start)
            chosen.set.hold = .option
            flow.shortcuts = chosen
            fixture.endLikeAProcess()
            let returned = fixture.begin(isNewSetup: true)
            XCTAssertEqual(returned.step, .ready)
            XCTAssertEqual(returned.shortcuts, chosen)

            returned.arrangeWindows()

            XCTAssertEqual(fixture.settings.hotkeySet, chosen.set)
            XCTAssertEqual(
                fixture.settings.hotkeyBindings,
                fixture.settings.withDynamicHotkeys(HotkeyBindingRegistry.defaults(in: chosen.set))
            )
        }
    }

    func testTheChoiceIsGoneOnceItsSetIsInUse() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.playsLaunchAnimation = true
        let set = HotkeySet(directions: .vim)
        let flow = fixture.begin(isNewSetup: true)
        flow.choose(.scrolling)
        flow.shortcuts = WelcomeShortcuts(set: set)
        flow.arrangeWindows()
        XCTAssertEqual(fixture.settings.hotkeySet, set)
        fixture.endLikeAProcess()

        fixture.playsLaunchAnimation = false
        let returned = fixture.begin()
        XCTAssertEqual(returned.step, .ready)
        XCTAssertNil(returned.shortcuts)

        returned.arrangeWindows()
        XCTAssertEqual(returned.step, .focus)
        XCTAssertEqual(fixture.settings.hotkeySet, set)
    }

    func testPeopleWhoUseOmniWMAlreadyKeepTheirShortcuts() {
        for set in [nil, HotkeySet(directions: .vim, hold: .option)] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            fixture.settings.hotkeySet = set
            fixture.settings.hotkeyBindings = fixture.settings
                .withDynamicHotkeys(HotkeyBindingRegistry.defaults(in: set))
            let bindings = fixture.settings.hotkeyBindings

            let flow = fixture.begin()
            flow.arrange(.tiling)
            XCTAssertNil(flow.shortcuts)
            XCTAssertEqual(fixture.settings.hotkeyBindings, bindings)
            fixture.welcome.close()

            fixture.runtimeState.welcomePresented = true
            fixture.reopen()
            fixture.welcome.flow?.choose(.scrolling)
            XCTAssertEqual(fixture.welcome.flow?.shortcuts, set.map { WelcomeShortcuts(set: $0) })
            fixture.welcome.flow?.arrangeWindows()
            XCTAssertEqual(fixture.settings.hotkeySet, set)
            XCTAssertEqual(fixture.settings.hotkeyBindings, bindings)
        }
    }

    func testAnAppWithTheSameKeysIsOnlyInTheWayWhileTheyAreTheSame() throws {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let app = WelcomeObstacle.sameKeys(app: "Rectangle")
        fixture.obstacles = [app]
        let flow = fixture.begin(isNewSetup: true)
        flow.choose(.scrolling)
        XCTAssertEqual(flow.obstacles, [app])
        try fixture.assertTheWindowFitsItsPage()

        for (change, expected) in [
            ({ $0.set.hold = .option }, []), ({ $0.set.hold = .controlOption }, [app]), ({ $0.isOn = false }, [])
        ] as [((inout WelcomeShortcuts) -> Void, [WelcomeObstacle])] {
            var shortcuts = try XCTUnwrap(flow.shortcuts)
            change(&shortcuts)
            flow.shortcuts = shortcuts
            XCTAssertEqual(flow.obstacles, expected)
            try fixture.assertTheWindowFitsItsPage()
        }
    }

    func testALaunchWithAChoiceWaitsForThePersonAgain() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePlan = WelcomePlan(
            preset: WelcomePreset(.scrolling, animations: true), practices: false
        )

        let flow = fixture.begin()

        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(fixture.starts, 0)

        flow.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .tour)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
        XCTAssertNil(fixture.runtimeState.welcomePlan)
    }

    func testAQuitDuringTheLaunchAnimationKeepsTheUndoAndLaterEdits() {
        for (choice, applied, edited) in [
            (WelcomeProfile.tiling, LayoutType.dwindle, nil), (.tiling, .dwindle, LayoutType.niri),
            (.scrolling, .niri, .dwindle)
        ] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            let before = fixture.settings.toExport()
            fixture.playsLaunchAnimation = true
            fixture.begin().arrange(choice)
            XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, applied)
            fixture.welcome.close()
            if let edited { fixture.settings.workspaces.defaultLayoutType = edited }

            fixture.playsLaunchAnimation = false
            let flow = fixture.begin()
            flow.arrangeWindows()

            XCTAssertEqual(flow.step, .focus)
            XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, edited ?? applied)
            XCTAssertNil(fixture.reloadedRuntimeState().welcomeSetupChange)
            flow.endPractice()
            guard choice == .tiling else { continue }
            flow.undoSetup()
            XCTAssertEqual(flow.step, .choose)
            XCTAssertEqual(fixture.settings.toExport(), before)
        }
    }

    func testASecondNoticeDuringTheLaunchAnimationChangesNothing() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.accessibility = false
        fixture.playsLaunchAnimation = true
        let flow = fixture.begin()
        flow.choose(.tiling)
        fixture.permissions.accessibility = true

        flow.permissionsChanged()
        flow.arrangeWindows()
        flow.permissionsChanged()
        flow.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .ready)
        fixture.finishLaunchOverlay()
        XCTAssertEqual(flow.step, .focus)
        XCTAssertNotNil(fixture.welcome.practice)
    }

    func testSkippingSurvivesTheRestartMacOSAsksFor() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.permissions.accessibility = false
        let before = fixture.settings.toExport()
        fixture.begin().skip()
        XCTAssertEqual(fixture.reloadedRuntimeState().welcomePlan, .skipped)
        fixture.welcome.close()

        fixture.permissions.accessibility = true
        let flow = fixture.begin()
        XCTAssertEqual(fixture.starts, 0)
        flow.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertFalse(fixture.welcome.isVisible)
        XCTAssertEqual(fixture.settings.toExport(), before)
    }

    func testARestartStillLooksForSomethingInTheWay() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.sharedSpaces]
        fixture.begin().choose(.tiling)
        fixture.welcome.close()

        let flow = fixture.begin()

        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(flow.obstacles, [.sharedSpaces])
        XCTAssertEqual(fixture.starts, 0)
    }

    func testSeparateSpacesComeBeforeTheStart() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.sharedSpaces]
        let flow = fixture.begin()
        flow.choose(.tiling)

        flow.arrangeWindows()

        XCTAssertTrue(flow.mustLogOutFirst)
        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(fixture.starts, 0)

        fixture.welcome.close()
        fixture.obstacles = []
        let again = fixture.begin()
        XCTAssertEqual(again.step, .ready)
        again.arrangeWindows()
        XCTAssertEqual(again.step, .focus)
        XCTAssertEqual(fixture.starts, 1)
    }

    func testTheChoiceIsForgottenOnceOmniWMRuns() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        let flow = fixture.begin()
        flow.arrange(.tiling)
        flow.endPractice()
        flow.undoSetup()
        XCTAssertEqual(flow.step, .choose)

        flow.arrange(.scrolling)

        XCTAssertNil(fixture.reloadedRuntimeState().welcomePlan)
        XCTAssertEqual(fixture.settings.workspaces.defaultLayoutType, .niri)
        XCTAssertEqual(fixture.starts, 1)
    }

    func testAChoiceThatCannotBeWrittenStaysAndSaysWhy() throws {
        let fixture = try WelcomeFixture(settingsFile: Self.formula)
        defer { fixture.cleanup() }
        let flow = WelcomeFlow(
            reason: .reopened, permissions: fixture.permissionsModel(), setup: WelcomeSetup(settings: fixture.settings)
        ) { [] }
        flow.offersExtras = { false }

        flow.arrange(.tiling)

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
            let fixture = try WelcomeFixture(settingsFile: Self.formula)
            defer { fixture.cleanup() }
            let flow = fixture.begin()
            if step == .quick {
                flow.openQuickSetup()
                flow.use(flow.quickPreset)
                flow.arrangeWindows()
            } else {
                flow.arrange(.tiling)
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
            let fixture = try WelcomeFixture(settingsFile: Self.formula)
            defer { fixture.cleanup() }
            fixture.runtimeState.welcomePlan = WelcomePlan(preset: WelcomePreset(.tiling), practices: practices)

            let flow = fixture.begin()
            flow.arrangeWindows()

            XCTAssertEqual(fixture.starts, 1)
            XCTAssertEqual(flow.step, page)
            XCTAssertNotNil(flow.setup?.errorMessage)
        }
    }

    func testOpeningItAgainDuringTheLaunchAnimationWaits() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.playsLaunchAnimation = true
        let flow = fixture.begin()
        flow.arrange(.tiling)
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
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.stageManager]
        let flow = fixture.begin()

        flow.choose(.tiling)
        flow.permissionsChanged()

        XCTAssertEqual(flow.step, .ready)
        XCTAssertEqual(flow.obstacles, [.stageManager])
        XCTAssertEqual(fixture.starts, 0)

        flow.arrangeWindows()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(flow.step, .focus)
    }

    func testOnlyAMissingPermissionAsksPeopleWhoKnowOmniWM() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.permissions.accessibility = false
        fixture.obstacles = [.sharedSpaces, .stageManager]
        let flow = fixture.begin(.permissionsOnly)
        XCTAssertEqual(flow.step, .allow)

        fixture.permissions.accessibility = true
        flow.permissionsChanged()

        XCTAssertTrue(flow.obstacles.isEmpty)
        XCTAssertEqual(fixture.starts, 1)
        XCTAssertNil(fixture.welcome.flow)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testAPermissionThatComesBackStartsOnceAndShowsNothingAgain() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true
        fixture.permissions.accessibility = false
        fixture.playsLaunchAnimation = true
        let flow = fixture.begin(.permissionsOnly)
        let shown = fixture.shown.count

        fixture.permissions.accessibility = true
        flow.permissionsChanged()
        flow.permissionsChanged()

        XCTAssertEqual(fixture.starts, 1)
        XCTAssertEqual(fixture.shown.count, shown)
        fixture.finishLaunchOverlay()
        XCTAssertNil(fixture.welcome.flow)
    }

    func testSomethingInTheWayWaitsForThePersonAlsoWhenItIsOpenedAgain() {
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.obstacles = [.stageManager]
        let flow = WelcomeFlow(
            reason: .reopened, permissions: fixture.permissionsModel(), setup: WelcomeSetup(settings: fixture.settings)
        ) { [unowned fixture] in fixture.obstacles }
        flow.offersExtras = { false }

        flow.choose(.tiling)
        flow.permissionsChanged()
        XCTAssertEqual(flow.step, .ready)

        fixture.obstacles = []
        flow.permissionsChanged()
        XCTAssertEqual(flow.step, .ready)
        flow.arrangeWindows()
        XCTAssertEqual(flow.step, .focus)
    }

    func testTheCloseButtonDoesWhatEachPageSuggests() throws {
        for step in [WelcomeStep.choose, .quick, .allow, .extras, .read] {
            let fixture = WelcomeFixture()
            defer { fixture.cleanup() }
            if step == .extras { fixture.permissions.features = [] }
            let flow = fixture.begin()
            switch step {
            case .quick: flow.openQuickSetup()
            case .allow:
                fixture.permissions.accessibility = false
                flow.choose(.tiling)
                flow.ask()
            case .extras: flow.choose(.tiling)
            case .read:
                flow.arrange(.tiling)
                flow.endPractice()
                flow.next()
            default: break
            }
            XCTAssertEqual(flow.step, step)

            let window = try XCTUnwrap(fixture.shown.last { !($0 is NSPanel) })
            try XCTUnwrap(window.standardWindowButton(.closeButton)).performClick(nil)

            let runs = step == .read
            XCTAssertEqual(fixture.quits, runs ? 0 : 1, "\(step)")
            XCTAssertEqual(fixture.starts, runs ? 1 : 0, "\(step)")
            XCTAssertEqual(fixture.welcome.isVisible, !runs, "\(step)")
        }
    }

    func testSkippingChangesNothing() {
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
        defer { fixture.cleanup() }
        fixture.runtimeState.welcomePresented = true

        fixture.finishLaunchOverlay()

        XCTAssertTrue(fixture.shown.isEmpty)
        XCTAssertNotNil(fixture.delegate.monitorSetupEvaluationTask)
    }

    func testTheDisplayGuideWaitsUntilTheWelcomeCloses() throws {
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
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
        let fixture = WelcomeFixture()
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
