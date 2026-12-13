// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Dispatch
@testable import OmniWM
import OmniWMIPC
import XCTest

@MainActor
final class FocusPipelineTraceTests: XCTestCase {
    private let captureGeneration: UInt64 = 1
    private let observationGeneration: UInt64 = 2
    private let token = WindowToken(pid: getpid(), windowId: 101)
    private let source = ActivationEventSource.focusedWindowChanged
    private let origin = ActivationCallOrigin.probe

    func testFactReadReportsIdentityAndEnclosesTheRead() throws {
        beginCapture()
        defer { endCapture() }
        let trace = try activationTrace()
        let sequence = EventIntake.currentSeq()
        let ref = AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId)
        var readTime: UInt64?
        let fact = FocusPipelineTrace.measureFactRead(
            activation: trace, pid: token.pid, requestedAtSequence: sequence
        ) {
            readTime = DispatchTime.now().uptimeNanoseconds
            return FocusedWindowFact(axRef: ref, isFullscreen: false, isSystemModalSurface: false)
        }
        XCTAssertEqual(fact?.axRef.windowId, token.windowId)
        let fields = readFields(FocusPipelineTrace.shared.dump())
        XCTAssertEqual(fields["kind"], "ax-fact-read")
        XCTAssertEqual(fields["capture_gen"], String(captureGeneration))
        XCTAssertEqual(fields["source"], source.rawValue)
        XCTAssertEqual(fields["origin"], origin.rawValue)
        XCTAssertEqual(fields["observation_gen"], String(observationGeneration))
        XCTAssertEqual(fields["requested_at_seq"], String(sequence))
        XCTAssertEqual(fields["pid"], String(token.pid))
        XCTAssertEqual(fields["win"], String(token.windowId))
        let measured = try XCTUnwrap(readTime)
        XCTAssertLessThanOrEqual(try timestamp("start_ns", fields), measured)
        XCTAssertGreaterThanOrEqual(try timestamp("end_ns", fields), measured)
    }

    func testOnlyNativeTargetTransitionAndOptedInProjectionAreRecorded() async throws {
        let controller = InputControllerTestSupport.controller(for: self)
        let manager = controller.workspaceManager
        let workspace = try XCTUnwrap(controller.activeWorkspace())
        let metadata = HostedWindowMetadata(
            appId: "trace.fixture", title: "Focus trace", minimumSize: CGSize(width: 200, height: 120)
        )
        let frame = CGRect(origin: .zero, size: metadata.minimumSize)
        XCTAssertEqual(
            manager.addHostedWindow(token: token, metadata: metadata, to: workspace.id, initialFrame: frame), token
        )
        let session = UUID().uuidString
        let router = IPCQueryRouter(controller: controller, sessionToken: session)
        beginCapture()
        defer { endCapture() }
        let trace = try activationTrace()
        XCTAssertTrue(manager.confirmManagedFocus(
            token,
            in: workspace.id,
            activateWorkspaceOnMonitor: false,
            trace: trace
        ))
        _ = manager.confirmManagedFocus(token, in: workspace.id, activateWorkspaceOnMonitor: false, trace: trace)
        let bridge = IPCApplicationBridge(
            controller: controller,
            sessionToken: session,
            authorizationToken: UUID().uuidString
        )
        let events = await bridge.initialEvents(for: [.focus])
        let event = try XCTUnwrap(events.first)
        guard case let .focusedWindow(traced) = event.result.payload else {
            return XCTFail("Expected a focus event")
        }
        XCTAssertEqual(traced, router.focusedWindowResult())
        XCTAssertEqual(traced.window?.id, IPCWindowOpaqueID.encode(token: token, sessionToken: session))
        let rows = FocusPipelineTrace.shared.dump().split(separator: "\n")
        XCTAssertEqual(rows.count, 2)
        let commit = readFields(try XCTUnwrap(rows.first))
        let projection = readFields(try XCTUnwrap(rows.last))
        XCTAssertEqual(commit["kind"], "activation-commit")
        XCTAssertEqual(commit["observation_gen"], String(observationGeneration))
        XCTAssertEqual(projection["kind"], "focus-projection")
        XCTAssertEqual(projection["event_id"], event.id)
        for row in [commit, projection] {
            XCTAssertEqual(row["pid"], String(token.pid))
            XCTAssertEqual(row["win"], String(token.windowId))
        }
        let start = try timestamp("start_ns", projection)
        XCTAssertLessThanOrEqual(try timestamp("t_ns", commit), start)
        XCTAssertLessThanOrEqual(start, try timestamp("end_ns", projection))
    }

    func testEndedCaptureRejectsStaleRecords() throws {
        beginCapture()
        defer { endCapture() }
        let trace = try activationTrace()
        FrameEffectTraceContext.endCapture()
        XCTAssertNil(FocusPipelineTrace.activation(
            source: trace.source, origin: trace.origin, observationGeneration: trace.observationGeneration
        ))
        FocusPipelineTrace.record(.activationCommit(
            trace, token: token, requestId: nil, timeNs: DispatchTime.now().uptimeNanoseconds
        ))
        FrameEffectTraceContext.beginCapture(generation: captureGeneration + 1)
        FocusPipelineTrace.record(.activationCommit(
            trace, token: token, requestId: nil, timeNs: DispatchTime.now().uptimeNanoseconds
        ))
        XCTAssertEqual(FocusPipelineTrace.shared.dump(), "none")
    }

    private func beginCapture() {
        FocusPipelineTrace.shared.beginCapture()
        FrameEffectTraceContext.beginCapture(generation: captureGeneration)
    }

    private func endCapture() {
        FrameEffectTraceContext.endCapture()
        FocusPipelineTrace.shared.endCapture()
        FocusPipelineTrace.shared.releaseStorage()
    }

    private func activationTrace() throws -> FocusPipelineTrace.Activation {
        try XCTUnwrap(FocusPipelineTrace.activation(
            source: source, origin: origin, observationGeneration: observationGeneration
        ))
    }

    private func readFields(_ row: some StringProtocol) -> [String: String] {
        Dictionary(uniqueKeysWithValues: row.split(separator: " ").compactMap { word in
            let pair = word.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { return nil }
            return (String(pair[0]), String(pair[1]))
        })
    }

    private func timestamp(_ key: String, _ fields: [String: String]) throws -> UInt64 {
        try XCTUnwrap(fields[key].flatMap(UInt64.init))
    }
}
