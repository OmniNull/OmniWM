// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMScriptHost
#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

@MainActor
final class ConfigScriptCallbackQueue {
    let generation: ConfigScriptGeneration
    let ruleApplyGeneration = ConfigScriptCallbackQueue.nextRuleApplyGeneration()
    let declarations: [Int: Declaration]
    let listeners: [ConfigScriptEventKind: [Listener]]
    private let eventReads: [ConfigScriptEventKind: EventReads]?
    private var filtering: ConfigScriptEventFiltering
    private var snapshotPool = ConfigScriptSnapshotPool()
    private var work: [Work?]
    private var pendingEvents: [ConfigScriptEventKind: Int] = [:]
    private var pendingWindowStates: [WindowStateKey: Int] = [:]
    private var lastWindowStateSlot: Int?
    private var missedWindowStates: UInt64 = 0
    var feedback = ConfigScriptEventFeedback()
    private var head = 0
    private var pendingCount = 0
    private var pendingEdges = 0
    private var lastEdgeSlot = 0
    private var missedEdges: UInt64 = 0
    private var outstandingPresses = 0
    private weak var executionController: WMController?
    private var state = WorkerState.starting
    private var parkWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var worker: Task<Void, Never>?
    var launchDeliveries: [ConfigScriptLaunchDelivery] = []

    init(
        generation: ConfigScriptGeneration, bindings: [ConfigScriptBinding], commands: [ConfigScriptNamedCommand],
        events: [ConfigScriptEventListener], fullQueueDiagnostic: (String, Int) -> String
    ) {
        self.generation = generation
        var sites: [Int: Declaration] = [:]
        for row in bindings {
            if case let .configFunction(function) = row.command {
                sites[function] = Declaration(
                    fullQueueDiagnostic: fullQueueDiagnostic(row.source, row.line),
                    reads: row.reads
                )
            }
        }
        for row in commands {
            sites[row.function] = Declaration(
                fullQueueDiagnostic: fullQueueDiagnostic(row.source, row.line),
                reads: row.reads
            )
        }
        declarations = sites
        let configuration = EventConfiguration(events)
        listeners = configuration.listeners
        eventReads = configuration.reads
        let workCapacity = configuration.capacity + ConfigScriptLaunchJobs.limit
        work = [Work?](repeating: nil, count: workCapacity)
        filtering = ConfigScriptEventFiltering(events: events, capacity: workCapacity)
        pendingEvents.reserveCapacity(configuration.stateCount)
        pendingWindowStates.reserveCapacity(configuration.windowSlots)
    }

    var hasCloseListener: Bool {
        listeners[.windowClose] != nil
    }

    var isRetired: Bool {
        state.isRetired
    }

    var isParked: Bool {
        if case .parked = state { return true }
        return false
    }

    var hasPendingWork: Bool {
        pendingCount != 0
    }

    func waitUntilParked() async {
        guard worker != nil, !isParked else { return }
        await withCheckedContinuation { parkWaiters.append($0) }
    }

    private func notifyParkWaiters() {
        guard !parkWaiters.isEmpty else { return }
        for waiter in parkWaiters { waiter.resume() }
        parkWaiters.removeAll()
    }

    var hasCapacity: Bool {
        outstandingPresses < Self.capacity
    }

    static func enqueue(
        _ function: Int, in queue: inout ConfigScriptCallbackQueue?, controller: WMController
    ) -> ExternalCommandResult {
        guard let queue, let reads = queue.declarations[function]?.reads else { return .notFound }
        return queue.enqueue(function, reads: reads, controller: controller)
    }

    static func enqueueResolved(
        _ function: Int, reads: ConfigScriptReads, in queue: inout ConfigScriptCallbackQueue?, controller: WMController
    ) -> ExternalCommandResult {
        guard let queue, !queue.isRetired else { return .notFound }
        return queue.enqueue(function, reads: reads, controller: controller)
    }

    private func enqueue(
        _ function: Int, reads: ConfigScriptReads, controller: WMController
    ) -> ExternalCommandResult {
        guard hasCapacity else { return .windowActionFailed }
        outstandingPresses += 1
        _ = append(Work(trigger: .function(function, capture(reads: reads, controller: controller))))
        wake(controller)
        return .executed
    }

    func hasPendingMinimize(_ token: WindowToken, epoch: UInt64) -> Bool {
        pendingWindowStates[.window(.windowMinimize, token, epoch)] != nil
    }

    func recordMissedMinimizations(_ count: Int) {
        if !allExcluded(.windowMinimize, by: feedback.currentExclusions) { recordMissedWindowStates(UInt64(count)) }
    }

    private func recordMissedWindowStates(_ count: UInt64) {
        missedWindowStates += count
        if let slot = lastWindowStateSlot, !pendingWindowStates.isEmpty { work[slot]?.missed = missedWindowStates }
    }

    func recordMissedEdges(_ count: Int, kind: ConfigScriptEventKind) {
        if !allExcluded(kind, by: feedback.currentExclusions) { recordMissedEdges(count) }
    }

    private func recordMissedEdges(_ count: Int) {
        missedEdges += UInt64(count)
        if pendingEdges > 0 { work[lastEdgeSlot]?.missed = missedEdges }
    }

    func enqueue(
        _ kind: ConfigScriptEventKind, argument: consuming ConfigScriptNativeEvent, controller: WMController
    ) {
        if case .retired = state { return }
        let mask = feedback.exclusions(for: kind, argument: argument, controller: controller)
        if stage(kind, consume argument, excluding: mask, manager: controller.workspaceManager, capture: {
            eventCapture(kind, excluding: $0, filtering: $1, controller: controller)
        }) { wake(controller) }
    }

    static func publish(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        in queue: inout ConfigScriptCallbackQueue?, manager: WorkspaceManager, observer: ConfigScriptEventObservers
    ) {
        guard let queue else { return }
        let confirmed = kind == .windowFullscreen ? observer.confirmingFullscreen(for: queue.ruleApplyGeneration)?
            .excludingSelf : nil
        queue.enqueue(kind, consume event, manager: manager, input: observer.nativeInput, confirmed: confirmed)
    }

    private func enqueue(
        _ kind: ConfigScriptEventKind, _ event: consuming ConfigScriptNativeEvent,
        manager: WorkspaceManager, input: ConfigScriptEventInput, confirmed: ConfigScriptListenerMask?
    ) {
        if case .retired = state { return }
        var mask = feedback.currentExclusions
        if kind == .windowClose, let token = event.windowToken {
            mask = feedback.closeExclusions(token: token)
        } else if let confirmed {
            mask = Self.combined(mask, confirmed)
        }
        if stage(kind, consume event, excluding: mask, manager: manager, capture: { excluded, filtered in
            if eventReads?[kind] != nil {
                guard let controller = executionController else { return nil }
                return eventCapture(kind, excluding: excluded, filtering: filtered, controller: controller)
            }
            return ConfigScriptCapture(
                target: manager.configScriptTarget(session: input.session.identity, apps: input.apps), snapshot: nil
            )
        }) { wake(nil) }
    }

    private func stage(
        _ kind: ConfigScriptEventKind, _ argument: consuming ConfigScriptNativeEvent,
        excluding excluded: ConfigScriptListenerMask?, manager: WorkspaceManager,
        capture: (borrowing ConfigScriptListenerMask?, borrowing ConfigScriptListenerMask?) -> ConfigScriptCapture?
    ) -> Bool {
        let sample = filtering.exclusions(for: kind) { $0.matches(kind, event: argument) }
        if sample.excludesAll { return false }
        if sample.applied, excluded != nil, allExcluded(kind, by: excluded, filtering: sample.excluded) { return false }
        let slot: Int
        switch kind.delivery {
        case .edge:
            if !sample.applied, allExcluded(kind, by: excluded) { return false }
            guard pendingEdges < Self.edgeCapacity else {
                recordMissedEdges(1)
                return false
            }
            guard let capture = capture(excluded, sample.excluded) else { return false }
            slot = append(Work(
                trigger: .event(kind, consume argument, excluding: excluded, capture: consume capture),
                missed: missedEdges
            ))
            lastEdgeSlot = slot
            pendingEdges += 1
        case .latest:
            guard let index = stageLatest(
                kind, consume argument, excluding: excluded, focus: manager.configScriptFocusBaseline
            ) else { return false }
            slot = index
        case .latestPerWindow:
            guard let key = Self.windowKey(kind, argument),
                  let index = storeWindowState(
                      .event(kind, consume argument, excluding: excluded, capture: nil),
                      key: key,
                      kind: kind,
                      excluding: excluded,
                      focus: manager.configScriptFocusBaseline
                  ) else { return false }
            slot = index
        }
        filtering.store(consume sample, at: slot)
        return true
    }

    private func stageLatest(
        _ kind: ConfigScriptEventKind, _ argument: consuming ConfigScriptNativeEvent,
        excluding excluded: ConfigScriptListenerMask?, focus: @autoclosure () -> ConfigScriptFocusBaseline
    ) -> Int? {
        let slot = pendingEvents[kind]
        if slot == nil || kind.countsLatestReplacements, allExcluded(kind, by: excluded) { return nil }
        let next = Work(
            trigger: .event(kind, consume argument, excluding: excluded, capture: nil),
            missed: kind.countsLatestReplacements ? slot.map { work[$0]!.missed &+ 1 } ?? 0 : 0,
            focus: focus()
        )
        if let slot {
            work[slot] = consume next
            return slot
        }
        let index = append(consume next)
        pendingEvents[kind] = index
        return index
    }

    private func allExcluded(
        _ kind: ConfigScriptEventKind, by mask: borrowing ConfigScriptListenerMask?,
        filtering sample: borrowing ConfigScriptListenerMask? = nil
    ) -> Bool {
        if mask == nil, sample == nil { return false }
        guard let index = listeners.index(forKey: kind) else { return false }
        return Self.allExcluded(in: listeners.values[index], by: mask, filtering: sample)
    }

    func enqueueTitle(_ title: consuming ConfigScriptWindowTitle, controller: WMController) {
        if case .retired = state { return }
        let key = WindowStateKey.window(.windowTitle, title.token, title.epoch)
        let excluded = feedback.currentExclusions
        let sample = filtering.exclusions(for: .windowTitle) { $0.matchesBundle(title.bundle) }
        if sample.excludesAll { return }
        if sample.applied, excluded != nil,
           allExcluded(.windowTitle, by: excluded, filtering: sample.excluded) { return }
        let trigger: Trigger
        if let excluded {
            trigger = .causedTitle(consume title, excluding: excluded)
        } else {
            trigger = .title(consume title)
        }
        let focus = controller.workspaceManager.configScriptFocusBaseline
        if let index = storeWindowState(
            consume trigger,
            key: key,
            kind: .windowTitle,
            excluding: excluded,
            focus: focus
        ) {
            filtering.store(consume sample, at: index)
            wake(controller)
        }
    }

    private func storeWindowState(
        _ trigger: consuming Trigger, key: WindowStateKey, kind: ConfigScriptEventKind,
        excluding: ConfigScriptListenerMask?, focus: ConfigScriptFocusBaseline
    ) -> Int? {
        let geometry = kind.isWindowGeometry
        if geometry, allExcluded(kind, by: excluding) { return nil }
        if let slot = pendingWindowStates[key] {
            work[slot]!.trigger = trigger
            work[slot]!.focus = focus
            if geometry { work[slot]!.missed &+= 1 }
            return slot
        }
        if !geometry, let excluding, allExcluded(kind, by: excluding) { return nil }
        guard pendingWindowStates.count < Self.windowStateCapacity else {
            if !geometry { recordMissedWindowStates(1) }
            return nil
        }
        let slot = append(Work(trigger: trigger, missed: geometry ? 0 : missedWindowStates, focus: focus))
        if !geometry { lastWindowStateSlot = slot }
        pendingWindowStates[key] = slot
        return slot
    }

    func prepareMonitorFrames(for controller: WMController) {
        snapshotPool.prepareMonitorFrames(for: controller)
    }

    func capture(
        reads: ConfigScriptReads, controller: WMController, focus: ConfigScriptFocusBaseline? = nil
    ) -> ConfigScriptCapture {
        let target = controller.configScriptTarget(focus: focus)
        let snapshot = reads.isEmpty ? nil : controller.configScriptSnapshot(
            reads: reads, target: target, pool: &snapshotPool
        )
        return ConfigScriptCapture(target: target, snapshot: snapshot)
    }

    func eventCapture(
        _ kind: ConfigScriptEventKind, excluding functions: borrowing ConfigScriptListenerMask?,
        filtering sample: borrowing ConfigScriptListenerMask?, controller: WMController,
        focus: ConfigScriptFocusBaseline? = nil
    ) -> ConfigScriptCapture {
        guard let demand = eventReads?[kind] else { return capture(reads: [], controller: controller, focus: focus) }
        let reads = demand.demand(excluding: functions, filtering: sample)
        return capture(reads: reads, controller: controller, focus: focus)
    }

    func append(_ next: consuming Work) -> Int {
        let slot = (head + pendingCount) % work.count
        work[slot] = next
        pendingCount += 1
        return slot
    }
}

extension ConfigScriptCallbackQueue {
    func wake(_ controller: WMController?) {
        #if OMNIWM_CONFIG_CALLBACK_TRACE
            ConfigScriptLatencyTrace.mark(.enqueued)
        #endif
        switch state {
        case .working,
             .retired: return
        case .starting:
            if let controller { executionController = controller }
            state = .working
        case let .parked(continuation):
            if let controller { executionController = controller }
            state = .working
            continuation.resume()
        }
    }

    func activate(owner: ConfigScriptController, controller: WMController?, timerSetup: Task<Void, Never>?) {
        precondition(worker == nil)
        executionController = controller
        worker = Task { @MainActor [weak owner] in
            await timerSetup?.value
            defer { self.workerFinished() }
            var slot = InFlight()
            while !self.isRetired {
                if self.pendingCount == 0 {
                    await withUnsafeContinuation { self.park($0) }
                    continue
                }
                guard let owner, let controller = self.executionController else { return self.retire() }
                repeat {
                    switch self.dequeue(into: &slot, controller: controller) {
                    case .ignored: break
                    case .launchResult: await self.deliverDequeuedLaunch(controller: controller, owner: owner)
                    case var .function(function):
                        let isEvent = slot.event != nil
                        repeat {
                            do throws(ConfigScriptError) {
                                let result = if let event = slot.nextEventArgument() {
                                    try await self.generation.invoke(
                                        function: function, queuedEvent: consume event, missed: slot.missed,
                                        snapshot: slot.capture?.snapshot
                                    )
                                } else {
                                    try await self.generation.invoke(
                                        function: function,
                                        target: slot.capture!.target,
                                        snapshot: slot.capture?.snapshot
                                    )
                                }
                                let mask = result.launchCaptureMask
                                if let commands = (consume result).batch {
                                    try await self.apply(
                                        commands, target: slot.capture!.target, cause: isEvent ? slot.cause : nil,
                                        controller: controller, owner: owner, captureMask: mask
                                    )
                                }
                            } catch { self.report(error, to: owner) }
                            guard let next = slot.nextListener(), !Task.isCancelled else { break }
                            function = next
                        } while true
                        self.finish(&slot, isEvent: isEvent)
                    }
                } while self.pendingCount != 0 && !self.isRetired
            }
        }
    }

    private func workerFinished() {
        worker = nil
        notifyParkWaiters()
    }

    private func park(_ continuation: UnsafeContinuation<Void, Never>) {
        guard pendingCount == 0, !isRetired else {
            continuation.resume()
            return
        }
        state = .parked(continuation)
        notifyParkWaiters()
    }

    private func finish(_ slot: inout InFlight, isEvent: Bool) {
        if !isEvent {
            outstandingPresses -= 1
            slot.capture = nil
        } else {
            slot.event = nil
            slot.capture = nil
            if slot.excluded != nil { slot.excluded = nil }
            slot.filtered.clear()
            if slot.listeners != nil { slot.listeners = nil }
        }
    }

    func retire() {
        if case .retired = state { return }
        let previous = state
        state = .retired
        generation.retireTimers()
        worker?.cancel()
        if case let .parked(continuation) = previous { continuation.resume() }
        work.removeAll()
        launchDeliveries.removeAll()
        snapshotPool = ConfigScriptSnapshotPool()
        pendingEvents.removeAll()
        pendingWindowStates.removeAll()
        filtering.retire()
        feedback = ConfigScriptEventFeedback()
        pendingCount = 0
    }

    private func dequeue(into slot: inout InFlight, controller: WMController) -> Dequeued {
        #if OMNIWM_SCRIPT_ARC_AUDIT
            script_arc_check_dequeue()
        #endif
        let queueSlot = head
        if lastWindowStateSlot == queueSlot { lastWindowStateSlot = nil }
        let next = work[queueSlot].take()!
        head = (head + 1) % work.count
        pendingCount -= 1
        slot.missed = next.missed
        let focus = next.focus
        switch (consume next).trigger {
        case .launchResult:
            return .launchResult
        case let .function(id, capture):
            slot.capture = consume capture
            return .function(id)
        case let .title(title):
            pendingWindowStates.removeValue(forKey: .window(.windowTitle, title.token, title.epoch))
            slot.event = .title(consume title)
            filtering.take(at: queueSlot, into: &slot.filtered)
            return prepareEvent(.windowTitle, capture: nil, focus: focus, into: &slot, controller: controller)
        case let .causedTitle(title, excluded):
            pendingWindowStates.removeValue(forKey: .window(.windowTitle, title.token, title.epoch))
            slot.event = .title(consume title)
            filtering.take(at: queueSlot, into: &slot.filtered)
            slot.excluded = excluded
            return prepareEvent(.windowTitle, capture: nil, focus: focus, into: &slot, controller: controller)
        case let .event(kind, payload, excluded, queuedCapture):
            switch kind.delivery {
            case .edge: pendingEdges -= 1
            case .latest: pendingEvents.removeValue(forKey: kind)
            case .latestPerWindow:
                if let key = Self.windowKey(kind, payload) { pendingWindowStates.removeValue(forKey: key) }
            }
            var payload = consume payload
            payload.attachCapturedSession(queuedCapture!.target.sessionID)
            slot.event = .native(consume payload)
            filtering.take(at: queueSlot, into: &slot.filtered)
            slot.excluded = excluded
            return prepareEvent(kind, capture: queuedCapture, focus: focus, into: &slot, controller: controller)
        }
    }
}
