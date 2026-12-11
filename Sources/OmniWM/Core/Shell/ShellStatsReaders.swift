// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Synchronization

struct ShellInterfaceBytes: Equatable, Sendable {
    var index: Int
    var received: UInt64
    var sent: UInt64
}

struct ShellNetworkScratch {
    var buffer: [UInt8] = []
    var interfaces: [ShellInterfaceBytes] = []
}

struct ShellStatsReaders: Sendable {
    var uptime: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var network: @Sendable (inout ShellNetworkScratch) -> Bool = { SystemStatsSampler.networkInterfaces(into: &$0) }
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

final class ShellStatsSampler: Sendable {
    private struct State {
        var network = ShellNetworkMeter()
        var networkScratch = ShellNetworkScratch()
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
}
