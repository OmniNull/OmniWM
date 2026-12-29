// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import os
import Synchronization

struct IPCCommandIntake: Sendable {
    let perform: @MainActor @Sendable (WMController) -> ExternalCommandResult
    let completion: @MainActor @Sendable (ExternalCommandResult) -> Void

    @MainActor
    func run(on controller: WMController) {
        let result = perform(controller)
        if case let .pending(task) = result {
            Task { await completion(task.value) }
        } else {
            completion(result)
        }
    }
}

struct LeftMouseDownIntake: Sendable {
    let location: CGPoint
    let modifiers: CGEventFlags
    let timestamp: CGEventTimestamp
    let windowServerFrames: [WindowToken: CGRect]
    var dragTarget: (location: CGPoint, windowId: Int)?
    var clickCount: Int64 = 1
    var scriptGeometryGeneration: UInt64 = 0
    var scriptGeometryWindowID: UInt32 = 0
}

struct MouseScrollIntake: Sendable {
    var location: CGPoint
    var deltaX: CGFloat
    var deltaY: CGFloat
    let momentumPhase: UInt32
    let phase: UInt32
    let modifiersRawValue: UInt64
    var isContinuous: Bool = false
    var senderId: UInt64?

    private static let axisEpsilon: CGFloat = 0.001

    var modifiers: CGEventFlags {
        CGEventFlags(rawValue: modifiersRawValue)
    }

    func matches(_ other: MouseScrollIntake) -> Bool {
        modifiersRawValue == other.modifiersRawValue
            && momentumPhase == other.momentumPhase
            && phase == other.phase
            && isContinuous == other.isContinuous
            && senderId == other.senderId
    }

    func canCoalesce(_ other: MouseScrollIntake) -> Bool {
        axisSignature == other.axisSignature
    }

    mutating func accumulate(_ other: MouseScrollIntake) {
        deltaX += other.deltaX
        deltaY += other.deltaY
        location = other.location
    }

    private var axisSignature: (Int, Int) {
        (Self.signedAxis(deltaX), Self.signedAxis(deltaY))
    }

    private static func signedAxis(_ delta: CGFloat) -> Int {
        guard abs(delta) > axisEpsilon else { return 0 }
        return delta > 0 ? 1 : -1
    }
}

@MainActor
protocol EventIntakeSink: AnyObject {
    func handleIntakeEvent(_ stamped: StampedIntakeEvent)
}

@MainActor
final class EventIntake {
    struct EventCategoryPerformanceSnapshot: Equatable, Sendable {
        let acceptedEvents: UInt64
        let coalescedEvents: UInt64
        let deliveredEvents: UInt64
    }

    struct PerformanceSnapshot: Equatable, Sendable {
        let acceptedEvents: UInt64
        let coalescedEvents: UInt64
        let deliveredEvents: UInt64
        let drainBatches: UInt64
        let currentQueueDepth: Int
        let maximumQueueDepth: Int
        let maximumBatchSize: Int
        let cgsCreatedEvents: EventCategoryPerformanceSnapshot
        let cgsDestroyedEvents: EventCategoryPerformanceSnapshot
        let cgsFrameChangedEvents: EventCategoryPerformanceSnapshot
        let axLifecycleEvents: EventCategoryPerformanceSnapshot
        let axFocusedWindowChangedEvents: EventCategoryPerformanceSnapshot
        let axTitleChangedEvents: EventCategoryPerformanceSnapshot
    }

    private struct Buffer {
        var isOpen = false
        var drainScheduled = false
        var nextSeq: UInt64 = 1
        var orderedEvents: [StampedIntakeEvent] = []
        var spareOrderedEvents: [StampedIntakeEvent] = []
        var hasPendingLeftMouseButtonEvent = false
        var pendingCGSFrameWindowIds: Set<UInt32> = []
        var pendingAXTitleWindowIds: Set<UInt32> = []
        var openMouseMovedSeq: UInt64?
        var openLeftDraggedSeq: UInt64?
        var openRightDraggedSeq: UInt64?
        var openScrollSeq: UInt64?
        var performanceCounters: IntakePerformanceCounters?

        mutating func closeMouseCoalescingWindows() {
            openMouseMovedSeq = nil
            openLeftDraggedSeq = nil
            openRightDraggedSeq = nil
            openScrollSeq = nil
        }

        mutating func closeMouseCoalescingWindows(keeping kept: WritableKeyPath<Buffer, UInt64?>) {
            let keptSeq = self[keyPath: kept]
            closeMouseCoalescingWindows()
            self[keyPath: kept] = keptSeq
        }

        mutating func mergesScroll(_ payload: MouseScrollIntake) -> Bool {
            closeMouseCoalescingWindows(keeping: \.openScrollSeq)
            if let openSeq = openScrollSeq,
               let index = orderedEvents.lastIndex(where: { $0.seq == openSeq }),
               case let .mouseScroll(existing) = orderedEvents[index].event
            {
                if existing.matches(payload), existing.canCoalesce(payload) {
                    var merged = existing
                    merged.accumulate(payload)
                    orderedEvents[index] = orderedEvents[index].replacingEvent(with: .mouseScroll(merged))
                    return true
                }
                closeMouseCoalescingWindows()
            }
            openScrollSeq = nextSeq
            return false
        }
    }

    private nonisolated let buffer = OSAllocatedUnfairLock(initialState: Buffer())
    nonisolated let scriptApplicationRegistration = Atomic<UInt64>(0)
    private weak var sink: EventIntakeSink?
    private(set) var isDeliveringEvents = false
    private var alternateSink: (@MainActor (StampedIntakeEvent) -> Void)?

    nonisolated var lastSeq: UInt64 {
        buffer.withLock { $0.nextSeq - 1 }
    }

    nonisolated var hasPendingEvents: Bool {
        buffer.withLock { !$0.orderedEvents.isEmpty }
    }

    nonisolated func beginPerformanceCapture() {
        buffer.withLock { state in
            state.performanceCounters = IntakePerformanceCounters(
                maximumQueueDepth: state.orderedEvents.count
            )
        }
    }

    nonisolated func performanceSnapshot() -> PerformanceSnapshot? {
        buffer.withLock { state in
            state.performanceCounters?.snapshot(currentQueueDepth: state.orderedEvents.count)
        }
    }

    nonisolated func endPerformanceCapture() -> PerformanceSnapshot? {
        buffer.withLock { state in
            let snapshot = state.performanceCounters?.snapshot(
                currentQueueDepth: state.orderedEvents.count
            )
            state.performanceCounters = nil
            return snapshot
        }
    }

    @discardableResult
    nonisolated static func post(_ event: IntakeEvent) -> Bool {
        activeIntake.withLock { $0 }?.enqueue(event) ?? false
    }

    nonisolated static func currentSeq() -> UInt64 {
        activeIntake.withLock { $0 }?.lastSeq ?? 0
    }

    func open(sink: EventIntakeSink) {
        alternateSink = nil
        self.sink = sink
        buffer.withLock { $0.isOpen = true }
        activeIntake.withLock { $0 = self }
    }

    func routeOpenIntake(to handler: @escaping @MainActor (StampedIntakeEvent) -> Void) {
        alternateSink = handler
        sink = nil
    }

    func close() {
        activeIntake.withLock { active in
            if active === self {
                active = nil
            }
        }
        let dropped = buffer.withLock { state -> [StampedIntakeEvent] in
            var dropped: [StampedIntakeEvent] = []
            swap(&dropped, &state.orderedEvents)
            state.isOpen = false
            state.drainScheduled = false
            state.orderedEvents.removeAll(keepingCapacity: false)
            state.spareOrderedEvents.removeAll(keepingCapacity: false)
            state.hasPendingLeftMouseButtonEvent = false
            state.pendingCGSFrameWindowIds.removeAll(keepingCapacity: false)
            state.pendingAXTitleWindowIds.removeAll(keepingCapacity: false)
            state.closeMouseCoalescingWindows()
            return dropped
        }
        sink = nil
        alternateSink = nil
        completeDroppedCommands(dropped)
    }

    @discardableResult
    nonisolated func enqueue(_ event: IntakeEvent) -> Bool {
        let (didEnqueue, shouldScheduleDrain) = buffer.withLock { state -> (Bool, Bool) in
            guard state.isOpen else { return (false, false) }
            if state.performanceCounters == nil {
                stampAndCoalesce(event, into: &state)
            } else {
                let sequenceBefore = state.nextSeq
                stampAndCoalesce(event, into: &state)
                let wasCoalesced = state.nextSeq == sequenceBefore
                let queueDepth = state.orderedEvents.count
                state.performanceCounters?.recordAccepted(
                    event,
                    coalesced: wasCoalesced,
                    queueDepth: queueDepth
                )
            }
            guard !state.drainScheduled else { return (true, false) }
            state.drainScheduled = true
            return (true, true)
        }
        if shouldScheduleDrain {
            scheduleDrain()
        }
        return didEnqueue
    }

    func drainNow() {
        drainPendingEventsOnMainRunLoop()
    }

    private func completeDroppedCommands(_ dropped: [StampedIntakeEvent]) {
        for stamped in dropped {
            if case let .ipcCommand(intake) = stamped.event {
                intake.completion(.ignoredDisabled)
            }
        }
    }

    private nonisolated func stampAndCoalesce(_ event: IntakeEvent, into state: inout Buffer) {
        switch event {
        case let .cgs(.frameChanged(windowId)):
            state.closeMouseCoalescingWindows()
            guard state.pendingCGSFrameWindowIds.insert(windowId).inserted else { return }

        case let .axWindow(.titleChanged(_, windowId, _)):
            state.closeMouseCoalescingWindows()
            guard state.pendingAXTitleWindowIds.insert(windowId).inserted else { return }

        case let .cgs(.closed(windowId)),
             let .cgs(.destroyed(windowId, _)):
            removePendingCGSFrameEvents(windowId: windowId, state: &state)
            state.closeMouseCoalescingWindows()

        case .leftMouseDown,
             .leftMouseUp:
            state.hasPendingLeftMouseButtonEvent = true
            state.closeMouseCoalescingWindows()

        case .mouseDragged(button: .left, _),
             .modifierMouseMove(_, released: false):
            state.closeMouseCoalescingWindows(keeping: \.openLeftDraggedSeq)
            if updatePendingEvent(seq: state.openLeftDraggedSeq, in: &state, to: event) { return }
            state.openLeftDraggedSeq = state.nextSeq

        case .mouseDragged(button: .right, _),
             .modifierMouseResizeDragged:
            state.closeMouseCoalescingWindows(keeping: \.openRightDraggedSeq)
            if updatePendingEvent(seq: state.openRightDraggedSeq, in: &state, to: event) { return }
            state.openRightDraggedSeq = state.nextSeq

        case .mouseMoved:
            state.closeMouseCoalescingWindows(keeping: \.openMouseMovedSeq)
            if updatePendingEvent(seq: state.openMouseMovedSeq, in: &state, to: event) {
                return
            }
            state.openMouseMovedSeq = state.nextSeq

        case let .mouseScroll(payload):
            if state.mergesScroll(payload) {
                return
            }

        default:
            state.closeMouseCoalescingWindows()
        }

        state.orderedEvents.append(StampedIntakeEvent(seq: state.nextSeq, event: event))
        state.nextSeq += 1
    }

    private nonisolated func updatePendingEvent(
        seq: UInt64?,
        in state: inout Buffer,
        to event: IntakeEvent
    ) -> Bool {
        guard let seq, let index = state.orderedEvents.lastIndex(where: { $0.seq == seq }) else { return false }
        state.orderedEvents[index] = state.orderedEvents[index].replacingEvent(with: event)
        return true
    }

    nonisolated func removePendingMouseEvents(includingButtons: Bool) {
        buffer.withLock { state in
            if includingButtons {
                state.hasPendingLeftMouseButtonEvent = false
            }
            state.closeMouseCoalescingWindows()
            state.orderedEvents.removeAll { stamped in
                switch stamped.event {
                case .leftMouseDown,
                     .leftMouseUp,
                     .modifierMouseMove(_, released: true),
                     .modifierMouseResizeReleased:
                    return includingButtons
                case .mouseDragged,
                     .modifierMouseMove(_, released: false),
                     .modifierMouseResizeDragged,
                     .mouseMoved,
                     .mouseScroll:
                    return true
                default:
                    return false
                }
            }
        }
    }

    private nonisolated func removePendingCGSFrameEvents(windowId: UInt32, state: inout Buffer) {
        guard state.pendingCGSFrameWindowIds.remove(windowId) != nil else { return }
        state.orderedEvents.removeAll { stamped in
            if case let .cgs(.frameChanged(pendingWindowId)) = stamped.event {
                return pendingWindowId == windowId
            }
            return false
        }
    }
}

extension EventIntake {
    private nonisolated func scheduleDrain() {
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated {
                self.drainPendingEventsOnMainRunLoop()
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    private func drainPendingEventsOnMainRunLoop() {
        var events = buffer.withLock { state -> [StampedIntakeEvent] in
            var events: [StampedIntakeEvent] = []
            swap(&events, &state.spareOrderedEvents)
            events.removeAll(keepingCapacity: true)
            swap(&events, &state.orderedEvents)
            state.hasPendingLeftMouseButtonEvent = false
            state.pendingCGSFrameWindowIds.removeAll(keepingCapacity: true)
            state.pendingAXTitleWindowIds.removeAll(keepingCapacity: true)
            state.closeMouseCoalescingWindows()
            state.drainScheduled = false
            state.performanceCounters?.recordDrain(events)
            return events
        }
        defer {
            events.removeAll(keepingCapacity: true)
            recycleDrainedEvents(events)
        }
        guard let sink else { return deliverToAlternateSink(events) }
        deliver(events, to: sink.handleIntakeEvent)
    }

    @inline(never)
    private func deliverToAlternateSink(_ events: [StampedIntakeEvent]) {
        if let alternateSink { deliver(events, to: alternateSink) }
    }

    @inline(__always)
    private func deliver(_ events: [StampedIntakeEvent], to receive: (StampedIntakeEvent) -> Void) {
        let wasDeliveringEvents = isDeliveringEvents
        isDeliveringEvents = true
        defer { isDeliveringEvents = wasDeliveringEvents }
        for stamped in events {
            EventIntakeTrace.measure(stamped) { receive(stamped) }
        }
    }

    private nonisolated func recycleDrainedEvents(_ events: [StampedIntakeEvent]) {
        buffer.withLock { state in
            guard state.isOpen,
                  events.capacity > state.spareOrderedEvents.capacity
            else { return }
            state.spareOrderedEvents = events
        }
    }

    nonisolated func recordPendingLeftMouseDragTarget(
        at location: CGPoint, windowId: Int?, timestamp: CGEventTimestamp, hasActivePress: Bool = false
    ) -> Bool {
        buffer.withLock { state in
            guard state.hasPendingLeftMouseButtonEvent else { return false }
            let pressIndex = state.orderedEvents.lastIndex { stamped in
                guard case let .leftMouseDown(press) = stamped.event else { return false }
                return press.timestamp <= timestamp
            }

            if let windowId {
                guard let pressIndex, case var .leftMouseDown(press) = state.orderedEvents[pressIndex].event else {
                    return false
                }
                if press.dragTarget == nil {
                    press.dragTarget = (location, windowId)
                    state.orderedEvents[pressIndex] = state.orderedEvents[pressIndex]
                        .replacingEvent(with: .leftMouseDown(press))
                }
                return true
            }

            guard pressIndex != nil || hasActivePress else { return false }
            let start = pressIndex.map { $0 + 1 } ?? state.orderedEvents.startIndex
            if let boundary = state.orderedEvents[start...].firstIndex(where: { stamped in
                switch stamped.event {
                case .leftMouseDown,
                     .leftMouseUp: return true
                default: return false
                }
            }), case let .leftMouseUp(location, _) = state.orderedEvents[boundary].event {
                state.orderedEvents[boundary] = state.orderedEvents[boundary]
                    .replacingEvent(with: .leftMouseUp(location: location, receivedDragWithoutWindow: true))
                return true
            }
            return pressIndex != nil
        }
    }
}

extension EventIntake {
    nonisolated static var active: EventIntake? {
        activeIntake.withLock { $0 }
    }

    nonisolated static var activeApplicationRegistration: UInt64 {
        activeIntake.withLock { $0?.scriptApplicationRegistration.load(ordering: .acquiring) ?? 0 }
    }
}

private let activeIntake = OSAllocatedUnfairLock<EventIntake?>(initialState: nil)

extension EventIntake {
    func firstQueuedClose(in tokens: [WindowToken]) -> Int? {
        let candidates = tokens.map { token in
            (token: token, generation: AppAXContextRegistry.contexts[token.pid]?.callbackGeneration)
        }
        return buffer.withLock { state in
            var earliest: Int?
            for stamped in state.orderedEvents {
                let row: Int?
                switch stamped.event {
                case let .cgs(.closed(windowId)):
                    row = tokens.firstIndex { $0.windowId == Int(windowId) }
                case let .axWindow(.windowDestroyed(pid, ref, generation)):
                    row = candidates.firstIndex {
                        $0.token.pid == pid && $0.token.windowId == ref.windowId
                            && (generation == nil || $0.generation == generation)
                    }
                default:
                    continue
                }
                if let row, row < (earliest ?? tokens.count) { earliest = row }
            }
            return earliest
        }
    }
}
