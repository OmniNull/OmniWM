// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization

final class Deliveries {
    var data: [ShellWidgetData] = []
}

final class Script<Value: Sendable>: Sendable {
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

final class Ticker: Sendable {
    let step: TimeInterval
    private let calls = Mutex(0)

    init(step: TimeInterval) {
        self.step = step
    }

    func next() -> TimeInterval {
        calls.withLock { calls in
            calls += 1
            return TimeInterval(calls) * step
        }
    }
}

final class StatsFixture: Sendable {
    let ticker = Ticker(step: 2 * CPUMeter.window)
    let interfaces: Script<[ShellInterfaceBytes]>
    let processors: Script<[CPUCoreTicks]>
    let load: Script<ShellLoadAverage?>
    let memory: Script<ShellMemoryCounters?>
    let storage: Script<[ShellStorageCounters]>

    init(
        interfaces: [[ShellInterfaceBytes]] = [[]],
        processors: [[CPUCoreTicks]] = [[]],
        load: [ShellLoadAverage?] = [nil],
        memory: [ShellMemoryCounters?] = [nil],
        storage: [[ShellStorageCounters]] = [[]]
    ) {
        self.interfaces = Script(interfaces)
        self.processors = Script(processors)
        self.load = Script(load)
        self.memory = Script(memory)
        self.storage = Script(storage)
    }

    var readers: ShellStatsReaders {
        ShellStatsReaders(
            uptime: { [ticker] in ticker.next() },
            network: ShellStatsSamplingTests.network(interfaces),
            processors: { [processors] ticks in
                ticks = processors.next()
                return true
            },
            loadAverage: { [load] in load.next() },
            memory: { [memory] in memory.next() },
            storage: { [storage] scratch in
                scratch.devices = storage.next()
                return true
            }
        )
    }

    var reads: [String: Int] {
        [
            "network": interfaces.reads, "processors": processors.reads, "load": load.reads, "memory": memory.reads,
            "storage": storage.reads
        ]
    }

    var readsOnMain: Int {
        interfaces.readsOnMain + processors.readsOnMain + load.readsOnMain + memory.readsOnMain
            + storage.readsOnMain
    }
}

@MainActor
func samplingSettled(_ feed: ShellDataFeed) async {
    while true {
        let (changes, changed) = boundedChanges()
        var drained = changes.makeAsyncIterator()
        ShellDataFeed.slowSampler.async {
            DispatchQueue.main.async { changed.yield() }
        }
        _ = await drained.next()
        if !feed.slowSampling { return }
    }
}
