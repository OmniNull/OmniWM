// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import Foundation
import Synchronization

enum WorkspacePostLayoutTrace {
    struct Resource: RuntimeTraceRecording {
        var sectionTitle: String {
            "Workspace Post-Layout Rejections"
        }

        func beginCapture() {
            shared.beginCapture()
        }

        func endCapture() {
            shared.endCapture()
        }

        func dump() -> String {
            storageInitialized.load(ordering: .acquiring) ? shared.dump() : "none"
        }

        func forEachLine(_ body: (String) -> Bool) {
            if storageInitialized.load(ordering: .acquiring) {
                shared.forEachLine(body)
            } else {
                _ = body("none")
            }
        }

        func releaseStorage() {
            if storageInitialized.load(ordering: .acquiring) { shared.releaseStorage() }
        }
    }

    enum Route: String, Sendable {
        case direct
        case keyboardPreview = "keyboard-preview"
        case gesturePreview = "gesture-preview"
    }

    struct Preview: Sendable {
        let serial: Int
        let route: Route
    }

    struct Transition: Sendable {
        let destination: WorkspaceDescriptor.ID
        let target: WindowToken?
        let preview: Preview?
        let hasPlacementCallback: Bool
    }

    struct Gate: Sendable {
        let generation: UInt64
        let id: UInt64
    }

    enum Record: Sendable {
        case rejection(
            Gate, time: UInt64, workspace: WorkspaceDescriptor.ID, planned: UInt64,
            checked: UInt8, rejected: UInt8, marks: InvalidationMarks?
        )
        case transition(Gate, time: UInt64, Transition)
        case fallback(Gate, time: UInt64)
        case focusValidation(
            generation: UInt64, start: UInt64, end: UInt64, workspace: WorkspaceDescriptor.ID,
            preferred: WindowToken?, before: UInt64, after: UInt64
        )
    }

    private static let storageInitialized = Atomic<Bool>(false)
    static let shared: SessionTraceRecorder<Record> = {
        let recorder = SessionTraceRecorder<Record>(
            sectionTitle: Resource().sectionTitle,
            capacity: 4096,
            formatter: format
        )
        storageInitialized.store(true, ordering: .releasing)
        return recorder
    }()

    @MainActor private static var nextGateId: UInt64 = 0
    @MainActor private static var currentGate: Gate?

    @MainActor
    static func runRejection(
        generation: UInt64,
        workspaceSeqs: borrowing [WorkspaceDescriptor.ID: UInt64],
        domains: InvalidationDomain,
        manager: WorkspaceManager,
        invalidatedAction: LayoutRefreshController.PostLayoutAction?
    ) {
        nextGateId &+= 1
        let gate = Gate(generation: generation, id: nextGateId)
        let previous = currentGate
        currentGate = gate
        defer { currentGate = previous }
        let time = DispatchTime.now().uptimeNanoseconds
        for (workspace, planned) in copy workspaceSeqs where !manager.isSeqCurrent(
            planned,
            for: workspace,
            domains: domains
        ) {
            let marks = manager.descriptor(for: workspace) == nil ? nil : manager.workspaceInvalidationMarks(workspace)
            shared.record(.rejection(
                gate, time: time, workspace: workspace, planned: planned, checked: domains.rawValue,
                rejected: marks.map { rejectingDomains($0, planned: planned, checked: domains).rawValue } ?? 0,
                marks: marks
            ))
        }
        invalidatedAction?()
    }

    @MainActor
    static func observeInvalidation(
        _ action: consuming @escaping LayoutRefreshController.PostLayoutAction,
        transition: Transition,
        generation: UInt64
    ) -> LayoutRefreshController.PostLayoutAction {
        {
            if generation == FrameEffectTraceContext.captureSessionGeneration,
               let gate = currentGate, gate.generation == generation
            {
                shared.record(.transition(gate, time: DispatchTime.now().uptimeNanoseconds, transition))
            }
            action()
        }
    }

    @MainActor
    static func recordFallback() {
        let generation = FrameEffectTraceContext.captureSessionGeneration
        guard generation != 0, let gate = currentGate, gate.generation == generation else { return }
        shared.record(.fallback(gate, time: DispatchTime.now().uptimeNanoseconds))
    }

    private static func rejectingDomains(
        _ marks: InvalidationMarks, planned: UInt64, checked: InvalidationDomain
    ) -> InvalidationDomain {
        var domains: InvalidationDomain = []
        if marks.workspace > planned { domains.insert(.workspace) }
        if marks.layout > planned { domains.insert(.layout) }
        if marks.focus > planned { domains.insert(.focus) }
        if marks.fullscreen > planned { domains.insert(.fullscreen) }
        return domains.intersection(checked)
    }

    private static func format(_ record: Record) -> String {
        switch record {
        case let .rejection(gate, time, workspace, planned, checked, rejected, marks):
            return "\(prefix(gate, at: time)) kind=gate-rejected workspace=\(workspace.uuidString)"
                + " planned_seq=\(planned) checked_mask=\(checked) rejected_mask=\(rejected)"
                + " workspace_mark=\(marks.map { String($0.workspace) } ?? "none")"
                + " layout_mark=\(marks.map { String($0.layout) } ?? "none")"
                + " focus_mark=\(marks.map { String($0.focus) } ?? "none")"
                + " fullscreen_mark=\(marks.map { String($0.fullscreen) } ?? "none")"
        case let .transition(gate, time, transition):
            let callback = transition.hasPlacementCallback ? "placement-invalidated" : "transition-invalidated"
            return "\(prefix(gate, at: time)) kind=transition-callback callback=\(callback)"
                + " route=\((transition.preview?.route ?? .direct).rawValue)"
                + " flight_serial=\(transition.preview.map { String($0.serial) } ?? "none")"
                + " destination=\(transition.destination.uuidString) target=\(TraceFormat.token(transition.target))"
        case let .fallback(gate, time):
            return "\(prefix(gate, at: time)) kind=focus-fallback"
        case let .focusValidation(generation, start, end, workspace, preferred, before, after):
            return "capture_gen=\(generation) kind=focus-validation start_ns=\(start) end_ns=\(end)"
                + " workspace=\(workspace.uuidString) preferred=\(TraceFormat.token(preferred))"
                + " before_seq=\(before) after_seq=\(after)"
        }
    }

    private static func prefix(_ gate: Gate, at time: UInt64) -> String {
        "capture_gen=\(gate.generation) gate_id=\(gate.id) t_ns=\(time)"
    }
}
