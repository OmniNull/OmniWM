// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

struct MousePerformanceCounters {
    let coastingBaseline: UInt64
    var cgEvents: UInt64 = 0
    var mouseMovedEvents: UInt64 = 0
    var mouseDraggedEvents: UInt64 = 0
    var scrollEvents: UInt64 = 0
    var buttonEvents: UInt64 = 0
    var droppedTrackpadScrollEvents: UInt64 = 0
    var mouseWarpSamples: UInt64 = 0
    var retiredMultitouch: MultitouchFrameMailbox.PerformanceSnapshot?

    func snapshot(
        multitouch: MultitouchFrameMailbox.PerformanceSnapshot?, swallowedCoasting: UInt64
    ) -> MouseEventHandler.PerformanceSnapshot {
        let coasting = swallowedCoasting &- coastingBaseline
        return MouseEventHandler.PerformanceSnapshot(
            cgEvents: cgEvents &+ coasting,
            mouseMovedEvents: mouseMovedEvents,
            mouseDraggedEvents: mouseDraggedEvents,
            scrollEvents: scrollEvents &+ coasting,
            buttonEvents: buttonEvents,
            droppedTrackpadScrollEvents: droppedTrackpadScrollEvents &+ coasting,
            mouseWarpSamples: mouseWarpSamples,
            multitouch: mergedMultitouch(with: multitouch)
        )
    }

    mutating func accumulateRetiredMultitouch(
        _ snapshot: MultitouchFrameMailbox.PerformanceSnapshot
    ) {
        retiredMultitouch = if let retiredMultitouch {
            Self.mergeMultitouch(retiredMultitouch, snapshot, pendingFrames: 0)
        } else {
            Self.mergeMultitouch(snapshot, nil, pendingFrames: 0)
        }
    }

    private func mergedMultitouch(
        with current: MultitouchFrameMailbox.PerformanceSnapshot?
    ) -> MultitouchFrameMailbox.PerformanceSnapshot? {
        guard let retiredMultitouch else { return current }
        return Self.mergeMultitouch(
            retiredMultitouch,
            current,
            pendingFrames: current?.pendingFrames ?? 0
        )
    }

    private static func mergeMultitouch(
        _ accumulated: MultitouchFrameMailbox.PerformanceSnapshot,
        _ current: MultitouchFrameMailbox.PerformanceSnapshot?,
        pendingFrames: Int
    ) -> MultitouchFrameMailbox.PerformanceSnapshot {
        guard let current else {
            return MultitouchFrameMailbox.PerformanceSnapshot(
                rawCallbacks: accumulated.rawCallbacks,
                staleCallbacks: accumulated.staleCallbacks,
                drainBatches: accumulated.drainBatches,
                overwrittenChanges: accumulated.overwrittenChanges,
                transitionsQueued: accumulated.transitionsQueued,
                cursorSamples: accumulated.cursorSamples,
                pendingFrames: pendingFrames,
                maximumPendingFrames: accumulated.maximumPendingFrames
            )
        }
        return MultitouchFrameMailbox.PerformanceSnapshot(
            rawCallbacks: accumulated.rawCallbacks &+ current.rawCallbacks,
            staleCallbacks: accumulated.staleCallbacks &+ current.staleCallbacks,
            drainBatches: accumulated.drainBatches &+ current.drainBatches,
            overwrittenChanges: accumulated.overwrittenChanges &+ current.overwrittenChanges,
            transitionsQueued: accumulated.transitionsQueued &+ current.transitionsQueued,
            cursorSamples: accumulated.cursorSamples &+ current.cursorSamples,
            pendingFrames: pendingFrames,
            maximumPendingFrames: max(
                accumulated.maximumPendingFrames,
                current.maximumPendingFrames
            )
        )
    }
}
