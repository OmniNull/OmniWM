// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct TraceCaptureResources {
    static let defaultRecorders: [any RuntimeTraceRecording] = [
        AppVisibilityTrace.shared,
        NativeFullscreenPlaceholderTrace.shared,
        NativeFullscreenPlaceholderTrace.motion,
        WindowAdmissionTrace.shared,
        AnimationTickTrace.shared,
        EventIntakeTrace.shared,
        MainThreadAXSpanTrace.shared,
        WindowFocusDispatchTrace.shared,
        WindowFocusDispatchTrace.retryRaise,
        FocusPipelineTrace.Resource(),
        WorkspacePostLayoutTrace.Resource(),
        MainRunLoopActivityTrace.shared,
        RawAXNotificationTrace.shared,
        FrameApplyTrace.shared,
        NiriLayoutTrace.shared,
        ParkVisibilityAudit.shared,
        ScrollTickTrace.shared,
        AXWriteLatencyTrace.shared,
        OverviewFrameTrace.shared,
        ShellFrameTrace.shared,
        ShellNotificationTrace.shared,
        BorderOpMetricsRecorder.shared,
        MouseTrace.shared,
        TrackpadScrollTrace.shared,
        InputTrace.shared
    ]

    let recorders: [any RuntimeTraceRecording]
    private let diagnosticsEventRecorder: DiagnosticsEventRecorder
    let writer: TraceCaptureFileWriter

    init(
        diagnosticsDirectory: URL,
        recorders: [any RuntimeTraceRecording],
        diagnosticsEventRecorder: DiagnosticsEventRecorder
    ) {
        writer = TraceCaptureFileWriter(
            diagnosticsDirectory: diagnosticsDirectory,
            diagnosticsEventRecorder: diagnosticsEventRecorder
        )
        self.recorders = recorders
        self.diagnosticsEventRecorder = diagnosticsEventRecorder
    }

    func begin(for profile: TraceCaptureProfile, generation: UInt64) {
        if profile == .problem {
            ShellFrameTraceDisplayLink.stop()
            diagnosticsEventRecorder.beginVerboseCapture()
            recorders.forEach { $0.beginCapture() }
            FrameEffectTraceContext.beginCapture(generation: generation)
            FrameEffectObservationTracker.shared.beginCapture(generation: generation)
            MainRunLoopActivityTrace.beginCapture()
        }
    }

    func end(for profile: TraceCaptureProfile) {
        if profile == .problem {
            ShellFrameTraceDisplayLink.stop()
            MainRunLoopActivityTrace.endCapture()
            FrameEffectObservationTracker.shared.endCapture()
            FrameEffectTraceContext.endCapture()
            diagnosticsEventRecorder.endVerboseCapture()
            recorders.forEach { $0.endCapture() }
        }
    }

    func releaseStorage(for profile: TraceCaptureProfile) {
        if profile == .problem {
            diagnosticsEventRecorder.releaseVerboseStorage()
        }
        recorders.forEach { $0.releaseStorage() }
    }
}
