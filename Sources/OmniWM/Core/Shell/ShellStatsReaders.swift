// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

struct ShellInterfaceBytes: Equatable, Sendable {
    var index: Int
    var received: UInt64
    var sent: UInt64
}

struct CPUCoreTicks: Equatable, Sendable {
    var user: UInt32 = 0
    var system: UInt32 = 0
    var idle: UInt32 = 0
    var nice: UInt32 = 0
}

struct ShellStorageCounters: Equatable, Sendable {
    var id: UInt64
    var name: String
    var isInternal: Bool
    var read: UInt64
    var written: UInt64
}

struct ShellStorageScratch {
    struct Device {
        var name: String?
        var isInternal = false
        var generation: UInt32 = 0
    }

    var devices: [ShellStorageCounters] = []
    var known: [UInt64: Device] = [:]
    var generation: UInt32 = 0
}

struct ShellNetworkScratch {
    var buffer: [UInt8] = []
    var interfaces: [ShellInterfaceBytes] = []
}

struct ShellStatsReaders: Sendable {
    var uptime: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var network: @Sendable (inout ShellNetworkScratch) -> Bool = { SystemStatsSampler.networkInterfaces(into: &$0) }
    var processors: @Sendable (inout [CPUCoreTicks]) -> Bool = { SystemStatsSampler.processorTicks(into: &$0) }
    var loadAverage: @Sendable () -> ShellLoadAverage? = { SystemStatsSampler.loadAverage() }
    var memory: @Sendable () -> ShellMemoryCounters? = { SystemStatsSampler.memoryCounters() }
    var storage: @Sendable (inout ShellStorageScratch) -> Bool = { SystemStatsSampler.storageDevices(into: &$0) }
}

struct ShellNetworkReading: Equatable, Sendable {
    var received: UInt64
    var sent: UInt64
    var rate: ShellNetworkRate?
}

struct ShellNetworkMeter {
    private struct Entry {
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var generation: UInt32 = 0
    }

    private var entries: [Entry] = []
    private var generation: UInt32 = 0
    private var time: TimeInterval?

    mutating func reset() {
        time = nil
    }

    mutating func measure(_ interfaces: [ShellInterfaceBytes], at now: TimeInterval) -> ShellNetworkReading {
        let previousGeneration = generation
        generation &+= 1
        let elapsed = time.map { now - $0 } ?? 0
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var down: UInt64 = 0
        var up: UInt64 = 0
        for interface in interfaces where interface.index >= 0 {
            received &+= interface.received
            sent &+= interface.sent
            if interface.index >= entries.count {
                entries.append(contentsOf: repeatElement(Entry(), count: interface.index + 1 - entries.count))
            }
            let previous = entries[interface.index]
            if previous.generation == previousGeneration {
                down &+= interface.received >= previous.received ? interface.received - previous.received : 0
                up &+= interface.sent >= previous.sent ? interface.sent - previous.sent : 0
            }
            entries[interface.index] = Entry(received: interface.received, sent: interface.sent, generation: generation)
        }
        time = now
        guard elapsed > 0 else { return ShellNetworkReading(received: received, sent: sent) }
        return ShellNetworkReading(
            received: received,
            sent: sent,
            rate: ShellNetworkRate(down: (Double(down) / elapsed).rounded(), up: (Double(up) / elapsed).rounded())
        )
    }
}

struct ShellCPUMeter {
    static let loadPrecision = 100.0

    private var previous: [CPUCoreTicks] = []
    private var current: [CPUCoreTicks] = []
    private var time: TimeInterval?

    mutating func reset() {
        time = nil
    }

    mutating func sample(
        at now: TimeInterval,
        read: (inout [CPUCoreTicks]) -> Bool,
        load: () -> ShellLoadAverage?
    ) -> ShellCPUSample? {
        if let time, now - time < CPUMeter.window { return nil }
        guard read(&current) else {
            reset()
            return nil
        }
        defer {
            swap(&previous, &current)
            time = now
        }
        guard time != nil, previous.count == current.count else { return nil }
        var detail = ShellCPUDetail()
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        for (index, ticks) in current.enumerated() {
            let old = previous[index]
            let coreUser = UInt64(ticks.user &- old.user) + UInt64(ticks.nice &- old.nice)
            let coreSystem = UInt64(ticks.system &- old.system)
            let coreIdle = UInt64(ticks.idle &- old.idle)
            if index < ShellCPUDetail.Cores.count {
                detail.cores[index] = Self.percent(coreUser + coreSystem, of: coreUser + coreSystem + coreIdle)
                detail.coreCount = index + 1
            }
            user += coreUser
            system += coreSystem
            idle += coreIdle
        }
        let busy = user + system
        let total = busy + idle
        guard total > 0 else { return nil }
        let busyPercent = Self.percent(busy, of: total)
        detail.user = Self.percent(user, of: total)
        detail.system = busyPercent - detail.user
        detail.idle = 100 - busyPercent
        detail.load = load().map { average in
            ShellLoadAverage(
                one: Self.rounded(average.one),
                five: Self.rounded(average.five),
                fifteen: Self.rounded(average.fifteen)
            )
        }
        return ShellCPUSample(detail: detail, busy: Double(busyPercent))
    }

    private static func percent(_ part: UInt64, of whole: UInt64) -> UInt8 {
        whole == 0 ? 0 : UInt8(min((Double(part) / Double(whole) * 100).rounded(), 100))
    }

    private static func rounded(_ value: Double) -> Double {
        (value * loadPrecision).rounded() / loadPrecision
    }
}

struct ShellStorageMeter {
    private var previous: [ShellStorageCounters] = []
    private var scratch = ShellStorageScratch()
    private var time: TimeInterval?

    mutating func reset() {
        time = nil
    }

    mutating func sample(at now: TimeInterval, read: (inout ShellStorageScratch) -> Bool) -> ShellDiskActivity? {
        guard read(&scratch) else {
            reset()
            return nil
        }
        defer {
            swap(&previous, &scratch.devices)
            time = now
        }
        guard let time, now > time else { return nil }
        let elapsed = now - time
        var activity = ShellDiskActivity()
        activity.devices.reserveCapacity(scratch.devices.count)
        for device in scratch.devices {
            var rates = (read: 0.0, write: 0.0)
            if let old = previous.first(where: { $0.id == device.id }) {
                rates.read = device.read >= old.read ? (Double(device.read - old.read) / elapsed).rounded() : 0
                rates.write = device.written >= old.written
                    ? (Double(device.written - old.written) / elapsed).rounded() : 0
            }
            activity.read += rates.read
            activity.write += rates.write
            activity.devices.append(ShellDiskDevice(
                name: device.name,
                isInternal: device.isInternal,
                read: rates.read,
                write: rates.write,
                readTotal: device.read,
                writeTotal: device.written
            ))
        }
        return activity
    }
}

final class ShellStatsSampler: Sendable {
    private struct State {
        var network = ShellNetworkMeter()
        var networkScratch = ShellNetworkScratch()
        var cpu = ShellCPUMeter()
        var storage = ShellStorageMeter()
    }

    let readers: ShellStatsReaders
    private let state = Mutex(State())

    init(readers: ShellStatsReaders = ShellStatsReaders()) {
        self.readers = readers
    }

    func network(reset: Bool) -> ShellNetworkReading? {
        state.withLock { state in
            if reset { state.network.reset() }
            guard readers.network(&state.networkScratch) else {
                state.network.reset()
                return nil
            }
            return state.network.measure(state.networkScratch.interfaces, at: readers.uptime())
        }
    }

    func storage(reset: Bool) -> ShellDiskActivity? {
        state.withLock { state in
            if reset { state.storage.reset() }
            return state.storage.sample(at: readers.uptime(), read: readers.storage)
        }
    }

    func memory() -> ShellMemoryDetail? {
        readers.memory().map(ShellMemoryDetail.init)
    }

    func cpu(reset: Bool) -> ShellCPUSample? {
        state.withLock { state in
            if reset { state.cpu.reset() }
            return state.cpu.sample(at: readers.uptime(), read: readers.processors, load: readers.loadAverage)
        }
    }
}
