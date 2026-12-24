// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteRunningActionTests: XCTestCase {
    private final class State {
        var terminated = false
        var terminationAccepted = true
        var terminateCalls = 0
        var hideCalls = 0
        var opens = 0
        var failures: [String] = []
        var onSleep: () -> Void = {}
    }

    private let url = URL(fileURLWithPath: "/Applications/Example.app")

    private func item(_ url: URL? = nil) -> LauncherApplicationResult {
        LauncherApplicationResult(bundleURL: url ?? self.url, bundleIdentifier: "example.app", displayName: "Example")
    }

    private func application(
        _ state: State,
        url: URL? = URL(fileURLWithPath: "/Applications/Example.app"),
        identifier: String? = "example.app",
        pid: pid_t = 42,
        regular: Bool = true
    ) -> CommandPaletteRunningAction.Application {
        CommandPaletteRunningAction.Application(
            pid: pid, bundleURL: url, bundleIdentifier: identifier, isRegular: regular,
            isTerminated: { state.terminated },
            hide: { state.hideCalls += 1
                return true
            },
            terminate: { state.terminateCalls += 1
                return state.terminationAccepted
            }
        )
    }

    private func runtime(_ state: State, _ app: CommandPaletteRunningAction.Application)
        -> CommandPaletteRunningAction.Runtime
    {
        CommandPaletteRunningAction.Runtime(
            application: { _ in app }, ownPID: 1, ownBundleIdentifier: "example.omniwm",
            sleep: { state.onSleep() }
        )
    }

    private func environment(_ state: State) -> CommandPaletteEnvironment {
        var environment = CommandPaletteEnvironment()
        environment.openApplication = { _, completion in state.opens += 1
            completion(nil)
        }
        environment.presentCommandFailure = { state.failures.append($0) }
        return environment
    }

    func testEligibilityRequiresExactSafeRunningApplication() {
        let state = State()
        func actions(_ app: CommandPaletteRunningAction.Application) -> [CommandPaletteRunningAction] {
            CommandPaletteRunningAction.available(for: item(), runtime: runtime(state, app))
        }
        XCTAssertEqual(actions(application(state)), [.hide, .quit, .restart])
        XCTAssertEqual(actions(application(state, url: URL(fileURLWithPath: "/Other/Example.app"))), [])
        XCTAssertEqual(actions(application(state, pid: 1)), [])
        XCTAssertEqual(actions(application(state, identifier: "example.omniwm")), [])
        XCTAssertEqual(actions(application(state, identifier: "com.apple.finder")), [])
        XCTAssertEqual(actions(application(state, regular: false)), [])
        state.terminated = true
        XCTAssertEqual(actions(application(state)), [])
        state.terminated = false
        let systemURL = URL(fileURLWithPath: "/System/Library/CoreServices/Test.app")
        let system = application(state, url: systemURL)
        XCTAssertEqual(CommandPaletteRunningAction.available(
            for: item(systemURL), runtime: runtime(state, system)
        ), [])
    }

    func testExecutionRevalidatesAndDoesNotTargetReplacementByIdentifier() async {
        let state = State()
        let other = application(state, url: URL(fileURLWithPath: "/Other/Example.app"))
        await CommandPaletteRunningAction.quit.perform(
            on: item(), environment: environment(state), runtime: runtime(state, other)
        )
        XCTAssertEqual(state.terminateCalls, 0)
        XCTAssertEqual(state.failures.count, 1)
    }

    func testRestartOpensOnlyAfterTermination() async {
        let state = State()
        let app = application(state)
        state.onSleep = { state.terminated = true }
        await CommandPaletteRunningAction.restart.perform(
            on: item(), environment: environment(state), runtime: runtime(state, app)
        )
        XCTAssertEqual(state.terminateCalls, 1)
        XCTAssertEqual(state.opens, 1)
        XCTAssertTrue(state.failures.isEmpty)
    }

    func testRestartDoesNotOpenWhenQuitIsRejectedOrCancelled() async {
        let state = State()
        let app = application(state)
        let runtime = runtime(state, app)
        state.terminationAccepted = false
        await CommandPaletteRunningAction.restart.perform(on: item(), environment: environment(state), runtime: runtime)
        XCTAssertEqual(state.opens, 0)
        XCTAssertEqual(state.failures.count, 1)
        state.terminationAccepted = true
        await CommandPaletteRunningAction.restart.perform(on: item(), environment: environment(state), runtime: runtime)
        XCTAssertEqual(state.opens, 0)
        XCTAssertEqual(state.failures.count, 2)
    }
}
