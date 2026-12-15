// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import Foundation

enum AppAXFrameLane: Hashable, Sendable {
    case ordinary
    case park
    case closing
}

func skippedFrameApplyResult(
    for request: AppAXFrameWriteRequest,
    reason: AXFrameWriteFailureReason
) -> AXFrameApplyResult {
    AXFrameApplyResult(
        requestId: request.requestId,
        pid: request.pid,
        windowId: request.windowId,
        expectedWindow: request.expectedWindow,
        targetFrame: request.frame,
        currentFrameHint: request.currentFrameHint,
        writeResult: .skipped(
            targetFrame: request.frame,
            currentFrameHint: request.currentFrameHint,
            failureReason: reason,
            components: request.components
        ),
        traceRequestId: request.traceRequestId
    )
}

@MainActor
final class AppAXFrameMailbox {
    typealias Completion = @MainActor ([AXFrameApplyResult]) -> Void

    struct Item: Sendable {
        let submissionId: UInt64
        let index: Int
        let request: AppAXFrameWriteRequest
        let enqueuedAt: UInt64?
    }

    struct Drain: Sendable {
        let id: UInt64
        let items: [Item]
    }

    struct Delivery {
        let results: [AXFrameApplyResult]
        let completion: Completion

        @MainActor func deliver() {
            completion(results)
        }
    }

    struct Outcome {
        let drain: Drain?
        let deliveries: [Delivery]
    }

    private struct Submission {
        var results: [AXFrameApplyResult?]
        let completion: Completion

        mutating func record(_ result: AXFrameApplyResult, at index: Int) -> Bool? {
            guard results.indices.contains(index), results[index] == nil else { return nil }
            results[index] = result
            for slot in results.indices where results[slot] == nil {
                return false
            }
            return true
        }

        func completedResults() -> [AXFrameApplyResult] {
            var completed: [AXFrameApplyResult] = []
            completed.reserveCapacity(results.count)
            for index in results.indices {
                if let result = results[index] { completed.append(result) }
            }
            return completed
        }
    }

    private var nextSubmissionId: UInt64 = 1
    private var nextDrainId: UInt64 = 1
    private var submissions: [UInt64: Submission] = [:]
    private var pendingByWindowId: [Int: Item] = [:]
    private var activeDrain: Drain?
    private var isStopped = false
    private let lane: AppAXFrameLane

    nonisolated init(lane: AppAXFrameLane = .ordinary) {
        self.lane = lane
    }

    var pendingCount: Int {
        pendingByWindowId.count
    }

    var inFlightCount: Int {
        activeDrain?.items.count ?? 0
    }

    func inFlightFrameWrite(for windowId: Int) -> AppAXFrameWriteRequest? {
        activeDrain?.items.first { $0.request.windowId == windowId }?.request
    }

    func hasOutstandingFrameWrite(for windowId: Int) -> Bool {
        if pendingByWindowId.index(forKey: windowId) != nil { return true }
        guard let activeDrain else { return false }
        let items = activeDrain.items.span
        for index in items.indices where items[index].request.windowId == windowId {
            return true
        }
        return false
    }

    var runtimeDepths: AppAXMailboxDepths {
        switch lane {
        case .ordinary:
            AppAXMailboxDepths(
                ordinaryPending: pendingCount,
                ordinaryInFlight: inFlightCount
            )
        case .park:
            AppAXMailboxDepths(
                parkPending: pendingCount,
                parkInFlight: inFlightCount
            )
        case .closing:
            AppAXMailboxDepths(
                closingPending: pendingCount,
                closingInFlight: inFlightCount
            )
        }
    }

    func enqueue(
        _ requests: [AppAXFrameWriteRequest],
        callbackGeneration: UInt64 = 0,
        completion: @escaping Completion
    ) -> Outcome {
        guard !requests.isEmpty else {
            return Outcome(drain: nil, deliveries: [Delivery(results: [], completion: completion)])
        }
        let frameTraceActive = FrameApplyTrace.shared.isActive
        AppAXContextRuntimeMetrics.shared.noteSubmitted(requests.count, lane: lane)
        guard !isStopped else {
            if frameTraceActive {
                for request in requests {
                    recordTerminalTrace(
                        request,
                        outcome: "mailbox/stopped/terminal",
                        callbackGeneration: callbackGeneration
                    )
                }
            }
            return stoppedOutcome(requests, completion: completion)
        }

        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        let deliveries = enqueuePendingRequests(
            requests,
            callbackGeneration: callbackGeneration,
            frameTraceActive: frameTraceActive,
            completion: completion
        )

        let drain = startDrainIfIdle()
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: lane,
            pendingDelta: pendingCount - previousPendingCount,
            inFlightDelta: inFlightCount - previousInFlightCount
        )
        return Outcome(drain: drain, deliveries: deliveries)
    }

    private func enqueuePendingRequests(
        _ requests: [AppAXFrameWriteRequest],
        callbackGeneration: UInt64,
        frameTraceActive: Bool,
        completion: @escaping Completion
    ) -> [Delivery] {
        let submissionId = nextSubmissionId
        nextSubmissionId &+= 1
        submissions[submissionId] = Submission(
            results: Array(repeating: nil, count: requests.count),
            completion: completion
        )
        let capturesEnqueueTime = lane.supportsFrameEffectTracing
            && (AppAXContextRuntimeMetrics.shared.isActive || AXWriteLatencyTrace.shared.isActive)
        var deliveries: [Delivery] = []
        for (index, request) in requests.enumerated() {
            let enqueuedAt = capturesEnqueueTime
                ? DispatchTime.now().uptimeNanoseconds
                : nil
            if let superseded = pendingByWindowId.updateValue(
                Item(
                    submissionId: submissionId,
                    index: index,
                    request: request,
                    enqueuedAt: enqueuedAt
                ),
                forKey: request.windowId
            ) {
                AppAXContextRuntimeMetrics.shared.noteReplaced(lane: lane)
                if frameTraceActive {
                    recordTerminalTrace(
                        superseded.request,
                        outcome: "mailbox/superseded/terminal",
                        callbackGeneration: callbackGeneration,
                        relatedTraceId: request.traceRequestId,
                        submissionId: superseded.submissionId
                    )
                }
                resolve(
                    superseded,
                    result: skippedFrameApplyResult(for: superseded.request, reason: .cancelled),
                    deliveries: &deliveries
                )
            }
        }

        return deliveries
    }

    private func recordTerminalTrace(
        _ request: AppAXFrameWriteRequest,
        outcome: String,
        callbackGeneration: UInt64,
        relatedTraceId: UInt64 = 0,
        submissionId: UInt64 = 0
    ) {
        FrameApplyTrace.recordEvent(
            pid: request.pid,
            windowId: request.windowId,
            outcome: outcome,
            target: request.frame,
            requestId: request.requestId,
            traceRequestId: request.traceRequestId,
            relatedTraceId: relatedTraceId,
            callbackGeneration: callbackGeneration,
            lane: lane,
            submissionId: submissionId
        )
    }

    private func stoppedOutcome(
        _ requests: [AppAXFrameWriteRequest],
        completion: @escaping Completion
    ) -> Outcome {
        AppAXContextRuntimeMetrics.shared.noteCancelledCompletions(
            requests.count,
            lane: lane
        )
        return Outcome(
            drain: nil,
            deliveries: [
                Delivery(
                    results: requests.map {
                        skippedFrameApplyResult(for: $0, reason: .cancelled)
                    },
                    completion: completion
                )
            ]
        )
    }
}

extension AppAXFrameMailbox {
    func finish(drainId: UInt64, results: [AXFrameApplyResult]) -> Outcome {
        guard let drain = activeDrain, drain.id == drainId else {
            return Outcome(drain: nil, deliveries: [])
        }
        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        activeDrain = nil
        var deliveries: [Delivery] = []
        let items = drain.items
        for index in items.indices {
            let result = index < results.count
                ? results[index]
                : skippedFrameApplyResult(for: items[index].request, reason: .cancelled)
            resolve(items[index], result: result, deliveries: &deliveries)
        }
        let rotates = lane == .ordinary && previousPendingCount > 1 && items.count > 1
        let nextDrain = startDrainIfIdle(startingWith: rotates ? nextLeader(after: results) : nil)
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: lane,
            pendingDelta: pendingCount - previousPendingCount,
            inFlightDelta: inFlightCount - previousInFlightCount
        )
        return Outcome(drain: nextDrain, deliveries: deliveries)
    }

    func cancelAll() -> [Delivery] {
        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        var deliveries: [Delivery] = []
        if let activeDrain {
            for item in activeDrain.items {
                resolve(
                    item,
                    result: skippedFrameApplyResult(for: item.request, reason: .cancelled),
                    deliveries: &deliveries
                )
            }
        }
        for item in pendingByWindowId.values {
            resolve(
                item,
                result: skippedFrameApplyResult(for: item.request, reason: .cancelled),
                deliveries: &deliveries
            )
        }
        activeDrain = nil
        pendingByWindowId.removeAll(keepingCapacity: false)
        submissions.removeAll(keepingCapacity: false)
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: lane,
            pendingDelta: -previousPendingCount,
            inFlightDelta: -previousInFlightCount
        )
        return deliveries
    }

    func beginShutdown() -> [Delivery] {
        isStopped = true
        return cancelAll()
    }

    func nextLeader(after results: [AXFrameApplyResult]) -> Int? {
        var writer: Int?
        for index in results.indices where results[index].didAttemptWrite {
            writer = results[index].windowId
            break
        }
        guard let writer else { return nil }
        var successor: Int?
        var first: Int?
        for index in results.indices {
            guard !results[index].didAttemptWrite, results[index].writeResult.failureReason == .cancelled else {
                continue
            }
            let id = results[index].windowId
            guard pendingByWindowId.index(forKey: id) != nil else { continue }
            if id > writer {
                successor = min(successor ?? id, id)
            } else {
                first = min(first ?? id, id)
            }
        }
        return successor ?? first
    }

    private func startDrainIfIdle(startingWith windowId: Int? = nil) -> Drain? {
        guard !isStopped, activeDrain == nil, !pendingByWindowId.isEmpty else { return nil }
        var items = ContiguousArray(pendingByWindowId.values)
        if let windowId {
            for index in items.indices where items[index].request.windowId == windowId {
                items.swapAt(0, index)
                break
            }
        }
        let drain = Drain(id: nextDrainId, items: Array(items))
        nextDrainId &+= 1
        pendingByWindowId.removeAll(keepingCapacity: true)
        activeDrain = drain
        return drain
    }

    private func resolve(
        _ item: Item,
        result: AXFrameApplyResult,
        deliveries: inout [Delivery]
    ) {
        guard let slot = submissions.index(forKey: item.submissionId),
              let isComplete = submissions.values[slot].record(result, at: item.index)
        else {
            return
        }
        AppAXContextRuntimeMetrics.shared.noteCompleted(
            lane: lane,
            cancelled: result.writeResult.failureReason == .cancelled
        )
        guard isComplete else { return }
        let submission = submissions.remove(at: slot).value
        deliveries.append(Delivery(results: submission.completedResults(), completion: submission.completion))
    }
}

@MainActor
final class AppAXClosingFrameMailbox {
    struct Drain: Sendable {
        let id: UInt64
        let requests: [AppAXClosingFrameWriteRequest]
    }

    private var nextDrainId: UInt64 = 1
    private var pendingByAnimationId: [UUID: AppAXClosingFrameWriteRequest] = [:]
    private var activeDrainId: UInt64?
    private var activeDrainCount = 0

    var pendingCount: Int {
        pendingByAnimationId.count
    }

    var inFlightCount: Int {
        activeDrainCount
    }

    var runtimeDepths: AppAXMailboxDepths {
        AppAXMailboxDepths(
            closingPending: pendingCount,
            closingInFlight: inFlightCount
        )
    }

    func enqueue(_ requests: [AppAXClosingFrameWriteRequest]) -> Drain? {
        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        AppAXContextRuntimeMetrics.shared.noteSubmitted(requests.count, lane: .closing)
        for request in requests {
            let wasReplaced = pendingByAnimationId.updateValue(
                request,
                forKey: request.target.animationId
            ) != nil
            guard wasReplaced else { continue }
            AppAXContextRuntimeMetrics.shared.noteReplaced(lane: .closing)
            AppAXContextRuntimeMetrics.shared.noteCompleted(lane: .closing, cancelled: true)
        }
        let drain = startDrainIfIdle()
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: .closing,
            pendingDelta: pendingCount - previousPendingCount,
            inFlightDelta: inFlightCount - previousInFlightCount
        )
        return drain
    }

    func finish(drainId: UInt64, cancelledCount: Int) -> Drain? {
        guard activeDrainId == drainId else { return nil }
        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        for index in 0 ..< activeDrainCount {
            AppAXContextRuntimeMetrics.shared.noteCompleted(
                lane: .closing,
                cancelled: index < cancelledCount
            )
        }
        activeDrainId = nil
        activeDrainCount = 0
        let drain = startDrainIfIdle()
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: .closing,
            pendingDelta: pendingCount - previousPendingCount,
            inFlightDelta: inFlightCount - previousInFlightCount
        )
        return drain
    }

    func cancelAll() {
        let previousPendingCount = pendingCount
        let previousInFlightCount = inFlightCount
        for _ in 0 ..< activeDrainCount {
            AppAXContextRuntimeMetrics.shared.noteCompleted(lane: .closing, cancelled: true)
        }
        for _ in pendingByAnimationId.values {
            AppAXContextRuntimeMetrics.shared.noteCompleted(lane: .closing, cancelled: true)
        }
        activeDrainId = nil
        activeDrainCount = 0
        pendingByAnimationId.removeAll(keepingCapacity: false)
        AppAXContextRuntimeMetrics.shared.noteDepthChange(
            lane: .closing,
            pendingDelta: -previousPendingCount,
            inFlightDelta: -previousInFlightCount
        )
    }

    private func startDrainIfIdle() -> Drain? {
        guard activeDrainId == nil, !pendingByAnimationId.isEmpty else { return nil }
        let drain = Drain(id: nextDrainId, requests: Array(pendingByAnimationId.values))
        nextDrainId &+= 1
        pendingByAnimationId.removeAll(keepingCapacity: true)
        activeDrainId = drain.id
        activeDrainCount = drain.requests.count
        return drain
    }
}
