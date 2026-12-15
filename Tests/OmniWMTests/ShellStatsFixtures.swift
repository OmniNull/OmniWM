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

final class FixtureSMC: ShellSMCReading {
    private struct State {
        var floats: [UInt32: [Double]] = [:]
        var failures: [UInt32: Set<Int>] = [:]
        var bytes: [UInt32: UInt8] = [:]
        var reads: [UInt32: Int] = [:]
        var lookups = 0
        var mainReads = 0
    }

    private static let floatType = ShellSMC.code("flt ")
    private static let byteType = ShellSMC.code("ui8 ")
    private let state: Mutex<State>

    init(floats: [String: [Double]] = [:], failures: [String: Set<Int>] = [:], bytes: [String: UInt8] = [:]) {
        var state = State()
        for (name, values) in floats {
            state.floats[ShellSMC.code(name)] = values
        }
        for (name, reads) in failures {
            state.failures[ShellSMC.code(name)] = reads
        }
        for (name, value) in bytes {
            state.bytes[ShellSMC.code(name)] = value
        }
        self.state = Mutex(state)
    }

    var lookups: Int {
        state.withLock { $0.lookups }
    }

    var reads: Int {
        state.withLock { $0.reads.values.reduce(0, +) }
    }

    var readsOnMain: Int {
        state.withLock { $0.mainReads }
    }

    func reads(_ name: String) -> Int {
        state.withLock { $0.reads[ShellSMC.code(name)] ?? 0 }
    }

    func key(_ code: UInt32) -> ShellSMC.Key? {
        state.withLock { state in
            state.lookups += 1
            if state.floats[code] != nil { return ShellSMC.Key(code: code, size: 4, type: Self.floatType) }
            return state.bytes[code] == nil ? nil : ShellSMC.Key(code: code, size: 1, type: Self.byteType)
        }
    }

    func float(_ key: ShellSMC.Key) -> Double? {
        read(key) { state in
            let read = state.reads[key.code, default: 0]
            guard state.failures[key.code]?.contains(read) != true, let values = state.floats[key.code],
                  !values.isEmpty
            else { return nil }
            return values[min(read, values.count - 1)]
        }
    }

    func byte(_ key: ShellSMC.Key) -> UInt8? {
        read(key) { $0.bytes[key.code] }
    }

    private func read<Value>(_ key: ShellSMC.Key, _ body: (inout State) -> Value?) -> Value? {
        let main = Thread.isMainThread
        return state.withLock { state in
            let value = body(&state)
            state.reads[key.code, default: 0] += 1
            if main { state.mainReads += 1 }
            return value
        }
    }
}

final class ReadGate: Sendable {
    private let armed = Mutex(false)
    private let opened = DispatchSemaphore(value: 0)
    let entries: AsyncStream<Void>
    private let entered: AsyncStream<Void>.Continuation

    init() {
        (entries, entered) = boundedChanges()
    }

    func arm() {
        armed.withLock { $0 = true }
    }

    func pass() {
        let blocks = armed.withLock { armed in
            defer { armed = false }
            return armed
        }
        guard blocks else { return }
        entered.yield()
        _ = opened.wait(timeout: .now() + failureBound)
    }

    func open() {
        opened.signal()
    }
}

final class StatsFixture: Sendable {
    let ticker: Ticker
    let gate = ReadGate()
    let interfaces: Script<[ShellInterfaceBytes]>
    let processors: Script<[CPUCoreTicks]?>
    let load: Script<ShellLoadAverage?>
    let memory: Script<ShellMemoryCounters?>
    let storage: Script<[ShellStorageCounters]?>
    let smc: FixtureSMC

    init(
        step: TimeInterval = 2 * CPUMeter.window,
        interfaces: [[ShellInterfaceBytes]] = [[]],
        processors: [[CPUCoreTicks]?] = [[]],
        load: [ShellLoadAverage?] = [nil],
        memory: [ShellMemoryCounters?] = [nil],
        storage: [[ShellStorageCounters]?] = [[]],
        smc: FixtureSMC = FixtureSMC()
    ) {
        ticker = Ticker(step: step)
        self.interfaces = Script(interfaces)
        self.processors = Script(processors)
        self.load = Script(load)
        self.memory = Script(memory)
        self.storage = Script(storage)
        self.smc = smc
    }

    var readers: ShellStatsReaders {
        ShellStatsReaders(
            uptime: { [ticker] in ticker.next() },
            network: ShellStatsSamplingTests.network(interfaces),
            processors: { [processors, gate] ticks in
                gate.pass()
                guard let next = processors.next() else { return false }
                ticks = next
                return true
            },
            loadAverage: { [load] in load.next() },
            memory: { [memory] in memory.next() },
            storage: { [storage] scratch in
                guard let next = storage.next() else { return false }
                scratch.devices = next
                return true
            },
            smc: { [smc] in smc },
            battery: { false }
        )
    }

    var reads: [String: Int] {
        [
            "network": interfaces.reads, "processors": processors.reads, "load": load.reads, "memory": memory.reads,
            "storage": storage.reads, "smc": smc.lookups + smc.reads
        ]
    }

    var readsOnMain: Int {
        interfaces.readsOnMain + processors.readsOnMain + load.readsOnMain + memory.readsOnMain
            + storage.readsOnMain + smc.readsOnMain
    }
}

@MainActor
func samplesFinished(_ feed: ShellDataFeed, file: StaticString = #filePath, line: UInt = #line) async {
    let (changes, changed) = boundedChanges()
    feed.onSample = { changed.yield() }
    defer { feed.onSample = nil }
    await changes.wait("a stats sample did not finish", file: file, line: line) { !feed.slowSampling }
}

extension ShellMeterReading {
    var measured: Value? {
        if case let .measured(value) = self { value } else { nil }
    }
}
