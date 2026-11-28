// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

extension ConfigScriptDynamicTimerTests {
    private func install(
        in native: WMController, sleep: @escaping ConfigScriptTimerSleep
    ) -> ConfigScriptController {
        let script = ConfigScriptController(
            fileURL: native.settings.settingsFileURL.deletingLastPathComponent()
                .appendingPathComponent(ConfigScriptController.fileName),
            settings: native.settings, wmController: native, timerSleep: sleep,
            didChangeBindings: { [weak native] resolution in
                guard let native else { return }
                native.updateHotkeyBindings(native.settings.hotkeyBindings, scriptResolution: resolution)
            }
        )
        native.configScript = script
        return script
    }

    func testPaletteCommandCreatesATimerWithoutLoadTimeTimers() async throws {
        let fixture = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        let native = fixture.controller
        let sleeper = ManualSleeper()
        let script = install(in: native, sleep: { try await sleeper.sleep(for: $0) })
        defer { script.stop() }
        let name = "Start a reminder"
        let load = try await fixture.load([
            "omniwm.command('\(name)', function()",
            "    omniwm.timer({afterSeconds = \(reminder)}, function()",
            "        omniwm.dispatch(omniwm.cmd.switchWorkspace('\(fixture.destination)'))",
            "    end)",
            "end)"
        ])
        XCTAssertTrue(script.apply(load, hyperMask: native.settings.hyperKeyModifiers.carbonMask))
        XCTAssertTrue(sleeper.requestedDurations.isEmpty)
        let queue = try XCTUnwrap(script.callbackQueue)
        let item = try XCTUnwrap(CommandPaletteSearch.buildCommandItems(from: native).first { $0.spec.title == name })
        var environment = CommandPaletteEnvironment()
        environment.presentCommandFailure = { XCTFail($0) }
        let executor = CommandPaletteActionExecutor(
            environment: environment, focusSession: CommandPaletteFocusSession(environment: environment)
        )

        executor.perform(.command(native, item.spec.command, nil))
        await queue.waitUntilParked()

        XCTAssertNil(script.diagnostic)
        XCTAssertEqual(native.activeWorkspace()?.name, fixture.origin)
        sleeper.resumeNext()
        await queue.generation.waitForTimers()
        XCTAssertNil(script.diagnostic)
        XCTAssertEqual(native.activeWorkspace()?.name, fixture.destination)
        XCTAssertEqual(sleeper.requestedDurations, [.seconds(reminder)])
        XCTAssertEqual(sleeper.pendingCount, 0)
    }

    func testKeyAndReloadEventCanCreateTimersWithReads() async throws {
        let fixture = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        let native = fixture.controller
        let sleeper = ManualSleeper()
        let script = install(in: native, sleep: { try await sleeper.sleep(for: $0) })
        defer { script.stop() }
        let location = try storeLocation()
        let loader = ConfigScriptLoader(store: ConfigScriptStore(fileURL: location))
        let event = "config.reloaded"
        let mode = "timers"
        let key = "H"
        let source = """
        local function schedule(source)
            omniwm.timer({ afterSeconds = \(reminder) }, function(ctx)
                local found = false
                for _, workspace in ctx.workspaces or {} do
                    found = found or workspace.name == '\(fixture.origin)'
                end
                assert(found, 'expected a workspace in the timer snapshot')
                omniwm.store.set(source, true)
            end, { reads = { "workspaces" } })
        end
        omniwm.keymap.mode("\(mode)")
        omniwm.keymap.set("\(key)", function() schedule("\(key)") end, { mode = "\(mode)" })
        omniwm.on("\(event)", function() schedule("\(event)") end)
        """
        let mask = native.settings.hyperKeyModifiers.carbonMask
        let evaluation = try await loader.evaluate(Data(source.utf8), hyperMask: mask)
        XCTAssertTrue(script.apply(.init(versions: [:], result: .success(evaluation)), hyperMask: mask))
        let queue = try XCTUnwrap(script.callbackQueue)
        let center = native.hotkeys
        center.onCommand = { [weak native] invocation in
            guard let native else { return }
            XCTAssertEqual(CommandHandler.handleHotkeyInvocation(invocation, controller: native), .executed)
        }
        defer { center.onCommand = nil }
        let definition = try XCTUnwrap(center.namedKeyModes.modes.first { $0.name == mode })
        let index = try XCTUnwrap(center.namedKeyModes.index(of: definition.id))
        XCTAssertTrue(center.setKeyboardMode(.named(index), reconcileTap: false))
        let code = UInt32(kVK_ANSI_H)
        XCTAssertTrue(center.dispatchCommandKeyDown(keyCode: code, rawFlags: 0, isRepeat: false))
        XCTAssertTrue(center.releaseSuppressedKey(code))
        await queue.waitUntilParked()

        let sources = [key, event]
        for _ in sources { sleeper.resumeNext() }
        await queue.generation.waitForTimers()

        XCTAssertNil(script.diagnostic)
        XCTAssertEqual(sleeper.requestedDurations, sources.map { _ in .seconds(reminder) })
        let values = try JSONDecoder().decode([String: Bool].self, from: Data(contentsOf: location))
        XCTAssertEqual(values, Dictionary(uniqueKeysWithValues: sources.map { ($0, true) }))
    }

    func expectCompletion(
        _ expected: XCTestExpectation, file: StaticString = #filePath, line: UInt = #line
    ) async -> Bool {
        let outcome = await XCTWaiter.fulfillment(of: [expected], timeout: failureBound)
        XCTAssertEqual(outcome, .completed, file: file, line: line)
        return outcome == .completed
    }

    func joinCancelledTimers(_ generation: ConfigScriptGeneration, sleeper: ManualSleeper) async {
        let completed = expectation(description: "Cancelled timer jobs exited")
        let join = Task {
            await generation.waitForTimers()
            completed.fulfill()
        }
        let cancelled = await expectCompletion(completed)
        if !cancelled { sleeper.resumeNext() }
        await join.value
        XCTAssertEqual(sleeper.pendingCount, 0)
    }

    func testFailedReloadKeepsTheCreatedTimerUntilSuccessfulReplacementOrStop() async throws {
        for replacing in [false, true] {
            let fixture = try ConfigScriptCallbackQueueTests.Fixture(test: self)
            let native = fixture.controller
            let sleeper = ManualSleeper()
            let sleeping = expectation(description: "Created timer is waiting")
            let script = install(
                in: native,
                sleep: { try await sleeper.sleep(for: $0, onWaiting: { sleeping.fulfill() }) }
            )
            defer { script.stop() }
            let first = try await fixture.load([
                "omniwm.command('Start timer', function()",
                "    omniwm.timer({afterSeconds = \(minimum)}, function() error('retired timer fired') end)",
                "end)"
            ])
            let replacement = try await fixture.load(["omniwm.command('Replacement', function() end)"])
            let failed = ConfigScriptLoad(versions: [:], result: .failure(.init(line: nil, message: "rejected edit")))
            let mask = native.settings.hyperKeyModifiers.carbonMask
            XCTAssertTrue(script.apply(first, hyperMask: mask))
            let queue = try XCTUnwrap(script.callbackQueue)
            let function = try XCTUnwrap(script.acceptedCommands.first).function
            XCTAssertEqual(native.enqueueConfigFunction(function), .executed)
            await queue.waitUntilParked()
            guard await expectCompletion(sleeping) else { return }

            XCTAssertTrue(script.apply(failed, hyperMask: mask))
            XCTAssertTrue(script.callbackQueue === queue)
            XCTAssertEqual(sleeper.pendingCount, 1)
            let before = omni_config_vm_entry_count()
            if replacing {
                XCTAssertTrue(script.apply(replacement, hyperMask: mask))
            } else {
                script.stop()
            }
            await joinCancelledTimers(queue.generation, sleeper: sleeper)
            assertConfigVMEntries(0, since: before)
            XCTAssertEqual(sleeper.requestedDurations, [.seconds(minimum)])
        }
    }
}
