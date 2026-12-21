// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

struct AppAXFrameWriteRequest: Sendable {
    let requestId: AXFrameRequestId
    let pid: pid_t
    let windowId: Int
    let expectedWindow: AXWindowRef
    let frame: CGRect
    let currentFrameHint: CGRect?
    let components: AXFrameComponents
    let generation: UInt64
    let verify: Bool
    let verifyBeforeWrite: Bool
    let traceRequestId: UInt64

    init(
        requestId: AXFrameRequestId,
        pid: pid_t,
        windowId: Int,
        expectedWindow: AXWindowRef,
        frame: CGRect,
        currentFrameHint: CGRect?,
        components: AXFrameComponents = .all,
        generation: UInt64,
        verify: Bool,
        verifyBeforeWrite: Bool = false,
        traceRequestId: UInt64 = 0
    ) {
        self.requestId = requestId
        self.pid = pid
        self.windowId = windowId
        self.expectedWindow = expectedWindow
        self.frame = frame
        self.currentFrameHint = currentFrameHint
        self.components = components
        self.generation = generation
        self.verify = verify
        self.verifyBeforeWrite = verifyBeforeWrite
        self.traceRequestId = traceRequestId
    }
}

struct AppAXClosingFrameWriteRequest: Sendable {
    let target: AXClosingFrameTarget
    let generation: UInt64
}
