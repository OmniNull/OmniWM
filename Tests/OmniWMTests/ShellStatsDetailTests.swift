// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import IOKit
@testable import OmniWM
import XCTest

@MainActor
final class ShellStatsDetailTests: XCTestCase {
    private static let before = [
        CPUCoreTicks(user: 4_000, system: 1_500, idle: 30_000, nice: 200),
        CPUCoreTicks(user: 900, system: 300, idle: 41_000, nice: 0)
    ]
    private static let delta = [
        CPUCoreTicks(user: 30, system: 12, idle: 50, nice: 8),
        CPUCoreTicks(user: 5, system: 3, idle: 92, nice: 0)
    ]
    private static let rawLoad = ShellLoadAverage(one: 1.234_5, five: 2.345_6, fifteen: 3.456_7)

    private static func adding(_ delta: [CPUCoreTicks], to ticks: [CPUCoreTicks]) -> [CPUCoreTicks] {
        zip(ticks, delta).map {
            CPUCoreTicks(
                user: $0.user &+ $1.user,
                system: $0.system &+ $1.system,
                idle: $0.idle &+ $1.idle,
                nice: $0.nice &+ $1.nice
            )
        }
    }

    private static func percent(_ part: UInt32, of whole: UInt32) -> UInt8 {
        UInt8((Double(part) / Double(whole) * 100).rounded())
    }

    private static func expectedDetail(_ delta: [CPUCoreTicks], load: ShellLoadAverage?) -> ShellCPUDetail {
        var detail = ShellCPUDetail()
        for (index, core) in delta.enumerated() {
            let busy = core.user + core.system + core.nice
            detail.cores[index] = percent(busy, of: busy + core.idle)
        }
        detail.coreCount = delta.count
        let user = delta.reduce(0) { $0 + $1.user + $1.nice }
        let busy = user + delta.reduce(0) { $0 + $1.system }
        let total = busy + delta.reduce(0) { $0 + $1.idle }
        detail.user = percent(user, of: total)
        detail.system = percent(busy, of: total) - detail.user
        detail.idle = 100 - percent(busy, of: total)
        let precision = ShellCPUMeter.loadPrecision
        detail.load = load.map {
            ShellLoadAverage(
                one: ($0.one * precision).rounded() / precision,
                five: ($0.five * precision).rounded() / precision,
                fifteen: ($0.fifteen * precision).rounded() / precision
            )
        }
        return detail
    }

    private static func legacyBusy(_ before: [CPUCoreTicks], _ after: [CPUCoreTicks]) -> Double? {
        func ticks(_ cores: [CPUCoreTicks]) -> CPUTicks {
            CPUTicks(
                busy: cores.reduce(0) { $0 + UInt64($1.user) + UInt64($1.system) + UInt64($1.nice) },
                idle: cores.reduce(0) { $0 + UInt64($1.idle) }
            )
        }
        return SystemStatsSampler.cpuUsage(previous: ticks(before), current: ticks(after)).map { ($0 * 100).rounded() }
    }

    func testCoreBusyAndTheTimeSplitComeFromTickDeltas() throws {
        let after = Self.adding(Self.delta, to: Self.before)
        var samples = [Self.before, after]
        var meter = ShellCPUMeter()
        let read: (inout [CPUCoreTicks]) -> Bool = { ticks in
            ticks = samples.removeFirst()
            return true
        }
        XCTAssertEqual(meter.sample(at: 0, read: read, load: { Self.rawLoad }), .warming)
        let sample = try XCTUnwrap(meter.sample(at: CPUMeter.window, read: read, load: { Self.rawLoad }).measured)
        XCTAssertEqual(sample.detail, Self.expectedDetail(Self.delta, load: Self.rawLoad))
        XCTAssertEqual(sample.busy, Self.legacyBusy(Self.before, after))
        XCTAssertEqual(Double(sample.detail.user) + Double(sample.detail.system), sample.busy)
        XCTAssertEqual(Int(sample.detail.user) + Int(sample.detail.system) + Int(sample.detail.idle), 100)
    }

    func testWrappedCoreCountersAndTheSamplingWindow() throws {
        let wrap = UInt32.max - Self.delta[0].user / 2
        var before = Self.before
        before[0].user = wrap
        let after = Self.adding(Self.delta, to: before)
        XCTAssertLessThan(after[0].user, before[0].user)
        var samples = [before, after]
        var reads = 0
        var meter = ShellCPUMeter()
        let read: (inout [CPUCoreTicks]) -> Bool = { ticks in
            reads += 1
            ticks = samples.removeFirst()
            return true
        }
        XCTAssertEqual(meter.sample(at: 0, read: read, load: { nil }), .warming)
        XCTAssertEqual(meter.sample(at: CPUMeter.window / 2, read: read, load: { nil }), .warming)
        XCTAssertEqual(reads, 1)
        let sample = try XCTUnwrap(meter.sample(at: CPUMeter.window, read: read, load: { nil }).measured)
        XCTAssertEqual(sample.detail, Self.expectedDetail(Self.delta, load: nil))

        samples = [after + after.prefix(1), Self.adding(Self.delta + Self.delta.prefix(1), to: after + after.prefix(1))]
        XCTAssertEqual(meter.sample(at: 2 * CPUMeter.window, read: read, load: { nil }), .warming)
        let regrown = try XCTUnwrap(meter.sample(at: 3 * CPUMeter.window, read: read, load: { nil }).measured)
        XCTAssertEqual(regrown.detail.coreCount, Self.delta.count + 1)
    }

    func testCPUDetailIsReadOffTheMainThreadAndSharesTheCPUReading() async throws {
        let after = Self.adding(Self.delta, to: Self.before)
        let fixture = StatsFixture(processors: [Self.before, after], load: [Self.rawLoad])
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(stats: fixture.readers, deliver: {
            deliveries.data.append($0)
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()

        let keys = ShellDataKey.cpu.bit | ShellDataKey.cpuDetail.bit
        feed.setDemand(keys, cadence: .of([]))
        feed.sampleSystem()
        await changes.wait { deliveries.data.contains { $0.cpuDetail != nil } }

        let delivered = try XCTUnwrap(deliveries.data.first { $0.cpuDetail != nil })
        XCTAssertEqual(delivered.cpuDetail, Self.expectedDetail(Self.delta, load: Self.rawLoad))
        XCTAssertEqual(delivered.cpu, Self.legacyBusy(Self.before, after))
        XCTAssertEqual(fixture.processors.reads, 2)
        XCTAssertEqual(fixture.readsOnMain, 0)
    }

    func testEachStatsGroupReadsOnlyItsOwnCounters() async {
        let groups: [(key: ShellDataKey, readers: Set<String>)] = [
            (.cpuDetail, ["processors", "load"]),
            (.memoryDetail, ["memory"]),
            (.diskActivity, ["storage"]),
            (.sensors, ["smc"]),
            (.network, ["network"])
        ]
        for group in groups {
            let fixture = StatsFixture()
            let feed = ShellDataFeed(stats: fixture.readers, deliver: { _ in })
            feed.start()
            feed.setDemand(group.key.bit, cadence: .of([]))
            feed.sampleSystem()
            await samplesFinished(feed)
            feed.stop()
            let read = Set(fixture.reads.filter { $0.value > 0 }.keys)
            XCTAssertTrue(read.isSubset(of: group.readers), "\(group.key) read \(read)")
            XCTAssertFalse(read.isEmpty, "\(group.key)")
        }
    }

    private static let memory = ShellMemoryCounters(
        pageSize: 16_384,
        total: 36 << 30,
        free: 29_000,
        active: 600_000,
        inactive: 580_000,
        speculative: 20_000,
        wired: 300_000,
        compressed: 150_000,
        purgeable: 40_000,
        external: 260_000,
        pageIns: 7_000_000,
        pageOuts: 12_000,
        swap: (used: 700 << 20, total: 1 << 30),
        level: 78
    )

    func testMemoryDetailBreaksDownTheKernelPageCounts() {
        let counters = Self.memory
        let page = counters.pageSize
        let detail = ShellMemoryDetail(counters)
        XCTAssertEqual(detail.total, counters.total)
        XCTAssertEqual(detail.free, (counters.free - counters.speculative) * page)
        XCTAssertEqual(detail.active, counters.active * page)
        XCTAssertEqual(detail.inactive, counters.inactive * page)
        XCTAssertEqual(detail.wired, counters.wired * page)
        XCTAssertEqual(detail.compressed, counters.compressed * page)
        XCTAssertEqual(detail.cache, (counters.purgeable + counters.external) * page)
        XCTAssertEqual(
            detail.app,
            (counters.active + counters.inactive + counters.speculative - counters.purgeable - counters.external) * page
        )
        XCTAssertEqual(
            detail.app + detail.wired + detail.compressed + detail.cache + detail.free,
            (counters.active + counters.inactive + counters.wired + counters.compressed + counters.free) * page
        )
        XCTAssertEqual(detail.swapUsed, counters.swap?.used)
        XCTAssertEqual(detail.swapTotal, counters.swap?.total)
        XCTAssertEqual(detail.pageIns, counters.pageIns)
        XCTAssertEqual(detail.pageOuts, counters.pageOuts)
        XCTAssertEqual(detail.pressure.map(Int32.init), counters.level.map { 100 - $0 })
        let used = counters.active + counters.inactive + counters.speculative - counters.purgeable
            - counters.external + counters.wired + counters.compressed
        XCTAssertEqual(detail.usedPercent, UInt8((Double(used * page) / Double(counters.total) * 100).rounded()))

        var overfull = counters
        overfull.total = (counters.wired + counters.compressed) * page / 2
        XCTAssertEqual(ShellMemoryDetail(overfull).usedPercent, 100)
        overfull.total = 0
        XCTAssertEqual(ShellMemoryDetail(overfull).usedPercent, 0)

        var reclaimed = counters
        reclaimed.purgeable = counters.active + counters.inactive + counters.speculative
        reclaimed.free = counters.speculative / 2
        reclaimed.level = 101
        reclaimed.swap = nil
        let saturated = ShellMemoryDetail(reclaimed)
        XCTAssertEqual(saturated.app, 0)
        XCTAssertEqual(saturated.free, 0)
        XCTAssertNil(saturated.pressure)
        XCTAssertNil(saturated.swapTotal)
    }

    func testMemoryDetailIsReadOffTheMainThreadWithoutTheDiskRead() async throws {
        let fixture = StatsFixture(memory: [Self.memory])
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(stats: fixture.readers, deliver: {
            deliveries.data.append($0)
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()
        feed.setDemand(ShellDataKey.memoryDetail.bit, cadence: .of([]))
        await changes.wait { deliveries.data.contains { $0.memoryDetail != nil } }
        XCTAssertEqual(deliveries.data.first { $0.memoryDetail != nil }?.memoryDetail, ShellMemoryDetail(Self.memory))
        XCTAssertEqual(fixture.memory.reads, 1)
        XCTAssertEqual(fixture.readsOnMain, 0)
        await samplesFinished(feed)
        XCTAssertNil(feed.diskBytes)
        XCTAssertNil(feed.current.system)
    }

    private static func disk(
        id: UInt64, name: String, isInternal: Bool, read: UInt64, written: UInt64
    ) throws -> ShellStorageCounters {
        try ShellStorageCounters(
            id: id, name: XCTUnwrap(ShellDiskName(name)), isInternal: isInternal, read: read, written: written
        )
    }

    private static func devices(_ activity: ShellDiskActivity) -> [ShellDiskDevice] {
        (0 ..< activity.deviceCount).map { activity.devices[$0] }
    }

    func testDiskNamesAndTheDeviceListStayInline() throws {
        let capacity = ShellDiskActivity.Devices.count
        let names = (0 ... capacity).map { "disk\($0)" }
        let step: TimeInterval = 2
        let moved: UInt64 = 4_000
        var meter = ShellStorageMeter()
        var counters = try names.enumerated().map {
            try Self.disk(id: UInt64($0.offset), name: $0.element, isInternal: false, read: 0, written: 0)
        }
        _ = meter.sample(at: 0) { $0.devices = counters
            return true
        }
        for index in counters.indices {
            counters[index].read += moved
        }
        let activity = try XCTUnwrap(meter.sample(at: step) { $0.devices = counters
            return true
        }.measured)
        XCTAssertEqual(activity.deviceCount, capacity)
        XCTAssertEqual(Self.devices(activity).map(\.name.description), Array(names.prefix(capacity)))
        XCTAssertEqual(activity.read, Double(names.count) * Double(moved) / step)
        var writer = ShellValueWriter()
        try XCTUnwrap(ShellDiskName(names[0])).write(into: &writer)
        var expected = ShellValueWriter()
        expected.string(names[0])
        XCTAssertEqual(writer.bytes, expected.bytes)
        XCTAssertNil(ShellDiskName(String(repeating: "d", count: ShellDiskName.Bytes.count + 1)))
    }

    func testDiskSpeedsSurviveResetsAndDeviceChangesWithoutSpikes() throws {
        let step: TimeInterval = 2
        let read: UInt64 = 8_000_000
        let written: UInt64 = 2_000_000
        let speed = (read: Double(read) / step, write: Double(written) / step)
        let ssd = try Self.disk(id: 7, name: "disk0", isInternal: true, read: 900 << 30, written: 1_800 << 30)
        let usb = try Self.disk(id: 41, name: "disk6", isInternal: false, read: 500 << 30, written: 1_100 << 30)
        func moved(_ device: ShellStorageCounters) -> ShellStorageCounters {
            var device = device
            device.read += read
            device.written += written
            return device
        }
        var samples: [[ShellStorageCounters]] = []
        var meter = ShellStorageMeter()
        var time: TimeInterval = 0
        func measure(_ devices: [ShellStorageCounters]) -> ShellDiskActivity? {
            samples.append(devices)
            defer { time += step }
            return meter.sample(at: time) { scratch in
                scratch.devices = samples.removeFirst()
                return true
            }.measured
        }

        XCTAssertNil(measure([ssd]))
        let first = try XCTUnwrap(measure([moved(ssd), usb]))
        XCTAssertEqual(Self.devices(first).map(\.name), [ssd.name, usb.name])
        XCTAssertEqual(Self.devices(first).map(\.read), [speed.read, 0])
        XCTAssertEqual(Self.devices(first).map(\.isInternal), [true, false])
        XCTAssertEqual(Self.devices(first).last?.readTotal, usb.read)
        XCTAssertEqual(first.read, speed.read)
        XCTAssertEqual(first.write, speed.write)

        var reconnected = usb
        reconnected.read = read
        reconnected.written = written
        let reset = try XCTUnwrap(measure([moved(moved(ssd)), reconnected]))
        XCTAssertEqual(Self.devices(reset).map(\.read), [speed.read, 0])
        XCTAssertEqual(Self.devices(reset).map(\.write), [speed.write, 0])

        let unplugged = try XCTUnwrap(measure([moved(moved(moved(ssd)))]))
        XCTAssertEqual(Self.devices(unplugged).map(\.name), [ssd.name])
        XCTAssertEqual(unplugged.read, speed.read)
        XCTAssertEqual(unplugged.write, speed.write)
    }

    func testTheStorageReaderListsBlockDevicesButNotDiskImages() {
        var scratch = ShellStorageScratch()
        XCTAssertTrue(SystemStatsSampler.storageDevices(into: &scratch))
        let names = scratch.devices.map(\.name.description)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertTrue(names.allSatisfy { $0.hasPrefix("disk") })
        let unlisted = scratch.known.values.filter { $0.name == nil }.count
        XCTAssertEqual(scratch.devices.count + unlisted, scratch.known.count)
        XCTAssertTrue(Self.diskImageNames().isDisjoint(with: names))
        let known = scratch.known
        XCTAssertTrue(SystemStatsSampler.storageDevices(into: &scratch))
        XCTAssertEqual(Set(scratch.known.keys), Set(known.keys))
    }

    private static func diskImageNames() -> Set<String> {
        var iterator = io_iterator_t(0)
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator)
            == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var names: Set<String> = []
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let characteristics = IORegistryEntrySearchCFProperty(
                driver, kIOServicePlane, "Device Characteristics" as CFString, kCFAllocatorDefault, options
            ) as? [String: Any]
            guard characteristics?["Product Name"] as? String == "Disk Image",
                  let name = IORegistryEntrySearchCFProperty(
                      driver, kIOServicePlane, "BSD Name" as CFString, kCFAllocatorDefault,
                      IOOptionBits(kIORegistryIterateRecursively)
                  ) as? String
            else { continue }
            names.insert(name)
        }
        return names
    }

    func testDiskActivityIsReadOffTheMainThread() async throws {
        let step = Ticker(step: 2 * CPUMeter.window).step
        let moved: UInt64 = 6_000_000
        let ssd = try Self.disk(id: 7, name: "disk0", isInternal: true, read: 900 << 30, written: 1_800 << 30)
        var later = ssd
        later.read += moved
        let fixture = StatsFixture(storage: [[ssd], [later]])
        let deliveries = Deliveries()
        let (changes, changed) = boundedChanges()
        let feed = ShellDataFeed(stats: fixture.readers, deliver: {
            deliveries.data.append($0)
            changed.yield()
        })
        defer { feed.stop() }
        feed.start()
        feed.setDemand(ShellDataKey.diskActivity.bit, cadence: .of([]))
        feed.sampleSystem()
        await changes.wait { deliveries.data.contains { $0.diskActivity != nil } }
        let activity = try XCTUnwrap(deliveries.data.first { $0.diskActivity != nil }?.diskActivity)
        XCTAssertEqual(activity.read, Double(moved) / step)
        XCTAssertEqual(Self.devices(activity).first?.readTotal, later.read)
        XCTAssertEqual(fixture.storage.reads, 2)
        XCTAssertEqual(fixture.readsOnMain, 0)
    }

    func testBarVisibilityUpdatesStatsAndStatusItemsTogether() async throws {
        let fixture = StatsFixture(processors: [Self.before])
        let harness = try StatsHostHarness(stats: fixture.readers, source: """
        function render(ctx)
            local cpu = ctx.data.cpuDetail
            local items = ctx.data.statusItems
            return ui.text{ text = tostring(cpu ~= nil) .. tostring(items ~= nil) }
        end
        """)
        defer { harness.close() }
        let host = harness.host
        await harness.layoutChanges.wait { harness.slot != nil }
        let feed = try XCTUnwrap(host.feed)
        XCTAssertTrue(feed.demands(.cpuDetail))
        XCTAssertEqual(host.shownStatusItems, ["stats"])

        host.setBar(on: StatsHostHarness.monitor, hidden: true)
        XCTAssertFalse(feed.demands(.cpuDetail))
        XCTAssertTrue(feed.holds(.cpuDetail))
        XCTAssertTrue(host.shownStatusItems.isEmpty)
        XCTAssertFalse(host.publishDemand())

        host.setBar(on: StatsHostHarness.monitor, hidden: false)
        XCTAssertTrue(feed.demands(.cpuDetail))
        XCTAssertEqual(host.shownStatusItems, ["stats"])
        XCTAssertFalse(host.publishDemand())
    }

    func testAHiddenBarOrALockedScreenTakesNoStatsSamples() async throws {
        let base = 10
        let steps = 8
        var ticks = [Self.before]
        for _ in 1 ..< steps {
            ticks.append(Self.adding(Self.delta, to: ticks[ticks.count - 1]))
        }
        let fixture = StatsFixture(processors: ticks)
        let shown = CGFloat(base) + CGFloat(Self.expectedDetail(Self.delta, load: nil).cores[0])
        let harness = try StatsHostHarness(stats: fixture.readers, source: """
        function render(ctx)
            local detail = ctx.data.cpuDetail
            return ui.box{ w = if detail then \(base) + detail.cores[1] else \(base), h = \(base) }
        end
        """)
        defer { harness.close() }
        let host = harness.host
        await harness.layoutChanges.wait { harness.slot != nil }
        let feed = try XCTUnwrap(host.feed)
        XCTAssertTrue(feed.demands(.cpuDetail))
        feed.sampleSystem()
        await harness.layoutChanges.wait { harness.slot?.size.width == shown }

        await samplesFinished(feed)
        let visibleReads = fixture.processors.reads
        host.setBar(on: StatsHostHarness.monitor, hidden: true)
        XCTAssertFalse(feed.demands(.cpuDetail))
        XCTAssertTrue(feed.holds(.cpuDetail))
        XCTAssertEqual(feed.interval, 0)
        feed.sampleSystem()
        await samplesFinished(feed)
        XCTAssertEqual(fixture.processors.reads, visibleReads)
        XCTAssertNotNil(feed.current.cpuDetail)

        host.setBar(on: StatsHostHarness.monitor, hidden: false)
        XCTAssertTrue(feed.demands(.cpuDetail))
        XCTAssertNotEqual(feed.interval, 0)
        await samplesFinished(feed)
        XCTAssertGreaterThan(fixture.processors.reads, visibleReads)

        host.setLocked(true)
        XCTAssertEqual(feed.interval, 0)
        XCTAssertFalse(feed.slowSampling, "the lock queued a stats batch")
        let lockedReads = fixture.processors.reads
        host.setBar(on: StatsHostHarness.monitor, hidden: true)
        host.setBar(on: StatsHostHarness.monitor, hidden: false)
        XCTAssertFalse(feed.slowSampling, "a bar change while locked queued a stats batch")
        await samplesFinished(feed)
        XCTAssertEqual(fixture.processors.reads, lockedReads)

        host.setLocked(false)
        await samplesFinished(feed)
        XCTAssertGreaterThan(fixture.processors.reads, lockedReads)
    }
}

@MainActor
struct StatsHostHarness {
    static let monitor = Monitor.ID(displayId: 92_501)
    static let bar = ShellBarKey(monitor: monitor)

    let root: URL
    let host: ShellWidgetHost
    let layoutChanges: AsyncStream<Void>

    init(stats: ShellStatsReaders, source: String) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = [
            "shell.luau": "return { profiles = { default = { trailing = { \"stats\" } } } }\n",
            "widgets/stats/init.luau": source
        ]
        for (path, contents) in files {
            let url = root.appendingPathComponent("shell/" + path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(contents.utf8).write(to: url)
        }
        let (changes, changed) = boundedChanges()
        layoutChanges = changes
        host = ShellWidgetHost(
            configDirectory: root,
            resources: ShellResources(motion: MotionPolicy(animationsEnabled: false), stats: stats),
            world: { ShellWorldData() },
            vars: { [:] },
            bars: { [Self.bar: ShellBarData()] },
            onLayoutChange: { changed.yield() },
            onCommand: { _, _ in },
            onMenu: { _ in },
            onPreview: { _ in },
            onDrag: { _ in },
            onPopoutChange: {},
            onTitleDemandChange: { _ in }
        )
        host.start()
    }

    var slot: WorkspaceBarShellWidget? {
        host.slots(for: Self.monitor).first
    }

    func close() {
        host.stop()
        try? FileManager.default.removeItem(at: root)
    }
}
