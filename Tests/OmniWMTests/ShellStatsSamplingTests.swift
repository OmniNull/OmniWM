// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

@MainActor
final class ShellStatsSamplingTests: XCTestCase {
    private final class Deliveries {
        var data: [ShellWidgetData] = []
    }

    private final class Script<Value: Sendable>: Sendable {
        private let state: Mutex<(values: [Value], reads: Int)>
        private let mainReads = Mutex(0)

        init(_ values: [Value]) {
            state = Mutex((values, 0))
        }

        var reads: Int {
            state.withLock { $0.reads }
        }

        var readsOnMain: Int {
            mainReads.withLock { $0 }
        }

        func next() -> Value {
            if Thread.isMainThread { mainReads.withLock { $0 += 1 } }
            return state.withLock { state in
                let value = state.values[min(state.reads, state.values.count - 1)]
                state.reads += 1
                return value
            }
        }
    }

    private func feed(
        stats: ShellStatsReaders,
        deliveries: Deliveries,
        changed: AsyncStream<Void>.Continuation
    ) -> ShellDataFeed {
        let feed = ShellDataFeed(stats: stats, deliver: {
            deliveries.data.append($0)
            changed.yield()
        })
        feed.start()
        return feed
    }

    func testTheNetworkIsReadOffTheMainThreadWithTheSameRates() async throws {
        let first = (received: UInt64(4_000), sent: UInt64(1_000))
        let second = (received: first.received + 9_000, sent: first.sent + 3_000)
        let times: [TimeInterval] = [100, 103]
        let counters = Script([first, second].map { Optional($0) })
        let clock = Script(times)
        let stats = ShellStatsReaders(uptime: { clock.next() }, network: { counters.next() })
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = feed(stats: stats, deliveries: deliveries, changed: changed)
        defer { feed.stop() }

        let network = ShellDataKey.network.bit
        feed.setDemand(network, cadence: .of([]))
        feed.sampleSystem()
        await changes.wait { deliveries.data.contains { $0.network != nil } }

        let elapsed = times[1] - times[0]
        let rate = try XCTUnwrap(deliveries.data.first { $0.network != nil }?.network)
        XCTAssertEqual(rate.down, (Double(second.received - first.received) / elapsed).rounded())
        XCTAssertEqual(rate.up, (Double(second.sent - first.sent) / elapsed).rounded())
        XCTAssertEqual(counters.reads, times.count)
        XCTAssertEqual(counters.readsOnMain, 0)
    }
}
