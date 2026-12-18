// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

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
