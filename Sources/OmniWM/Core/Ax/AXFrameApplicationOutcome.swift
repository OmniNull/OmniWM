// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

typealias AXFrameApplicationTerminalObserver = @MainActor (AXFrameApplyResult) -> Void

struct AXFrameTerminalDelivery {
    let result: AXFrameApplyResult
    let observers: [AXFrameApplicationTerminalObserver]

    @MainActor
    func deliver() {
        for observer in observers {
            observer(result)
        }
    }
}

struct AXFrameRetryBudget {
    var immediate = true
    var afterNativeFullscreen: Bool

    var remaining: Int {
        (immediate ? 1 : 0) + (afterNativeFullscreen ? 1 : 0)
    }

    mutating func nextDelay(for failure: AXFrameWriteFailureReason?) -> Duration? {
        if immediate {
            immediate = false
            return .zero
        }
        guard afterNativeFullscreen, case .sizeWriteFailed = failure else { return nil }
        afterNativeFullscreen = false
        return .milliseconds(500)
    }
}

struct AXFrameRetryRequest: Equatable, Sendable {
    let requestId: AXFrameRequestId
    let pid: pid_t
    let windowId: Int
    let expectedWindow: AXWindowRef
    let frame: CGRect
    let currentFrameHint: CGRect?
    let components: AXFrameComponents
    let traceRequestId: UInt64
    let widthPresetGeneration: WidthPresetGeneration
    let delay: Duration

    init(
        requestId: AXFrameRequestId,
        pid: pid_t,
        windowId: Int,
        expectedWindow: AXWindowRef,
        frame: CGRect,
        currentFrameHint: CGRect?,
        components: AXFrameComponents = .all,
        traceRequestId: UInt64 = 0,
        widthPresetGeneration: WidthPresetGeneration = .none,
        delay: Duration = .zero
    ) {
        self.requestId = requestId
        self.pid = pid
        self.windowId = windowId
        self.expectedWindow = expectedWindow
        self.frame = frame
        self.currentFrameHint = currentFrameHint
        self.components = components
        self.traceRequestId = traceRequestId
        self.widthPresetGeneration = widthPresetGeneration
        self.delay = delay
    }

    func applicationTarget(windowId: Int) -> AXFrameApplicationTarget {
        AXFrameApplicationTarget(
            pid: pid,
            window: AXWindowRef(element: expectedWindow.element, windowId: windowId),
            frame: frame,
            components: components,
            widthPresetGeneration: widthPresetGeneration
        )
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.requestId == rhs.requestId
            && lhs.pid == rhs.pid
            && lhs.windowId == rhs.windowId
            && sameAXWindowIdentity(lhs.expectedWindow, rhs.expectedWindow)
            && lhs.frame == rhs.frame
            && lhs.currentFrameHint == rhs.currentFrameHint
            && lhs.components == rhs.components
            && lhs.widthPresetGeneration == rhs.widthPresetGeneration
            && lhs.delay == rhs.delay
    }
}

struct AXFrameTerminalRefusal: Equatable {
    let pid: pid_t
    let windowId: Int
    let targetFrame: CGRect
    let observedFrame: CGRect
    let failureReason: AXFrameWriteFailureReason
    let requestId: AXFrameRequestId
    let traceRequestId: UInt64
    let rechecksObservedWidth: Bool

    init(
        pid: pid_t,
        windowId: Int,
        targetFrame: CGRect,
        observedFrame: CGRect,
        failureReason: AXFrameWriteFailureReason,
        requestId: AXFrameRequestId = 0,
        traceRequestId: UInt64 = 0,
        rechecksObservedWidth: Bool = false
    ) {
        self.pid = pid
        self.windowId = windowId
        self.targetFrame = targetFrame
        self.observedFrame = observedFrame
        self.failureReason = failureReason
        self.requestId = requestId
        self.traceRequestId = traceRequestId
        self.rechecksObservedWidth = rechecksObservedWidth
    }
}

struct AXFrameEnqueueDecision {
    var request: AXFrameApplicationRequest?
    var deliveries: [AXFrameTerminalDelivery] = []
    var shouldCancelPendingRetry = false
}

struct AXFrameApplyOutcome {
    var deliveries: [AXFrameTerminalDelivery] = []
    var retries: [AXFrameRetryRequest] = []
    var terminalRefusals: [AXFrameTerminalRefusal] = []
    var terminalFailures: [AXFrameApplyResult] = []
    var stableSizeClamps: [AXFrameApplyResult] = []
}

struct AXFrameJobCancellationOutcome {
    var deliveries: [AXFrameTerminalDelivery] = []
    var terminalFailure: AXFrameApplyResult?
}
