// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptLaunchCaptureHostTests: XCTestCase {
    func testMalformedCaptureArgumentsReportTheirSourceLine() async throws {
        let invalid = [
            "omniwm.launch({}, function() end)",
            "omniwm.launch({ '/usr/bin/true' }, false)",
            "omniwm.launch({ '/usr/bin/true', 'nul\\0byte' }, function() end)",
            "omniwm.launch({ '/usr/bin/true' }, function() end, { reads = { 'unknownRead' } })"
        ]
        let loader = ConfigScriptLoader()
        for statement in invalid {
            let lines = ["omniwm.command('Bad capture', function()", statement, "end)"]
            let loaded = try await loader.evaluate(Data(lines.joined(separator: "\n").utf8), hyperMask: 0)
            let generation = try XCTUnwrap(loaded.generation)
            let function = try XCTUnwrap(loaded.namedCommands.first?.function)
            do {
                _ = try await generation.invoke(function: function, context: ConfigScriptContext())
                XCTFail("Accepted malformed capture \(statement)")
            } catch {
                let line = try XCTUnwrap(lines.firstIndex(of: statement)) + 1
                XCTAssertEqual(error.line, line, error.message)
            }
        }
    }

    func testCaptureReferencesAreReturnedWhenInvocationOrActionBudgetFails() async throws {
        let capacity = Int(OMNI_CONFIG_COMMAND_LIMIT)
        let source = """
        local function stage(count)
            for i = 1, count do
                omniwm.launch({ '/usr/bin/true', tostring(i) }, function() end)
            end
        end
        omniwm.command('Lua failure', function()
            stage(\(capacity))
            error('the invocation failed')
        end)
        omniwm.command('Effect limit', function() stage(\(capacity + 1)) end)
        omniwm.command('Capacity', function() stage(\(capacity)) end)
        """
        let loaded = try await ConfigScriptLoader().evaluate(Data(source.utf8), hyperMask: 0)
        let generation = try XCTUnwrap(loaded.generation)
        for name in ["Lua failure", "Effect limit"] {
            let function = try command(name, in: loaded)
            do {
                _ = try await generation.invoke(function: function, context: ConfigScriptContext())
                XCTFail("An incomplete invocation staged its launches")
            } catch {
                XCTAssertNotNil(error.line)
            }
        }

        let function = try command("Capacity", in: loaded)
        for _ in [false, true] {
            let staged = try await generation.invoke(function: function, context: ConfigScriptContext())
            XCTAssertEqual(staged.commands.count, capacity)
            XCTAssertEqual(staged.launchCaptureMask.nonzeroBitCount, capacity)
            for (index, dispatch) in staged.commands.enumerated() {
                guard case let .launchCapture(launch) = dispatch.operation else {
                    XCTFail("The capturing form did not stage its distinct action")
                    continue
                }
                XCTAssertEqual(launch.argv, ["/usr/bin/true", String(index + 1)])
                await generation.releaseLaunch(reference: launch.reference)
            }
        }
    }

    private func command(_ name: String, in loaded: ConfigScriptEvaluation) throws -> Int {
        try XCTUnwrap(loaded.namedCommands.first { $0.name == name }?.function)
    }
}
