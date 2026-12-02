// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMScriptHost
import XCTest

@MainActor
final class ConfigScriptGeometryQueueTests: XCTestCase {
    private struct Sample {
        let kind: ConfigScriptEventKind
        let token: WindowToken
        let previous: CGRect
        let frame: CGRect
        var matchesFilter = true

        var key: String {
            "\(kind.rawValue):\(token.windowId)"
        }
    }

    func testMissedCountsOnlyUnreadReplacementsForTheSameKindAndToken() async throws {
        let fixture = try ConfigScriptCallbackQueueTests.Fixture(test: self)
        defer { fixture.controller.stopConfigScript() }
        let session = fixture.controller.scriptSession
        let frames = (initial: CGRect(x: 20, y: 30, width: 600, height: 400), moveBy: CGFloat(12), growBy: CGFloat(40))
        let first = WindowToken(pid: getpid(), windowId: Int(getpid()))
        let other = WindowToken(pid: first.pid, windowId: first.windowId + 1)
        let moved = frames.initial.offsetBy(dx: frames.moveBy, dy: 0)
        let movedAgain = moved.offsetBy(dx: frames.moveBy, dy: 0)
        let resized = CGRect(
            origin: moved.origin,
            size: CGSize(width: moved.width + frames.growBy, height: moved.height)
        )
        let accepted = "test.geometry.accepted"
        let batches: [[Sample]] = [[
            .init(kind: .windowMoved, token: first, previous: frames.initial, frame: moved),
            .init(kind: .windowMoved, token: other, previous: frames.initial, frame: moved),
            .init(kind: .windowResized, token: first, previous: moved, frame: resized),
            .init(kind: .windowMoved, token: first, previous: moved, frame: movedAgain),
            .init(kind: .windowMoved, token: first, previous: movedAgain, frame: frames.initial, matchesFilter: false)
        ], [
            .init(kind: .windowMoved, token: first, previous: movedAgain, frame: frames.initial)
        ]]
        let expected = batches.flatMap { expectedValues($0, session: session.identity) }
        fixture.apply(try await fixture.load(source(accepted: accepted, expected: expected)))
        let observer = try XCTUnwrap(fixture.script.eventObservers)
        let queue = try XCTUnwrap(fixture.script.callbackQueue)
        let before = omni_config_vm_entry_count()
        for batch in batches {
            for sample in batch {
                observer.publishNative(sample.kind, .init(
                    id: .window(sample.token, session.identity, session.epoch),
                    bundleId: sample.matchesFilter ? accepted : "test.geometry.dropped",
                    edge: .geometry(frame: sample.frame, previousFrame: sample.previous, visibleFrame: nil)
                ))
            }
            observer.recordMissedMinimizations(batch.count)
            await queue.waitUntilParked()
            XCTAssertNil(fixture.script.diagnostic)
        }
        assertConfigVMEntries(UInt64(expected.count), since: before)
        let check = try XCTUnwrap(fixture.script.acceptedCommands.first)
        XCTAssertEqual(fixture.press(.configFunction(check.function)), .executed)
        await queue.waitUntilParked()
        XCTAssertNil(fixture.script.diagnostic)
    }

    private func expectedValues(_ batch: [Sample], session: ConfigScriptSession) -> [String] {
        let admitted = batch.filter(\.matchesFilter)
        let groups = Dictionary(grouping: admitted, by: \.key)
        var keys: Set<String> = []
        return admitted.compactMap { sample in
            guard keys.insert(sample.key).inserted, let group = groups[sample.key], let latest = group.last else {
                return nil
            }
            let id = ConfigScriptWindowID.string(sample.token, session: session)
            return "\(sample.kind.rawValue):\(id):\(Int(latest.previous.minX)):\(Int(latest.frame.minX)):\(Int(latest.frame.width)):\(group.count - 1)"
        }
    }

    private func source(accepted: String, expected: [String]) -> [String] {
        let kinds: [ConfigScriptEventKind] = [.windowMoved, .windowResized]
        return ["local wm, received = omniwm, {}"] + kinds.flatMap { kind in
            [
                "wm.on('\(kind.rawValue)', function(e)",
                "    assert(e.bundleId == '\(accepted)' and e.visibleFrame == nil)",
                "    table.insert(received, '\(kind.rawValue):' .. e.id .. ':' .. e.previousFrame.x .. ':' .. e.frame.x .. ':' .. e.frame.width .. ':' .. e.missed)",
                "end, { filter = { bundleId = '\(accepted)' } })"
            ]
        } + [
            "wm.command('Verify geometry', function() assert(table.concat(received, '|') == '\(expected.joined(separator: "|"))') end)"
        ]
    }
}
