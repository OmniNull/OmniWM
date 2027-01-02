// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteRunningActionTests: XCTestCase {
    private let item = LauncherApplicationResult(
        bundleURL: URL(fileURLWithPath: "/Applications/Example.app"),
        bundleIdentifier: "example.app", displayName: "Example"
    )

    @MainActor
    private final class Application: PaletteRunningApplication {
        var onExit: (@MainActor @Sendable () -> Void)?
        let ownPID: pid_t = 1
        let ownIdentifier = "example.omniwm"
        var processIdentifier: pid_t = 42
        var localizedName: String?
        var bundleURL: URL?
        var bundleIdentifier: String?
        var activationPolicy: NSApplication.ActivationPolicy = .regular
        var isTerminated = false
        var terminationAccepted = true
        var exitsDuringRequest = false
        var forceTerminationAccepted = true
        var forceQuitConfirmed = true
        var terminateCalls = 0
        var hideCalls = 0
        var forceTerminateCalls = 0
        var forceQuitConfirmations: [String] = []
        var opens: [URL] = []
        var failures: [String] = []

        init(_ item: LauncherApplicationResult) {
            bundleURL = item.bundleURL
            bundleIdentifier = item.bundleIdentifier
            localizedName = item.displayName
        }

        func hide() -> Bool {
            hideCalls += 1
            return true
        }

        func terminate() -> Bool {
            terminateCalls += 1
            if exitsDuringRequest { exitApplication() }
            return terminationAccepted
        }

        func forceTerminate() -> Bool {
            forceTerminateCalls += 1
            return forceTerminationAccepted
        }

        func observeTermination(_ onExit: @escaping @MainActor @Sendable () -> Void) -> () -> Void {
            self.onExit = onExit
            return { self.onExit = nil }
        }

        func exitApplication() {
            isTerminated = true
            onExit?()
        }

        var environment: CommandPaletteEnvironment {
            var environment = CommandPaletteEnvironment()
            environment.ownProcessIdentifier = { [ownPID] in ownPID }
            environment.ownBundleIdentifier = { [ownIdentifier] in ownIdentifier }
            environment.openApplication = { url, completion in
                self.opens.append(url)
                completion(nil)
            }
            environment.presentCommandFailure = { self.failures.append($0) }
            environment.confirmForceQuit = { name in
                self.forceQuitConfirmations.append(name)
                return self.forceQuitConfirmed
            }
            return environment
        }
    }

    func testEligibilityRequiresExactSafeRunningApplication() {
        let app = Application(item)
        let environment = app.environment
        func eligible() -> Bool {
            CommandPaletteRunningAction.eligible(app, for: item, environment: environment)
        }
        XCTAssertTrue(eligible())
        XCTAssertEqual(CommandPaletteRunningAction.allCases, [.hide, .quit, .restart, .forceQuit])
        app.bundleURL = URL(fileURLWithPath: "/Other/Example.app")
        XCTAssertFalse(eligible())
        app.bundleURL = item.bundleURL
        let pid = app.processIdentifier
        app.processIdentifier = app.ownPID
        XCTAssertFalse(eligible())
        app.processIdentifier = pid
        app.bundleIdentifier = app.ownIdentifier
        XCTAssertFalse(eligible())
        app.bundleIdentifier = "com.apple.finder"
        XCTAssertFalse(eligible())
        app.bundleIdentifier = item.bundleIdentifier
        app.activationPolicy = .accessory
        XCTAssertTrue(eligible())
        app.activationPolicy = .prohibited
        XCTAssertFalse(eligible())
        app.activationPolicy = .regular
        app.isTerminated = true
        XCTAssertFalse(eligible())
        app.isTerminated = false
        XCTAssertTrue(eligible())
        let system = LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: "/System/Library/CoreServices/Test.app"),
            bundleIdentifier: item.bundleIdentifier, displayName: item.displayName
        )
        app.bundleURL = system.bundleURL
        XCTAssertFalse(CommandPaletteRunningAction.eligible(app, for: system, environment: environment))
    }

    func testMenuBarAppsGetQuitRestartAndForceQuitWithoutHide() {
        let app = Application(item)
        func available() -> [CommandPaletteRunningAction] {
            CommandPaletteRunningAction.allCases.filter { $0.isAvailable(for: app) }
        }
        XCTAssertEqual(available(), [.hide, .quit, .restart, .forceQuit])
        app.activationPolicy = .accessory
        XCTAssertEqual(available(), [.quit, .restart, .forceQuit])
        CommandPaletteRunningAction.hide.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.hideCalls, 0)
        XCTAssertEqual(app.terminateCalls, 0)
        XCTAssertEqual(app.failures, ["The application is no longer available for this action."])
        CommandPaletteRunningAction.quit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.terminateCalls, 1)
        XCTAssertEqual(app.failures.count, 1)
    }

    func testForceQuitAsksFirstAndReportsFailure() {
        let app = Application(item)
        app.forceQuitConfirmed = false
        CommandPaletteRunningAction.forceQuit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.forceQuitConfirmations, ["Example"])
        XCTAssertEqual(app.forceTerminateCalls, 0)
        XCTAssertEqual(app.terminateCalls, 0)
        XCTAssertTrue(app.failures.isEmpty)
        app.forceQuitConfirmed = true
        app.forceTerminationAccepted = false
        CommandPaletteRunningAction.forceQuit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.forceQuitConfirmations, ["Example", "Example"])
        XCTAssertEqual(app.forceTerminateCalls, 1)
        XCTAssertEqual(app.terminateCalls, 0)
        XCTAssertEqual(app.failures, ["Could not force quit Example."])
        let saved = LauncherApplicationResult(
            bundleURL: item.bundleURL, bundleIdentifier: item.bundleIdentifier, displayName: "Another App"
        )
        for (localized, expected) in [("Real Name", "Real Name"), ("", "Example"), (nil, "Example")] {
            app.localizedName = localized
            CommandPaletteRunningAction.forceQuit.perform(on: saved, app: app, environment: app.environment)
            XCTAssertEqual(app.forceQuitConfirmations.last, expected)
            XCTAssertEqual(app.failures.last, "Could not force quit \(expected).")
        }
        let (calls, failures) = (app.forceTerminateCalls, app.failures)
        app.forceTerminationAccepted = true
        CommandPaletteRunningAction.forceQuit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.forceTerminateCalls, calls + 1)
        XCTAssertEqual(app.failures, failures)
        app.exitApplication()
        XCTAssertTrue(app.opens.isEmpty)
    }

    func testForceQuitRefusesTargetThatChangesDuringConfirmation() {
        let changes: [(name: String, apply: (Application) -> Void)] = [
            ("it quit", { $0.isTerminated = true }),
            ("another copy took its place", { $0.bundleURL = URL(fileURLWithPath: "/Other/Example.app") }),
            ("it became a background process", { $0.activationPolicy = .prohibited })
        ]
        for change in changes {
            let app = Application(item)
            var environment = app.environment
            environment.confirmForceQuit = { _ in
                change.apply(app)
                return true
            }

            CommandPaletteRunningAction.forceQuit.perform(on: item, app: app, environment: environment)

            XCTAssertEqual(app.forceTerminateCalls, 0, change.name)
            XCTAssertEqual(app.failures, ["The application is no longer available for this action."], change.name)
        }
    }

    func testExecutionRevalidatesAndDoesNotTargetReplacementByIdentifier() {
        let app = Application(item)
        app.bundleURL = URL(fileURLWithPath: "/Other/Example.app")
        CommandPaletteRunningAction.quit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.terminateCalls, 0)
        XCTAssertEqual(app.failures.count, 1)
    }

    func testHideAndQuitDoNotScheduleARestart() {
        let app = Application(item)
        CommandPaletteRunningAction.hide.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.hideCalls, 1)
        XCTAssertEqual(app.terminateCalls, 0)
        CommandPaletteRunningAction.quit.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.terminateCalls, 1)
        app.exitApplication()
        XCTAssertTrue(app.opens.isEmpty)
        XCTAssertTrue(app.failures.isEmpty)
    }

    func testRestartOpensOnlyAfterTermination() {
        let app = Application(item)
        weak let pending = CommandPaletteRunningAction.restart.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.terminateCalls, 1)
        XCTAssertNotNil(pending)
        XCTAssertNotNil(app.onExit)
        let other = Application(item)
        other.exitApplication()
        XCTAssertTrue(app.opens.isEmpty)
        app.exitApplication()
        XCTAssertNil(app.onExit)
        XCTAssertNil(pending)
        app.exitApplication()
        XCTAssertEqual(app.opens, [item.bundleURL])
        XCTAssertTrue(app.failures.isEmpty)
    }

    func testRestartHandlesTerminationDuringQuitRequest() {
        let app = Application(item)
        app.exitsDuringRequest = true
        CommandPaletteRunningAction.restart.perform(on: item, app: app, environment: app.environment)
        XCTAssertEqual(app.opens, [item.bundleURL])
        XCTAssertTrue(app.failures.isEmpty)
    }

    func testExitAtDeadlineWinsEvenBeforeTheCallbackRuns() throws {
        let app = Application(item)
        let request = try XCTUnwrap(CommandPaletteRunningAction.restart.perform(
            on: item, app: app, environment: app.environment
        ))
        let delayedExit = try XCTUnwrap(app.onExit)
        app.isTerminated = true
        request.finish()
        delayedExit()
        XCTAssertNil(app.onExit)
        XCTAssertEqual(app.opens, [item.bundleURL])
        XCTAssertTrue(app.failures.isEmpty)
    }

    func testRestartDoesNotOpenWhenQuitIsRejectedOrCancelled() throws {
        let app = Application(item)
        app.terminationAccepted = false
        XCTAssertNil(CommandPaletteRunningAction.restart.perform(on: item, app: app, environment: app.environment))
        XCTAssertTrue(app.opens.isEmpty)
        XCTAssertEqual(app.failures.count, 1)
        app.terminationAccepted = true
        let request = try XCTUnwrap(CommandPaletteRunningAction.restart.perform(
            on: item, app: app, environment: app.environment
        ))
        let lateCallback = try XCTUnwrap(app.onExit)
        request.finish()
        XCTAssertNil(app.onExit)
        app.exitApplication()
        lateCallback()
        XCTAssertTrue(app.opens.isEmpty)
        XCTAssertEqual(app.failures.count, 2)
    }
}
