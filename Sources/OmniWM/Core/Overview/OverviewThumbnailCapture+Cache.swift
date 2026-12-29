// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import IOSurface

extension OverviewThumbnailCapture {
    struct CachedPreview {
        let frame: OverviewPreviewFrame
        let token: WindowToken
        var lastRequestedUse: UInt64
        let capturedAt: UInt64
    }

    var cachedByteCount: Int {
        previewCache.values.reduce(0) { $0 + $1.frame.surface.allocationSize }
    }

    var pinsAllRetainedPreviews: Bool {
        isPresenting && !usesStrictCoverage
    }

    var budgetUsage: PreviewCaptureCoordinator.BudgetUsage {
        coordinator.budgetUsage
    }

    func reserveSnapshot(bytes: Int) -> PreviewCaptureCoordinator.Reservation? {
        coordinator.reserve(bytes: bytes, prioritizingPresentation: true)
    }

    func pinPresentation(_ frames: [OverviewPreviewFrame]) -> PreviewCaptureCoordinator.Presentation? {
        coordinator.pinPresentation(frames)
    }

    func preview(for handle: WindowHandle) -> OverviewPreviewFrame? {
        guard let cached = previewCache[handle], cached.token == handle.token else {
            return adoptsProvisionalPreviews ? adoptSharedPreview(for: handle, satisfying: nil) : nil
        }
        return touch(cached, for: handle)
    }

    func preview(satisfying request: OverviewPreviewRequest) -> OverviewPreviewFrame? {
        guard request.token == request.handle.token else { return nil }
        if let cached = previewCache[request.handle], cached.token == request.token, cached.frame.covers(request) {
            return touch(cached, for: request.handle)
        }
        return adoptSharedPreview(for: request.handle, satisfying: request)
    }

    func discardInsufficientPreviews(for requests: some Sequence<OverviewPreviewRequest>) {
        for request in requests {
            guard request.token == request.handle.token, let cached = previewCache[request.handle],
                  cached.token != request.token || !cached.frame.covers(request)
            else { continue }
            let reason: OverviewFrameTrace.PreviewReason = cached.token == request.token
                ? .insufficientPixels : .tokenChanged
            removeCachedPreview(for: request.handle, reason: reason)
        }
    }

    private func touch(_ cached: CachedPreview, for handle: WindowHandle) -> OverviewPreviewFrame {
        let use = coordinator.nextUse()
        previewCache[handle]?.lastRequestedUse = use
        notePreviewUse(handle, use: use)
        return cached.frame
    }

    func forEachRetainedPreview(_ body: (WindowHandle, OverviewPreviewFrame, UInt64) -> Void) {
        for (handle, cached) in previewCache {
            body(handle, cached.frame, cached.lastRequestedUse)
        }
    }

    func retainedPreview(matching token: WindowToken) -> PreviewCaptureCoordinator.SharedPreview? {
        previewCache.first { $0.key.token == token && $0.value.token == token }.map {
            PreviewCaptureCoordinator.SharedPreview(frame: $0.value.frame, capturedAt: $0.value.capturedAt)
        }
    }

    func evictRetainedPreview(for handle: WindowHandle) {
        removeCachedPreview(for: handle, reason: .budget)
        onPreview(handle, nil)
    }

    func adoptSharedPreviews(
        for requests: inout [ObjectIdentifier: OverviewPreviewRequest],
        droppingSatisfied: (WindowHandle) -> Bool
    ) {
        for (key, request) in requests {
            if let cached = previewCache[request.handle], cached.token == request.token {
                if usesStrictCoverage, droppingSatisfied(request.handle), cached.frame.covers(request) {
                    requests.removeValue(forKey: key)
                }
                continue
            }
            guard let frame = adoptSharedPreview(
                for: request.handle,
                satisfying: adoptsProvisionalPreviews && !usesStrictCoverage ? nil : request
            ) else { continue }
            onPreview(request.handle, frame)
            if droppingSatisfied(request.handle), frame.covers(request) { requests.removeValue(forKey: key) }
        }
    }

    private func adoptSharedPreview(
        for handle: WindowHandle,
        satisfying request: OverviewPreviewRequest?
    ) -> OverviewPreviewFrame? {
        guard let shared = coordinator.sharedPreview(for: handle.token, excluding: self, satisfying: request) else {
            return nil
        }
        previewCache[handle] = CachedPreview(
            frame: shared.frame,
            token: handle.token,
            lastRequestedUse: coordinator.nextUse(),
            capturedAt: shared.capturedAt
        )
        if traceRecorder.isActive {
            traceRecorder.record(record(
                .previewAdopted,
                token: handle.token,
                pixelWidth: shared.frame.surface.width,
                pixelHeight: shared.frame.surface.height,
                bytes: shared.frame.surface.allocationSize
            ))
        }
        return shared.frame
    }

    func releaseCache(reason: CacheReleaseReason = .explicitRelease) {
        guard !isPresenting || usesStrictCoverage && reason == .memoryPressure else { return }
        let handles = Array(previewCache.keys)
        if traceRecorder.isActive {
            for cached in previewCache.values {
                traceEviction(cached, reason: reason.traceReason, cachedCount: 0)
            }
        }
        previewCache.removeAll()
        for handle in handles { onPreview(handle, nil) }
    }

    func removeCachedPreview(for handle: WindowHandle, reason: OverviewFrameTrace.PreviewReason) {
        guard let cached = previewCache.removeValue(forKey: handle) else { return }
        traceEviction(cached, reason: reason)
        if pinsAllRetainedPreviews { coordinator.reconsiderDeferredPreviews() }
    }

    private func traceEviction(
        _ cached: CachedPreview,
        reason: OverviewFrameTrace.PreviewReason,
        cachedCount: Int? = nil
    ) {
        guard traceRecorder.isActive else { return }
        traceRecorder.record(record(
            .previewEvicted,
            token: cached.token,
            reason: reason,
            pixelWidth: cached.frame.surface.width,
            pixelHeight: cached.frame.surface.height,
            bytes: cached.frame.surface.allocationSize,
            cachedCount: cachedCount
        ))
    }
}

extension OverviewThumbnailCapture {
    enum CacheReleaseReason {
        case memoryPressure, shutdown, explicitRelease

        var traceReason: OverviewFrameTrace.PreviewReason {
            switch self {
            case .memoryPressure: .memoryPressure
            case .shutdown: .shutdown
            case .explicitRelease: .explicitRelease
            }
        }
    }
}
