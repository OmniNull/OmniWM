// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

extension AXManager {
    func applyFramesParallel(
        _ frames: [AXFrameApplicationTarget],
        terminalObserver: FrameApplicationTerminalObserver? = nil,
        verify: Bool = true,
        animationDisplay: CGDirectDisplayID? = nil
    ) {
        let writable = framesAllowedToWrite(frames)
        guard !writable.isEmpty else { return }
        applyWritableFramesParallel(
            writable,
            terminalObserver: terminalObserver,
            verify: verify,
            animationDisplay: animationDisplay
        )
    }

    func applyWritableFramesParallel(
        _ writable: [AXFrameApplicationTarget],
        terminalObserver: FrameApplicationTerminalObserver? = nil,
        verify: Bool,
        animationDisplay: CGDirectDisplayID? = nil
    ) {
        enqueueFrameApplications(
            writable,
            isRetry: false,
            verify: verify,
            terminalObserver: terminalObserver,
            animationDisplay: animationDisplay
        )
    }

    func applyClosingFrames(_ frames: [AXClosingFrameTarget]) {
        guard !frames.isEmpty else { return }
        var framesByPID: [pid_t: [AXClosingFrameTarget]] = [:]
        framesByPID.reserveCapacity(min(frames.count, 8))

        for frame in frames where !macOSHiddenAppPIDs.contains(frame.pid)
            && !isWindowNativeSuppressed(WindowToken(pid: frame.pid, windowId: frame.windowId))
            && !ExternalClaimGate.shared.claims(
                windowID: UInt32(frame.windowId), ownerPID: frame.pid
            )
        {
            framesByPID[frame.pid, default: []].append(frame)
        }

        for (pid, appFrames) in framesByPID {
            AppAXContextRegistry.contexts[pid]?.setClosingFramesBatch(appFrames)
        }
    }

    func applyParkFramesParallel(
        _ frames: [AXFrameApplicationTarget],
        afterFrameWritesOf windowIds: Set<Int> = [],
        movingViaSkyLight movableIds: Set<Int>? = nil
    ) {
        let writable = framesAllowedToWrite(frames)
        guard !writable.isEmpty else { return }
        let requests = parkLedger.prepareParkFrameApplications(
            writable,
            currentFrame: frameLedger.lastAppliedFrame
        )
        var waiting = false
        for id in windowIds where isAwaitingFrameWrite(id) {
            deferredParkAwaitedWindowIds.insert(id)
            waiting = true
        }
        guard waiting else {
            dispatchParkFrameApplications(requests)
            return
        }
        Self.appendDeferredParks(requests, movingViaSkyLight: movableIds, to: &deferredParkRequests)
        if deferredParkTimeout == nil {
            deferredParkTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                self?.releaseDeferredParkFrames(force: true)
            }
        }
    }

    private static func appendDeferredParks(
        _ requests: [AXFrameApplicationRequest],
        movingViaSkyLight movableIds: Set<Int>?,
        to pending: inout [(request: AXFrameApplicationRequest, moveViaSkyLight: Bool)]
    ) {
        pending.reserveCapacity(pending.count + requests.count)
        for request in requests {
            pending.append((request, movableIds?.contains(request.windowId) == true))
        }
    }

    func deferredParkDependencies(for tokens: Set<WindowToken>) -> Set<Int> {
        guard deferredParkRequests.contains(where: { item in
            let request = item.request
            return tokens.contains(WindowToken(pid: request.pid, windowId: request.windowId))
                && isCurrentPark(request)
        }) else { return [] }
        return deferredParkAwaitedWindowIds
    }

    private func isCurrentPark(_ request: borrowing AXFrameApplicationRequest) -> Bool {
        parkLedger.pendingParkFrameRequest(for: request.windowId)?.requestId == request.requestId
    }

    func hasDeferredPark(for windowId: Int) -> Bool {
        deferredParkRequests.contains { $0.request.windowId == windowId && isCurrentPark($0.request) }
    }

    func releaseDeferredParkFrames(force: Bool = false) {
        deferredParkAwaitedWindowIds = deferredParkAwaitedWindowIds.filter(isAwaitingFrameWrite)
        guard force || deferredParkAwaitedWindowIds.isEmpty else { return }
        var requests: [AXFrameApplicationRequest] = []
        var moves: [SkyLightPositionTarget] = []
        requests.reserveCapacity(deferredParkRequests.count)
        for (request, moveViaSkyLight) in deferredParkRequests where isCurrentPark(request) {
            requests.append(request)
            if moveViaSkyLight {
                moves.append(SkyLightPositionTarget(
                    token: WindowToken(pid: request.pid, windowId: request.windowId), frame: request.frame
                ))
            }
        }
        deferredParkRequests = []
        deferredParkAwaitedWindowIds = []
        deferredParkTimeout?.cancel()
        deferredParkTimeout = nil
        if !moves.isEmpty { applyPositionsViaSkyLight(moves, allowInactive: true, tracingPark: true) }
        dispatchParkFrameApplications(requests)
    }

    private func framesAllowedToWrite(
        _ frames: [AXFrameApplicationTarget]
    ) -> [AXFrameApplicationTarget] {
        guard needsFrameWriteFiltering
        else { return frames }
        return frames.filter {
            let allowed = isFrameAllowedToWrite($0)
            if !allowed { rejectInWorkspaceFrameSettlements($0) }
            return allowed
        }
    }

    private func isFrameAllowedToWrite(_ target: AXFrameApplicationTarget) -> Bool {
        !macOSHiddenAppPIDs.contains(target.pid)
            && !isWindowNativeSuppressed(WindowToken(pid: target.pid, windowId: target.windowId))
            && !ExternalClaimGate.shared.claims(
                windowID: UInt32(target.windowId), ownerPID: target.pid
            )
            && !excludeFrameWriteForNativeTitleBarDrag(
                pid: target.pid,
                windowId: target.windowId
            )
    }

    func handleParkFrameApplyResults(_ results: [AXFrameApplyResult]) {
        for result in results {
            FrameApplyTrace.recordResult(result, lane: .park)
        }
        dispatchParkFrameApplications(parkLedger.processParkFrameApplyResults(results) { [weak self] result in
            self?.onParkFrameApplyFailed?(result)
        })
    }

    private func dispatchParkFrameApplications(_ requests: [AXFrameApplicationRequest]) {
        guard !requests.isEmpty else { return }
        var requestsByPID: [pid_t: [AXFrameApplicationRequest]] = [:]
        requestsByPID.reserveCapacity(min(requests.count, 8))
        for request in requests {
            requestsByPID[request.pid, default: []].append(request)
        }

        for (pid, appFrames) in requestsByPID {
            #if OMNIWM_SCRIPT_ARC_AUDIT
                if script_arc_placement_frame_mailbox(UInt32(appFrames.count), true) { continue }
            #endif
            guard let context = AppAXContextRegistry.contexts[pid] else {
                handleParkFrameApplyResults(
                    appFrames.map {
                        AXFrameApplyResult(
                            requestId: $0.requestId,
                            pid: $0.pid,
                            windowId: $0.windowId,
                            expectedWindow: $0.expectedWindow,
                            targetFrame: $0.frame,
                            currentFrameHint: $0.currentFrameHint,
                            writeResult: .skipped(
                                targetFrame: $0.frame,
                                currentFrameHint: $0.currentFrameHint,
                                failureReason: .contextUnavailable
                            ),
                            traceRequestId: $0.traceRequestId
                        )
                    }
                )
                continue
            }
            noteBorderFrameWrites(appFrames, pid: pid)
            context.setParkFramesBatch(appFrames) { [weak self] results in
                self?.handleParkFrameApplyResults(results)
            }
        }
    }
}
