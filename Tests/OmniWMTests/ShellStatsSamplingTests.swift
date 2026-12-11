// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

private struct RateStep {
    let down: Double
    let up: Double

    var rate: ShellNetworkRate {
        ShellNetworkRate(down: down, up: up)
    }

    var doubled: ShellNetworkRate {
        ShellNetworkRate(down: 2 * down, up: 2 * up)
    }

    var tripled: ShellNetworkRate {
        ShellNetworkRate(down: 3 * down, up: 3 * up)
    }
}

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

    private static func interfaces(_ counters: [(received: UInt64, sent: UInt64)]) -> [ShellInterfaceBytes] {
        counters.enumerated().map { ShellInterfaceBytes(
            index: $0.offset + 1,
            received: $0.element.received,
            sent: $0.element.sent
        ) }
    }

    private static func network(_ script: Script<[ShellInterfaceBytes]>)
        -> @Sendable (inout ShellNetworkScratch) -> Bool
    {
        { scratch in
            scratch.interfaces = script.next()
            return true
        }
    }

    func testTheNetworkIsReadOffTheMainThreadWithTheSameRates() async throws {
        let first = (received: UInt64(4_000), sent: UInt64(1_000))
        let second = (received: first.received + 9_000, sent: first.sent + 3_000)
        let times: [TimeInterval] = [100, 103]
        let counters = Script([[first], [second]].map(Self.interfaces))
        let clock = Script(times)
        let stats = ShellStatsReaders(uptime: { clock.next() }, network: Self.network(counters))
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

    func testRisingNetworkCountersKeepTheRatesOfTheSummedCounters() {
        let step: TimeInterval = 2
        let samples: [[(received: UInt64, sent: UInt64)]] = [
            [(1_000, 500), (20_000, 7_000), (0, 0)],
            [(1_800, 900), (26_000, 9_500), (300, 40)],
            [(1_800, 960), (90_000, 12_000), (2_300, 41)]
        ]
        var meter = ShellNetworkMeter()
        var previous: (received: UInt64, sent: UInt64)?
        for (offset, counters) in samples.enumerated() {
            let reading = meter.measure(Self.interfaces(counters), at: TimeInterval(offset) * step)
            let total = counters.reduce((received: UInt64(0), sent: UInt64(0))) {
                ($0.received + $1.received, $0.sent + $1.sent)
            }
            XCTAssertEqual(reading.received, total.received)
            XCTAssertEqual(reading.sent, total.sent)
            if let previous {
                let legacy = ShellNetworkRate(
                    down: (Double(total.received &- previous.received) / step).rounded(),
                    up: (Double(total.sent &- previous.sent) / step).rounded()
                )
                XCTAssertEqual(reading.rate, legacy, "sample \(offset)")
            } else {
                XCTAssertNil(reading.rate)
            }
            previous = total
        }
    }

    func testFallingNetworkCountersNeverSpike() {
        let step: TimeInterval = 2
        let received: UInt64 = 6_000
        let sent: UInt64 = 1_000
        func grown(_ interface: ShellInterfaceBytes) -> ShellInterfaceBytes {
            ShellInterfaceBytes(
                index: interface.index,
                received: interface.received + received,
                sent: interface.sent + sent
            )
        }
        let growing = RateStep(down: Double(received) / step, up: Double(sent) / step)
        let wired = ShellInterfaceBytes(index: 4, received: 50_000, sent: 9_000)
        let tunnel = ShellInterfaceBytes(index: 9, received: 8_000_000, sent: 600_000)
        let truncated = UInt64(UInt32.max)
        let near = ShellInterfaceBytes(index: 12, received: truncated - received / 2, sent: truncated - sent / 2)
        var meter = ShellNetworkMeter()
        var time: TimeInterval = 0
        func measure(_ interfaces: [ShellInterfaceBytes]) -> ShellNetworkRate? {
            defer { time += step }
            return meter.measure(interfaces, at: time).rate
        }

        XCTAssertNil(measure([wired, tunnel, near]))
        let removed = [grown(wired), grown(near)]
        XCTAssertEqual(measure(removed), growing.doubled, "an interface that goes away adds nothing")

        let reset = ShellInterfaceBytes(index: tunnel.index, received: received, sent: sent)
        let rolled = ShellInterfaceBytes(index: near.index, received: received, sent: sent)
        XCTAssertEqual(
            measure([grown(removed[0]), rolled, reset]),
            growing.rate,
            "a reset or wrapped counter adds nothing"
        )

        let resumed = [grown(grown(removed[0])), grown(rolled), grown(reset)]
        XCTAssertEqual(measure(resumed), growing.tripled, "counters that rise again count again")
    }

    func testAFallingTotalDoesNotSpikeTheDeliveredRate() async throws {
        let step: TimeInterval = 2
        let wifi = ShellInterfaceBytes(index: 15, received: 70_000, sent: 30_000)
        let vpn = ShellInterfaceBytes(index: 31, received: 5_000_000_000, sent: 900_000_000)
        var later = wifi
        later.received += 12_000
        later.sent += 2_000
        let counters = Script([[wifi, vpn], [later]])
        let clock = Script([0, step])
        let stats = ShellStatsReaders(uptime: { clock.next() }, network: Self.network(counters))
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = feed(stats: stats, deliveries: deliveries, changed: changed)
        defer { feed.stop() }

        let keys = ShellDataKey.network.bit | ShellDataKey.networkHistory.bit
        feed.setDemand(keys, cadence: .of([]))
        feed.sampleSystem()
        await changes.wait { deliveries.data.contains { $0.network != nil } }

        let delivered = try XCTUnwrap(deliveries.data.first { $0.network != nil })
        XCTAssertEqual(delivered.network, ShellNetworkRate(down: 12_000 / step, up: 2_000 / step))
        XCTAssertEqual(delivered.networkHistory?.down, [12_000 / step])
        XCTAssertEqual(delivered.networkHistory?.received, later.received)
    }
}
