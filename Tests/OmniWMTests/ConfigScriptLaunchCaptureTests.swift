// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptLaunchCaptureTests: XCTestCase {
    func testFailedReloadKeepsTheChildAndCompletionCapturesTheCurrentWorkspace() async throws {
        let fixture = try Fixture(self)
        let control = try LauncherCaptureControl()
        let code: Int32 = 19
        let capture = "Capture result"
        let move = "Move while the process is held"
        let completed = "capture.completed"
        let arguments = LauncherCaptureTestSupport.luaArguments(try control.holdCommand(code: code))
        try await fixture.load("""
        omniwm.command('\(capture)', function(initial)
            assert(initial.workspace == '\(fixture.origin)')
            omniwm.launch(\(arguments), function(result, ctx)
                assert(result.status == 'exited' and result.code == \(code))
                assert(ctx.workspace == '\(fixture.destination)' and ctx ~= initial)
                local found = false
                for _, workspace in ctx.workspaces or {} do
                    found = found or workspace.name == '\(fixture.destination)'
                end
                assert(found)
                omniwm.store.set('\(completed)', true)
            end, { reads = { 'workspaces' } })
        end)
        \(fixture.moveCommand(move))
        """)
        fixture.press(capture)
        let child = try await control.waitForChild()
        let queue = try fixture.queue
        fixture.rejectReload()
        XCTAssertIdentical(fixture.script.callbackQueue, queue)
        XCTAssertEqual(fixture.script.activeLaunchCount, 1)
        XCTAssertEqual(kill(child, 0), 0)

        fixture.press(move)
        try await fixture.park()
        XCTAssertEqual(fixture.controller.activeWorkspace()?.name, fixture.destination)
        XCTAssertEqual(fixture.script.activeLaunchCount, 1)

        try control.release()
        try await fixture.finishJobs()
        XCTAssertEqual(try fixture.saved([String: Bool].self), [completed: true])
        LauncherCaptureTestSupport.assertReaped(child)
    }

    func testSuccessfulReloadAndStopSuppressCompletionAndReapTheChild() async throws {
        for replace in [true, false] {
            let fixture = try Fixture(self)
            let control = try LauncherCaptureControl()
            let capture = "Retired capture"
            let arguments = LauncherCaptureTestSupport.luaArguments(try control.holdCommand())
            try await fixture.load("""
            omniwm.command('\(capture)', function()
                omniwm.launch(\(arguments), function() error('a retired capture delivered') end)
            end)
            """)
            fixture.press(capture)
            let child = try await control.waitForChild()
            try await fixture.park()
            let replacement = try await fixture.prepare("omniwm.command('Replacement', function() end)")
            let before = omni_config_vm_entry_count()
            if replace {
                fixture.apply(replacement)
            } else {
                fixture.script.stop()
            }
            XCTAssertEqual(fixture.script.activeLaunchCount, 1)
            try await fixture.finishJobs()
            assertConfigVMEntries(0, since: before)
            XCTAssertNil(fixture.script.diagnostic)
            LauncherCaptureTestSupport.assertReaped(child)
        }
    }

    func testAdmittedExpiryDeliversTimedOutAndReleasesTheSlot() async throws {
        let fixture = try Fixture(self)
        let control = try LauncherCaptureControl()
        let expiry = LauncherExpiry()
        fixture.script.launchExpiry = { expiry }
        let capture = "Expire captured launch"
        let key = "terminal.status"
        let arguments = LauncherCaptureTestSupport.luaArguments(try control.holdCommand())
        try await fixture.load("""
        omniwm.command('\(capture)', function()
            omniwm.launch(\(arguments), function(result)
                assert(result.code == nil and result.signal == nil and result.error ~= nil)
                omniwm.store.set('\(key)', result.status)
            end)
        end)
        """)
        fixture.press(capture)
        let child = try await control.waitForChild()
        expiry.fire()
        try await fixture.finishJobs()
        XCTAssertEqual(try fixture.saved([String: String].self), [key: "timed-out"])
        XCTAssertNil(fixture.script.diagnostic)
        XCTAssertEqual(fixture.script.activeLaunchCount, 0)
        LauncherCaptureTestSupport.assertReaped(child)
    }

    func testFullCaptureCapRefusesBeforeResolutionAndOtherCommandsStillRun() async throws {
        let fixture = try Fixture(self)
        let limit = ConfigScriptLaunchJobs.limit
        let controls = try (0 ..< limit).map { _ in try LauncherCaptureControl() }
        let names = controls.indices.map { "Held child \($0)" }
        let refused = "Refused capture"
        let progress = "Move with every slot held"
        let invalid = UUID().uuidString
        let commands = try zip(names, controls).map { name, control in
            let arguments = LauncherCaptureTestSupport.luaArguments(try control.holdCommand())
            return """
            omniwm.command('\(name)', function()
                omniwm.launch(\(arguments), function(result) assert(result.status == 'exited') end)
            end)
            """
        }
        try await fixture.load((commands + [
            """
            omniwm.command('\(refused)', function()
                omniwm.launch({ '\(invalid)' }, function() error('refused launch delivered') end)
                omniwm.dispatch(omniwm.cmd.switchWorkspace('\(fixture.destination)'))
            end)
            """,
            fixture.moveCommand(progress)
        ]).joined(separator: "\n"))
        for name in names { fixture.press(name) }
        var children: [pid_t] = []
        for control in controls { children.append(try await control.waitForChild()) }
        XCTAssertEqual(fixture.script.activeLaunchCount, limit)

        fixture.press(refused)
        try await fixture.park()
        let diagnostic = try XCTUnwrap(fixture.script.diagnostic)
        XCTAssertTrue(diagnostic.contains("capture limit of \(limit) jobs"), diagnostic)
        XCTAssertEqual(fixture.controller.activeWorkspace()?.name, fixture.origin)

        fixture.press(progress)
        try await fixture.park()
        XCTAssertEqual(fixture.controller.activeWorkspace()?.name, fixture.destination)
        XCTAssertEqual(fixture.script.activeLaunchCount, limit)
        for control in controls { try control.release() }
        try await fixture.finishJobs()
        for pid in children { LauncherCaptureTestSupport.assertReaped(pid) }
    }

    func testReservedResultCanEnterWhenTheNormalPressQueueIsFull() async throws {
        let fixture = try Fixture(self)
        let capture = "Reserve completion"
        let fill = "Fill normal queue"
        let completed = "reserved.completed"
        let code: Int32 = 23
        let command = try LauncherCaptureTestSupport.command(["literal", String(code), String(UInt8.max)])
        let arguments = LauncherCaptureTestSupport.luaArguments(command)
        try await fixture.load("""
        omniwm.command('\(capture)', function()
            omniwm.launch(\(arguments), function(result)
                assert(result.status == 'exited' and result.code == \(code))
                assert(result.stderr == string.char(\(UInt8.max)) and result.stdout == '')
                omniwm.store.set('\(completed)', true)
            end)
        end)
        omniwm.command('\(fill)', function() end)
        """)
        let queue = try fixture.queue
        let reference = try fixture.function(capture)
        let staged = try await queue.generation.invoke(function: reference, context: ConfigScriptContext())
        guard case let .launchCapture(request)? = staged.batch?.first?.operation else {
            return XCTFail("The launch did not reserve a result callback")
        }
        let result = try await CaptureRun(command).result()

        for _ in 0 ..< ConfigScriptCallbackQueue.capacity { fixture.press(fill) }
        XCTAssertFalse(queue.hasCapacity)
        queue.enqueueLaunchDelivery(ConfigScriptLaunchDelivery(
            id: 0, callback: ConfigScriptLaunchCallback(
                reference: request.reference, reads: request.reads, origin: .chain(ConfigScriptLaunchChain())
            ), result: result
        ), controller: fixture.controller)
        XCTAssertFalse(queue.hasCapacity)
        try await fixture.park()
        XCTAssertTrue(queue.hasCapacity)
        XCTAssertEqual(try fixture.saved([String: Bool].self), [completed: true])
        XCTAssertNil(fixture.script.diagnostic)
    }

    func testRepeatedLaunchFailuresChargeOneChainAndRefusalStopsItsLaterEffects() async throws {
        let fixture = try Fixture(self)
        let clock = ConfigScriptTimerRearmFixture.Clock()
        fixture.script.launchBurstNow = { clock.now() }
        let name = "Start bounded result chain"
        let limit = ConfigScriptEventFeedback.launchLimit
        let count = "chain.results"
        let missing = UUID().uuidString
        try await fixture.load("""
        local completed = 0
        local function next(result)
            assert(result.status == 'launch-failed')
            completed += 1
            omniwm.store.set('\(count)', completed)
            omniwm.launch({ '\(missing)' }, next)
            if completed == \(limit) then
                omniwm.dispatch(omniwm.cmd.switchWorkspace('\(fixture.destination)'))
            end
        end
        omniwm.command('\(name)', function() omniwm.launch({ '\(missing)' }, next) end)
        """)
        fixture.press(name)
        try await fixture.park()
        try await fixture.finishJobs()
        XCTAssertEqual(try fixture.saved([String: Int].self), [count: limit])
        XCTAssertEqual(fixture.controller.activeWorkspace()?.name, fixture.origin)
        let diagnostic = try XCTUnwrap(fixture.script.diagnostic)
        XCTAssertTrue(diagnostic.contains("limit of \(limit)"), diagnostic)
    }
}

extension ConfigScriptLaunchCaptureTests {
    @MainActor
    private struct Fixture {
        let base: ConfigScriptCallbackQueueTests.Fixture
        let location: URL
        let loader: ConfigScriptLoader

        var controller: WMController {
            base.controller
        }

        var script: ConfigScriptController {
            base.script
        }

        var origin: String {
            base.origin
        }

        var destination: String {
            base.destination
        }

        var queue: ConfigScriptCallbackQueue {
            get throws { try XCTUnwrap(script.callbackQueue) }
        }

        init(_ test: XCTestCase) throws {
            base = try ConfigScriptCallbackQueueTests.Fixture(test: test)
            let directory = base.controller.settings.settingsFileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            location = directory.appendingPathComponent("capture-store.json")
            loader = ConfigScriptLoader(store: ConfigScriptStore(fileURL: location))
            let script = base.script
            test.addTeardownBlock { @MainActor in script.stop() }
        }

        func prepare(_ source: String) async throws -> ConfigScriptEvaluation {
            try await loader.evaluate(
                Data(source.utf8), hyperMask: controller.settings.hyperKeyModifiers.carbonMask
            )
        }

        func apply(_ result: ConfigScriptEvaluation) {
            base.apply(ConfigScriptLoad(versions: [:], result: .success(result)))
        }

        func load(_ source: String) async throws {
            apply(try await prepare(source))
        }

        func rejectReload() {
            base.apply(ConfigScriptLoad(versions: [:], result: .failure(
                ConfigScriptError(line: nil, message: "Rejected replacement.")
            )))
        }

        func function(_ name: String) throws -> Int {
            try XCTUnwrap(script.acceptedCommands.first { $0.name == name }?.function)
        }

        func press(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
            do {
                let id = try function(name)
                XCTAssertEqual(base.press(.configFunction(id)), .executed, file: file, line: line)
            } catch {
                XCTFail("Failed to find \(name): \(error)", file: file, line: line)
            }
        }

        func moveCommand(_ name: String) -> String {
            """
            omniwm.command('\(name)', function()
                omniwm.dispatch(omniwm.cmd.switchWorkspace('\(destination)'))
            end)
            """
        }

        func saved<T: Decodable>(_ type: T.Type) throws -> T {
            try JSONDecoder().decode(type, from: Data(contentsOf: location))
        }

        func park(file: StaticString = #filePath, line: UInt = #line) async throws {
            let queue = try queue
            try await expect(
                "The callback queue parked", operation: { await queue.waitUntilParked() }, file: file, line: line
            )
        }

        func finishJobs(file: StaticString = #filePath, line: UInt = #line) async throws {
            let script = script
            try await expect(
                "Capture jobs released their children and completions",
                operation: { await script.waitUntilLaunchesIdle() }, file: file, line: line
            )
        }

        private func expect(
            _ description: String, operation: @escaping @MainActor () async -> Void,
            file: StaticString, line: UInt
        ) async throws {
            let completed = XCTestExpectation(description: description)
            let task = Task { @MainActor in
                await operation()
                completed.fulfill()
            }
            let outcome = await XCTWaiter.fulfillment(of: [completed], timeout: failureBound)
            XCTAssertEqual(outcome, .completed, file: file, line: line)
            guard outcome == .completed else {
                task.cancel()
                script.stop()
                throw CancellationError()
            }
            await task.value
        }
    }
}
