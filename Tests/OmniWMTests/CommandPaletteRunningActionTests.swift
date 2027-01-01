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
        var bundleURL: URL?
        var bundleIdentifier: String?
        var activationPolicy: NSApplication.ActivationPolicy = .regular
        var isTerminated = false
        var terminationAccepted = true
        var exitsDuringRequest = false
        var terminateCalls = 0
        var hideCalls = 0
        var opens: [URL] = []
        var failures: [String] = []

        init(_ item: LauncherApplicationResult) {
            bundleURL = item.bundleURL
            bundleIdentifier = item.bundleIdentifier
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
        XCTAssertEqual(CommandPaletteRunningAction.allCases, [.hide, .quit, .restart])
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
