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

    static func interfaces(_ counters: [(received: UInt64, sent: UInt64)]) -> [ShellInterfaceBytes] {
        counters.enumerated().map { ShellInterfaceBytes(
            index: $0.offset + 1,
            received: $0.element.received,
            sent: $0.element.sent
        ) }
    }

    nonisolated static func network(_ script: Script<[ShellInterfaceBytes]>)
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

    private static func ticks(busy: [UInt32], idle: UInt32) -> [[CPUCoreTicks]] {
        var total = CPUCoreTicks()
        return [[total]] + busy.map { busy in
            total.user += busy
            total.idle += idle
            return [total]
        }
    }

    private static func memory(free: UInt64) -> ShellMemoryCounters {
        ShellMemoryCounters(
            pageSize: 16_384, total: 1 << 34, free: free, active: 200_000, inactive: 150_000, speculative: 0,
            wired: 90_000, compressed: 30_000, purgeable: 5_000, external: 60_000, pageIns: 1_000, pageOuts: 10,
            swap: nil, level: nil
        )
    }

    private func checkAQueuedRead(
        stoppedBy stop: (ShellDataFeed) -> Void,
        resumedBy resume: (ShellDataFeed) -> Void
    ) async throws {
        let fixture = StatsFixture(
            processors: Self.ticks(busy: [10, 30, 50, 70], idle: 100),
            memory: [40_000, 41_000, 42_000].map { Self.memory(free: $0) }
        )
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        feed.setDemand(ShellDataKey.cpuDetail.bit | ShellDataKey.memoryDetail.bit, cadence: .of([]))
        await samplesFinished(feed)
        feed.sampleSystem()
        await samplesFinished(feed)
        let shown = feed.current
        XCTAssertNotNil(shown.cpuDetail)
        XCTAssertNotNil(shown.memoryDetail)
        let memoryReads = fixture.memory.reads
        let delivered = deliveries.data.count

        var entries = fixture.gate.entries.makeAsyncIterator()
        fixture.gate.arm()
        feed.sampleSystem()
        guard await entries.next() != nil else { return XCTFail("the queued CPU read never started") }
        stop(feed)
        fixture.gate.open()
        await samplesFinished(feed)
        XCTAssertEqual(fixture.memory.reads, memoryReads, "a read queued behind the stop still ran")
        XCTAssertEqual(feed.current.cpuDetail, shown.cpuDetail)
        XCTAssertEqual(feed.current.memoryDetail, shown.memoryDetail)
        XCTAssertEqual(deliveries.data.count, delivered)

        resume(feed)
        await samplesFinished(feed)
        XCTAssertEqual(fixture.memory.reads, memoryReads + 1)
        XCTAssertNotEqual(feed.current.cpuDetail, shown.cpuDetail)
        XCTAssertNotEqual(feed.current.memoryDetail, shown.memoryDetail)
        XCTAssertEqual(deliveries.data.last?.cpuDetail, feed.current.cpuDetail)
    }

    func testALockStopsTheReadsAndTheMergeOfAQueuedSample() async throws {
        try await checkAQueuedRead(stoppedBy: { $0.setPaused(true) }, resumedBy: { $0.setPaused(false) })
    }

    func testAHiddenBarStopsTheReadsOfAQueuedSample() async throws {
        let keys = ShellDataKey.cpuDetail.bit | ShellDataKey.memoryDetail.bit
        try await checkAQueuedRead(
            stoppedBy: { $0.setDemand(0, held: keys, cadence: .of([])) },
            resumedBy: { $0.setDemand(keys, cadence: .of([])) }
        )
    }

    private func checkAQueuedReadResumedWhileItWaits(
        stoppedBy stop: (ShellDataFeed) -> Void,
        resumedBy resume: (ShellDataFeed) -> Void
    ) async throws {
        let fixture = StatsFixture(
            processors: Self.ticks(busy: [10, 30, 50, 70], idle: 100),
            memory: [40_000, 41_000, 42_000].map { Self.memory(free: $0) }
        )
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        feed.setDemand(ShellDataKey.cpuDetail.bit | ShellDataKey.memoryDetail.bit, cadence: .of([]))
        await samplesFinished(feed)
        feed.sampleSystem()
        await samplesFinished(feed)
        let shown = try XCTUnwrap(feed.current.cpuDetail)
        let memoryReads = fixture.memory.reads

        var entries = fixture.gate.entries.makeAsyncIterator()
        fixture.gate.arm()
        feed.sampleSystem()
        guard await entries.next() != nil else { return XCTFail("the queued CPU read never started") }
        stop(feed)
        resume(feed)
        let delivered = deliveries.data.count
        fixture.gate.open()
        await samplesFinished(feed)
        XCTAssertEqual(fixture.memory.reads, memoryReads + 1, "the withdrawn batch kept reading after the resume")
        XCTAssertEqual(
            deliveries.data[delivered...].map(\.cpuDetail),
            [feed.current.cpuDetail],
            "the withdrawn batch published its results"
        )
        XCTAssertNotEqual(feed.current.cpuDetail, shown)
    }

    func testALockLiftedWhileAReadWaitsDropsTheOldBatch() async throws {
        try await checkAQueuedReadResumedWhileItWaits(
            stoppedBy: { $0.setPaused(true) },
            resumedBy: { $0.setPaused(false) }
        )
    }

    func testABarShownAgainWhileAReadWaitsDropsTheOldBatch() async throws {
        let keys = ShellDataKey.cpuDetail.bit | ShellDataKey.memoryDetail.bit
        try await checkAQueuedReadResumedWhileItWaits(
            stoppedBy: { $0.setDemand(0, held: keys, cadence: .of([])) },
            resumedBy: { $0.setDemand(keys, cadence: .of([])) }
        )
    }

    func testAClockTickIsPublishedWhileItsStatsAreStillBeingRead() async throws {
        let fixture = StatsFixture(processors: Self.ticks(busy: [10, 30, 50], idle: 100))
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        let keys = ShellDataKey.seconds.bit | ShellDataKey.cpuDetail.bit
        feed.setDemand(keys, cadence: .of([(keys, 1)]))
        await samplesFinished(feed)
        XCTAssertGreaterThan(feed.interval, 0)

        var entries = fixture.gate.entries.makeAsyncIterator()
        fixture.gate.arm()
        feed.data.seconds = 0
        let delivered = deliveries.data.count
        feed.fire()
        XCTAssertTrue(feed.slowSampling)
        XCTAssertEqual(deliveries.data.count, delivered + 1, "the clock waited for the stats batch")
        XCTAssertEqual(deliveries.data.last?.seconds, feed.current.seconds)
        guard await entries.next() != nil else { return XCTFail("the stats batch never started") }
        fixture.gate.open()
        await samplesFinished(feed)
        XCTAssertNotNil(feed.current.cpuDetail)
        XCTAssertEqual(deliveries.data.last?.cpuDetail, feed.current.cpuDetail)
    }

    func testDiskUsageIsReadAgainWhateverTheTicksAddUpTo() async {
        let feed = ShellDataFeed(deliver: { _ in })
        feed.start()
        defer { feed.stop() }
        feed.setDemand(ShellDataKey.disk.bit, cadence: .of([]))
        await samplesFinished(feed)
        XCTAssertNotNil(feed.diskBytes)

        let read = feed.tick
        let pace = 2
        for elapsed in stride(from: 1, to: ShellDataFeed.diskInterval, by: pace) {
            feed.tick = read + elapsed
            XCTAssertFalse(feed.sampleSystem(), "after \(elapsed) seconds")
        }
        feed.tick = read + ShellDataFeed.diskInterval + 1
        XCTAssertTrue(feed.sampleSystem())
        await samplesFinished(feed)
        feed.tick += pace
        XCTAssertFalse(feed.sampleSystem())
    }

    func testFailingReadersClearTheirFeedsUntilTheyReadAgain() async throws {
        let disk = try ShellStorageCounters(
            id: 7, name: XCTUnwrap(ShellDiskName("disk0")), isInternal: true, read: 1 << 30, written: 1 << 29
        )
        let moved: UInt64 = 4_000_000
        func disks(_ steps: UInt64) -> [ShellStorageCounters] {
            var device = disk
            device.read += steps * moved
            device.written += steps * moved
            return [device]
        }
        let ticks = Self.ticks(busy: [10, 30, 50, 70], idle: 100)
        let memory = [40_000, 41_000, 42_000, 43_000].map { Self.memory(free: $0) }
        let fixture = StatsFixture(
            processors: [ticks[0], ticks[1], nil, nil, ticks[2], ticks[3]],
            memory: [memory[0], memory[1], nil, nil, memory[2], memory[3]],
            storage: [disks(0), disks(1), nil, nil, disks(2), disks(3)]
        )
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        let keys = ShellDataKey.cpu.bit | ShellDataKey.cpuDetail.bit | ShellDataKey.memoryDetail.bit
            | ShellDataKey.diskActivity.bit
        func shown(_ data: ShellWidgetData?) -> [Bool] {
            [data?.cpu != nil, data?.cpuDetail != nil, data?.memoryDetail != nil, data?.diskActivity != nil]
        }
        feed.setDemand(keys, cadence: .of([]))
        await samplesFinished(feed)
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(shown(feed.current), [true, true, true, true])

        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(shown(feed.current), [false, false, false, false], "a failed read kept its last value")
        XCTAssertEqual(shown(deliveries.data.last), [false, false, false, false])
        let delivered = deliveries.data.count
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(shown(feed.current), [false, false, false, false])
        XCTAssertEqual(deliveries.data.count, delivered)

        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(shown(feed.current), [false, false, true, false], "rates start over after a failure")
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(shown(feed.current), [true, true, true, true])
    }

    func testACPUSampleThatIsNotDueYetKeepsTheShownDetail() async throws {
        let fixture = StatsFixture(step: CPUMeter.window / 2, processors: Self.ticks(busy: [10, 30], idle: 100))
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        feed.setDemand(ShellDataKey.cpuDetail.bit, cadence: .of([]))
        await samplesFinished(feed)
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(fixture.processors.reads, 1, "the CPU window had not passed")
        feed.sampleSystem()
        await samplesFinished(feed)
        let detail = try XCTUnwrap(feed.current.cpuDetail)
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(fixture.processors.reads, 2, "the CPU window had not passed")
        XCTAssertEqual(feed.current.cpuDetail, detail)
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

    func testASkippedReadKeepsTheResetItsMeterStillNeeds() async throws {
        let disk = try ShellStorageCounters(
            id: 7, name: XCTUnwrap(ShellDiskName("disk0")), isInternal: true, read: 1 << 30, written: 1 << 29
        )
        let moved: UInt64 = 4_000_000
        let disks = (0 ..< 4).map { steps in
            var device = disk
            device.read += UInt64(steps) * moved
            return [device]
        }
        let fixture = StatsFixture(processors: Self.ticks(busy: [10, 30, 50, 70, 90], idle: 100), storage: disks)
        let deliveries = Deliveries()
        let (_, changed) = boundedChanges()
        let feed = feed(stats: fixture.readers, deliveries: deliveries, changed: changed)
        defer { feed.stop() }
        let cpu = ShellDataKey.cpuDetail.bit
        let both = cpu | ShellDataKey.diskActivity.bit
        feed.setDemand(both, cadence: .of([]))
        await samplesFinished(feed)
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertNotNil(feed.current.diskActivity)
        feed.setDemand(cpu, cadence: .of([]))
        await samplesFinished(feed)
        XCTAssertNil(feed.current.diskActivity)

        var entries = fixture.gate.entries.makeAsyncIterator()
        fixture.gate.arm()
        feed.setDemand(both, cadence: .of([]))
        guard await entries.next() != nil else { return XCTFail("the queued CPU read never started") }
        feed.setPaused(true)
        fixture.gate.open()
        await samplesFinished(feed)
        let reads = fixture.storage.reads
        feed.setPaused(false)
        await samplesFinished(feed)
        XCTAssertEqual(fixture.storage.reads, reads + 1)
        XCTAssertNil(feed.current.diskActivity, "the disk speed was measured across the gap instead of starting over")
    }
}
