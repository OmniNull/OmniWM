// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

extension ConfigScriptCallbackQueue {
    static func publish(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        in queue: inout ConfigScriptCallbackQueue?, controller: WMController
    ) {
        queue?.enqueue(kind, argument: consume event, controller: controller)
    }

    static func publishTitle(
        _ title: consuming ConfigScriptWindowTitle, in queue: inout ConfigScriptCallbackQueue?, controller: WMController
    ) {
        queue?.enqueueTitle(consume title, controller: controller)
    }

    static let capacity = 8
    static let edgeCapacity = Int(OMNI_CONFIG_COMMAND_LIMIT)
    static let windowStateCapacity = Int(OMNI_CONFIG_COMMAND_LIMIT)

    static func startWorker(
        after timerSetup: Task<Void, Never>?, run: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        Task {
            await timerSetup?.value
            await run()
        }
    }

    static func combined(
        _ current: ConfigScriptListenerMask?,
        _ additional: ConfigScriptListenerMask
    ) -> ConfigScriptListenerMask {
        guard var current else { return additional }
        current.formUnion(additional)
        return current
    }

    static func windowKey(
        _ kind: ConfigScriptEventKind, _ argument: borrowing ConfigScriptNativeEvent
    ) -> WindowStateKey? {
        guard case let .window(token, _, epoch) = argument.id else { return nil }
        return .window(kind, token, epoch)
    }

    static func allExcluded(
        in listeners: borrowing [Listener], by causes: borrowing ConfigScriptListenerMask?,
        filtering sample: borrowing ConfigScriptListenerMask?
    ) -> Bool {
        for position in listeners.indices {
            let index = listeners[position].index
            if !excludes(index, by: causes, filtering: sample) { return false }
        }
        return true
    }

    nonisolated static func excludes(
        _ index: Int, by causes: borrowing ConfigScriptListenerMask?,
        filtering sample: borrowing ConfigScriptListenerMask?
    ) -> Bool {
        if causes != nil, causes!.contains(index) { return true }
        if sample != nil { return sample!.contains(index) }
        return false
    }

    enum WorkerState {
        case starting
        case working
        case parked(UnsafeContinuation<Void, Never>)
        case retired

        var isRetired: Bool {
            if case .retired = self { return true }
            return false
        }
    }

    enum WindowStateKey: Hashable {
        case window(ConfigScriptEventKind, WindowToken, UInt64)
    }

    struct Listener {
        let function: Int
        let index: Int
    }

    @MainActor
    struct EventConfiguration {
        let listeners: [ConfigScriptEventKind: [Listener]]
        let reads: [ConfigScriptEventKind: EventReads]?
        let capacity: Int
        let stateCount: Int
        let windowSlots: Int

        init(_ events: [ConfigScriptEventListener]) {
            var listeners: [ConfigScriptEventKind: [Listener]] = [:]
            var demands: [ConfigScriptEventKind: EventReads] = [:]
            for (index, row) in events.enumerated() {
                listeners[row.kind, default: []].append(Listener(function: row.function, index: index))
                if !row.reads.isEmpty {
                    demands[row.kind, default: EventReads()].all.formUnion(row.reads)
                    demands[row.kind, default: EventReads()].readers.append((index, row.reads))
                }
            }
            self.listeners = listeners
            reads = demands.isEmpty ? nil : demands
            stateCount = listeners.keys.count { $0.delivery == .latest }
            let edgeSlots = listeners.keys.contains { $0.delivery == .edge } ? ConfigScriptCallbackQueue
                .edgeCapacity : 0
            windowSlots = listeners.keys.contains { $0.delivery == .latestPerWindow }
                ? ConfigScriptCallbackQueue.windowStateCapacity : 0
            capacity = ConfigScriptCallbackQueue.capacity + stateCount + edgeSlots + windowSlots
        }
    }

    struct Declaration {
        let fullQueueDiagnostic: String
        let reads: ConfigScriptReads
    }

    struct EventReads {
        var all: ConfigScriptReads = []
        var readers: [(function: Int, reads: ConfigScriptReads)] = []

        func demand(
            excluding causes: borrowing ConfigScriptListenerMask?,
            filtering sample: borrowing ConfigScriptListenerMask?
        ) -> ConfigScriptReads {
            if causes == nil, sample == nil { return all }
            var demand: ConfigScriptReads = []
            for reader in readers
                where !ConfigScriptCallbackQueue.excludes(reader.function, by: causes, filtering: sample)
            {
                demand.formUnion(reader.reads)
            }
            return demand
        }
    }

    enum Trigger {
        case launchResult
        case function(Int, ConfigScriptCapture)
        case title(ConfigScriptWindowTitle)
        case causedTitle(ConfigScriptWindowTitle, excluding: ConfigScriptListenerMask)
        case event(
            ConfigScriptEventKind,
            ConfigScriptNativeEvent,
            excluding: ConfigScriptListenerMask?,
            capture: ConfigScriptCapture?
        )
    }

    struct Work {
        var trigger: Trigger
        var missed: UInt64 = 0
        var focus: ConfigScriptFocusBaseline?
    }

    enum Dequeued {
        case ignored
        case launchResult
        case function(Int)
    }

    struct InFlight {
        var capture: ConfigScriptCapture?
        var event: ConfigScriptQueuedEvent?
        var missed: UInt64 = 0
        var excluded: ConfigScriptListenerMask?
        var filtered = ConfigScriptEventFiltering.ResidentMask()
        var listenerIndex = 0
        var listeners: ArraySlice<Listener>?

        var cause: ConfigScriptEventCause {
            ConfigScriptEventCause(function: listenerIndex, ancestors: excluded ?? [])
        }

        mutating func nextListener() -> Int? {
            while let function = listeners?.popFirst() {
                if excluded?.contains(function.index) == true { continue }
                if filtered.contains(function.index) { continue }
                listenerIndex = function.index
                return function.function
            }
            return nil
        }

        mutating func nextEventArgument() -> ConfigScriptQueuedEvent? {
            if listeners?.isEmpty == false { return event }
            return event.take()
        }
    }

    func prepareEvent(
        _ kind: ConfigScriptEventKind, capture: ConfigScriptCapture?, focus: ConfigScriptFocusBaseline?,
        into slot: inout InFlight, controller: WMController
    ) -> Dequeued {
        guard let handlers = listeners[kind] else {
            slot = InFlight()
            return .ignored
        }
        var index = handlers.startIndex
        while index < handlers.endIndex {
            let listener = handlers[index].index
            if slot.excluded?.contains(listener) != true, !slot.filtered.contains(listener) { break }
            handlers.formIndex(after: &index)
        }
        guard index < handlers.endIndex else {
            slot = InFlight()
            return .ignored
        }
        let function = handlers[index].function
        slot.listenerIndex = handlers[index].index
        handlers.formIndex(after: &index)
        if index < handlers.endIndex { slot.listeners = handlers[index...] }
        slot.capture = capture ?? eventCapture(
            kind, excluding: slot.excluded, filtering: slot.filtered.readsMask, controller: controller, focus: focus
        )
        return .function(function)
    }
}

extension ConfigScriptEventKind {
    var countsLatestReplacements: Bool {
        self == .appActivated || self == .appDeactivated
    }

    var isWindowGeometry: Bool {
        self == .windowMoved || self == .windowResized
    }
}
