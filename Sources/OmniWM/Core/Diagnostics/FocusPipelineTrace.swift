// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Dispatch
import Foundation
import Synchronization

enum FocusPipelineTrace {
    struct Resource: RuntimeTraceRecording {
        var sectionTitle: String {
            "Focus Pipeline Timing"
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

    struct Activation: Sendable {
        let captureGeneration: UInt64
        let source: ActivationEventSource
        let origin: ActivationCallOrigin
        let observationGeneration: UInt64?
    }

    struct Projection: Sendable {
        let captureGeneration: UInt64
        let eventId: UUID
    }

    enum Record: Sendable {
        case factRead(
            Activation, pid: pid_t, windowId: Int?,
            requestedAtSequence: UInt64, threadId: UInt64, startNs: UInt64, endNs: UInt64
        )
        case activationCommit(Activation, token: WindowToken, requestId: UInt64?, timeNs: UInt64)
        case projection(Projection, token: WindowToken, startNs: UInt64, endNs: UInt64)

        var captureGeneration: UInt64 {
            switch self {
            case let .factRead(activation, _, _, _, _, _, _),
                 let .activationCommit(activation, _, _, _):
                activation.captureGeneration
            case let .projection(projection, _, _, _):
                projection.captureGeneration
            }
        }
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

    private static func format(_ record: Record) -> String {
        let prefix = "capture_gen=\(record.captureGeneration)"
        switch record {
        case let .factRead(activation, pid, windowId, sequence, threadId, start, end):
            return "\(prefix) kind=ax-fact-read pid=\(pid) win=\(windowId.map(String.init) ?? "none")"
                + " \(identity(activation)) requested_at_seq=\(sequence) tid=\(threadId) start_ns=\(start) end_ns=\(end)"
        case let .activationCommit(activation, token, requestId, time):
            return "\(prefix) kind=activation-commit pid=\(token.pid) win=\(token.windowId)"
                + " \(identity(activation)) request_id=\(requestId.map(String.init) ?? "none") t_ns=\(time)"
        case let .projection(projection, token, start, end):
            return "\(prefix) kind=focus-projection pid=\(token.pid) win=\(token.windowId)"
                + " event_id=\(projection.eventId.uuidString) start_ns=\(start) end_ns=\(end)"
        }
    }

    static func activation(
        source: ActivationEventSource, origin: ActivationCallOrigin, observationGeneration: UInt64?
    ) -> Activation? {
        let captureGeneration = FrameEffectTraceContext.captureSessionGeneration
        guard captureGeneration != 0 else { return nil }
        return Activation(
            captureGeneration: captureGeneration, source: source, origin: origin,
            observationGeneration: observationGeneration
        )
    }

    static func measureFactRead(
        activation: Activation, pid: pid_t, requestedAtSequence: UInt64, _ read: () -> FocusedWindowFact?
    ) -> FocusedWindowFact? {
        let start = DispatchTime.now().uptimeNanoseconds
        let fact = read()
        let end = DispatchTime.now().uptimeNanoseconds
        var threadId: UInt64 = 0
        _ = pthread_threadid_np(nil, &threadId)
        record(.factRead(
            activation, pid: pid, windowId: fact?.axRef.windowId, requestedAtSequence: requestedAtSequence,
            threadId: threadId, startNs: start, endNs: end
        ))
        return fact
    }

    static func record(_ record: Record) {
        let generation = FrameEffectTraceContext.captureSessionGeneration
        guard generation != 0, record.captureGeneration == generation else { return }
        shared.record(record, while: {
            FrameEffectTraceContext.captureSessionGeneration == generation
        })
    }

    private static func identity(_ activation: Activation) -> String {
        "source=\(activation.source.rawValue) origin=\(activation.origin.rawValue)"
            + " observation_gen=\(activation.observationGeneration.map(String.init) ?? "none")"
    }
}
