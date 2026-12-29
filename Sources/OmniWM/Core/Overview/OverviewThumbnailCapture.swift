// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import IOSurface
import QuartzCore

@MainActor
final class OverviewThumbnailCapture {
    typealias StreamFactory = @MainActor (OverviewPreviewRequest, OverviewPreviewStream) async throws
        -> any OverviewPreviewStreamControl

    private static var nextCacheId: UInt64 = 0
    static let concurrentStartsLimit = 4

    private enum Status: Equatable {
        case queued, starting, running, completed, failed
        case deferred(Int)
    }

    private final class Source {
        let id: UInt64
        let generation: UInt64
        let request: OverviewPreviewRequest
        var stopsAfterFirstFrame = false
        let requestedAt = CACurrentMediaTime()
        var status = Status.queued
        var publishedAt: UInt64?
        var published: Bool {
            publishedAt != nil
        }

        var lastRequestedUse: UInt64 = 0
        var output: OverviewPreviewStream?
        var control: (any OverviewPreviewStreamControl)?
        var firstFrameReservation: PreviewCaptureCoordinator.Reservation?

        init(id: UInt64, generation: UInt64, request: OverviewPreviewRequest) {
            self.id = id
            self.generation = generation
            self.request = request
        }
    }

    private static let startTimeout: Duration = .seconds(3)

    private let consumer: OverviewFrameTrace.PreviewConsumer
    private let cacheId: UInt64
    let traceRecorder: OverviewFrameTrace.Recorder
    let coordinator: PreviewCaptureCoordinator
    let adoptsProvisionalPreviews: Bool
    private let hasCaptureAccess: @MainActor () -> Bool
    private let streamFactory: StreamFactory?
    private let sleep: @MainActor (Duration) async throws -> Void
    private var generation: UInt64 = 1
    private var nextSourceId: UInt64 = 0
    private var sources: [ObjectIdentifier: Source] = [:]
    private var sourceOrder: [ObjectIdentifier] = []
    private var starts: [UInt64: Task<Void, Never>] = [:]
    var previewCache: [WindowHandle: CachedPreview] = [:]
    let maximumRetainedBytes: Int
    private var stopsAfterFirstFrame = false
    private(set) var isPresenting = false
    var onPreview: @MainActor (WindowHandle, OverviewPreviewFrame?) -> Void = { _, _ in }
    var onReadinessChange: @MainActor () -> Void = {}
    var onCaptureStarted: @MainActor () -> Void = {}

    init(
        coordinator: PreviewCaptureCoordinator = .shared,
        consumer: OverviewFrameTrace.PreviewConsumer = .overview,
        traceRecorder: OverviewFrameTrace.Recorder = OverviewFrameTrace.shared,
        hasCaptureAccess: @escaping @MainActor () -> Bool = { ScreenCapturePermissionMonitor.shared.isGranted },
        adoptsProvisionalPreviews: Bool = true,
        maximumRetainedBytes: Int = 128 * 1_024 * 1_024,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        streamFactory: StreamFactory? = nil
    ) {
        Self.nextCacheId &+= 1
        cacheId = Self.nextCacheId
        self.consumer = consumer
        self.traceRecorder = traceRecorder
        self.coordinator = coordinator
        self.adoptsProvisionalPreviews = adoptsProvisionalPreviews
        self.hasCaptureAccess = hasCaptureAccess
        self.maximumRetainedBytes = max(0, maximumRetainedBytes)
        self.streamFactory = streamFactory
        self.sleep = sleep
        coordinator.register(self)
    }

    isolated deinit {
        coordinator.retireCapture(swiping: usesStrictCoverage)
    }

    var hasPendingFirstFrames: Bool {
        sources.values.contains {
            !$0.published && ($0.status == .queued || $0.status == .starting || $0.status == .running)
        }
    }

    var usesStrictCoverage: Bool {
        consumer == .workspaceSwipe
    }

    func reconcile(
        represented: Set<WindowHandle>, visible: [OverviewPreviewRequest],
        prioritizing selectedHandle: WindowHandle? = nil,
        retainingUnrepresentedPreviews: Bool = false,
        firstFrameOnly: Bool = false,
        firstFrameHandles: Set<WindowHandle> = [], requiresFreshFrames: Bool = false
    ) {
        isPresenting = true
        stopsAfterFirstFrame = firstFrameOnly
        for handle in Array(previewCache.keys)
            where (!retainingUnrepresentedPreviews && !represented.contains(handle))
            || previewCache[handle]?.token != handle.token
        {
            let reason: OverviewFrameTrace.PreviewReason = previewCache[handle]?.token != handle.token
                ? .tokenChanged : .unrepresented
            removeCachedPreview(for: handle, reason: reason)
            onPreview(handle, nil)
        }
        var requests = OverviewThumbnailSizing.collectRequests(
            represented: represented, visible: visible, selectedHandle: selectedHandle, sourceOrder: &sourceOrder
        )
        if usesStrictCoverage { discardInsufficientPreviews(for: requests.values) }
        if !requiresFreshFrames {
            adoptSharedPreviews(for: &requests) { firstFrameOnly || firstFrameHandles.contains($0) }
        }
        retireStaleSources(for: requests, firstFrameOnly: firstFrameOnly, firstFrameHandles: firstFrameHandles)
        guard !requests.isEmpty, hasCaptureAccess() else {
            for source in sources.values { retire(source) }
            sources.removeAll()
            onReadinessChange()
            return
        }
        var added = false
        for key in sourceOrder {
            guard sources[key] == nil, let request = requests[key] else { continue }
            let source = enqueue(request, key: key)
            source.stopsAfterFirstFrame = firstFrameOnly || firstFrameHandles.contains(request.handle)
            added = true
        }
        for key in sourceOrder.reversed() {
            guard let source = sources[key] else { continue }
            let use = coordinator.nextUse()
            source.lastRequestedUse = use
            previewCache[source.request.handle]?.lastRequestedUse = use
            completeFirstFrame(source)
        }
        if added { onCaptureStarted() }
        startQueuedSources()
        onReadinessChange()
    }

    private func enqueue(_ request: OverviewPreviewRequest, key: ObjectIdentifier) -> Source {
        nextSourceId &+= 1
        let source = Source(id: nextSourceId, generation: generation, request: request)
        sources[key] = source
        trace(.previewRequested, source: source)
        return source
    }

    func resumeDeferredPreviews() {
        var added = false
        for key in sourceOrder {
            guard let source = sources[key], case let .deferred(bytes) = source.status, isCurrent(source),
                  coordinator.canResume(bytes: bytes, replacing: source.request.handle, in: self)
            else { continue }
            let next = enqueue(source.request, key: key)
            next.lastRequestedUse = source.lastRequestedUse
            next.stopsAfterFirstFrame = source.stopsAfterFirstFrame
            added = true
        }
        guard added else { return }
        onCaptureStarted()
        startQueuedSources()
        onReadinessChange()
    }

    private func retireStaleSources(
        for requests: [ObjectIdentifier: OverviewPreviewRequest],
        firstFrameOnly: Bool,
        firstFrameHandles: Set<WindowHandle>
    ) {
        let strict = usesStrictCoverage
        for (key, source) in sources {
            let request = requests[key]
            let live = request.map { !firstFrameOnly && !firstFrameHandles.contains($0.handle) } ?? false
            let needsExactRequest = if case .deferred = source.status { true } else { strict }
            guard let request, request.token == source.request.token, !(live && source.status == .completed),
                  !strict || !source.published || previewCache[request.handle]?.capturedAt == source.publishedAt,
                  !needsExactRequest || request == source.request && source.status != .failed
            else {
                retire(source)
                sources.removeValue(forKey: key)
                continue
            }
            if strict || firstFrameOnly || live { source.stopsAfterFirstFrame = !live }
        }
    }

    func remove(handle: WindowHandle) {
        let key = ObjectIdentifier(handle)
        let source = sources.removeValue(forKey: key)
        if let source { retire(source) }
        sourceOrder.removeAll { $0 == key }
        removeCachedPreview(for: handle, reason: .removed)
        onPreview(handle, nil)
        if usesStrictCoverage, let source, source.status == .running, source.stopsAfterFirstFrame, !source.published {
            startQueuedSources()
        }
        onReadinessChange()
    }

    func clear() {
        generation &+= 1
        isPresenting = false
        for source in sources.values { retire(source) }
        sources.removeAll()
        sourceOrder.removeAll()
        coordinator.trimRetainedPreviews()
        if traceRecorder.isActive {
            traceRecorder.record(record(.previewCacheCleared, reason: .retained, bytes: cachedByteCount))
        }
    }

    private func retire(_ source: Source) {
        if case .deferred = source.status { coordinator.reconsiderDeferredPreviews() }
        source.firstFrameReservation = nil
        source.output?.invalidate()
        source.output = nil
        if starts[source.id] != nil {
            starts[source.id]?.cancel()
        } else {
            source.control?.stop()
            source.control = nil
        }
    }
}

extension OverviewThumbnailCapture {
    private func startQueuedSources() {
        guard hasCaptureAccess() else {
            let refused = sources.values.filter { $0.status == .queued }
            for source in refused { source.status = .failed }
            if !refused.isEmpty { onReadinessChange() }
            return
        }
        var occupied = starts.count
        if usesStrictCoverage {
            for source in sources.values
                where source.status == .running && source.stopsAfterFirstFrame && !source.published
            {
                occupied += 1
            }
        }
        for key in sourceOrder {
            guard occupied < Self.concurrentStartsLimit else { return }
            guard let source = sources[key], source.status == .queued else { continue }
            source.status = usesStrictCoverage ? reserveFirstFrame(for: source) : .starting
            guard source.status == .starting, isCurrent(source) else { continue }
            occupied += 1
            start(source, key: key)
        }
    }

    private func reserveFirstFrame(for source: Source) -> Status {
        guard !source.stopsAfterFirstFrame || !coordinator.isUnderMemoryPressure else { return .failed }
        let request = source.request
        let (pixels, tooManyPixels) = request.pixelWidth.multipliedReportingOverflow(by: request.pixelHeight)
        let (bytes, tooManyBytes) = pixels.multipliedReportingOverflow(by: MemoryLayout<UInt32>.stride)
        guard !tooManyPixels, !tooManyBytes else { return .failed }
        source.firstFrameReservation = coordinator.reserve(
            bytes: bytes, prioritizingPresentation: !source.stopsAfterFirstFrame
        )
        if source.firstFrameReservation != nil { return .starting }
        return source.stopsAfterFirstFrame ? .failed : deferred(bytes: bytes)
    }

    func suspendSpeculativeSources() {
        guard usesStrictCoverage else { return }
        for (key, source) in sources where source.stopsAfterFirstFrame {
            retire(source)
            sources.removeValue(forKey: key)
        }
        onReadinessChange()
    }

    private func start(_ source: Source, key: ObjectIdentifier) {
        let sourceId = source.id
        let output = OverviewPreviewStream(
            onReady: { [weak self] in
                Task { @MainActor [weak self] in self?.publish(key: key, sourceId: sourceId) }
            },
            onFailure: { [weak self] in
                Task { @MainActor [weak self] in self?.streamFailed(key: key, sourceId: sourceId) }
            }
        )
        source.output = output
        starts[source.id] = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let control = try await makeControl(request: source.request, output: output)
                try Task.checkCancellation()
                source.control = control
                try await control.start()
                guard starts[sourceId] != nil else {
                    control.stop()
                    return
                }
                finishStarting(source, failed: false)
            } catch {
                ScreenCapturePermissionMonitor.shared.noteCaptureFailure(error)
                guard starts[sourceId] != nil else { return }
                if !(error is CancellationError),
                   error as? SkyLightWindowStream.StartFailure != .windowUnavailable
                {
                    FallbackFiringRecorder.shared.note(.capture, "overviewStreamStartException")
                }
                finishStarting(source, failed: true)
            }
        }
        Task { @MainActor [weak self, sleep] in
            do {
                try await sleep(Self.startTimeout)
            } catch {
                return
            }
            self?.expireStart(of: source, key: key)
        }
    }

    private func expireStart(of source: Source, key: ObjectIdentifier) {
        let start = starts[source.id]
        if start == nil {
            guard usesStrictCoverage, source.stopsAfterFirstFrame, !source.published,
                  source.status == .running, isCurrent(source)
            else { return }
        }
        start?.cancel()
        FallbackFiringRecorder.shared.note(
            .capture, start == nil ? "workspaceSwipeFirstFrameTimeout" : "overviewStreamStartTimeout"
        )
        finishStarting(source, failed: true)
        if sources[key] === source { sources.removeValue(forKey: key) }
    }

    private func finishStarting(_ source: Source, failed: Bool) {
        starts.removeValue(forKey: source.id)
        if isCurrent(source), !failed, source.status == .starting {
            source.status = .running
            trace(.previewStarted, source: source)
        } else {
            source.firstFrameReservation = nil
            source.output?.invalidate()
            source.control?.stop()
            source.control = nil
            if source.status == .starting || source.status == .running { source.status = .failed }
        }
        startQueuedSources()
        if isCurrent(source) { onReadinessChange() }
    }

    private func isCurrent(_ source: Source) -> Bool {
        source.generation == generation && sources[ObjectIdentifier(source.request.handle)] === source &&
            source.request.handle.token == source.request.token
    }

    private func publish(key: ObjectIdentifier, sourceId: UInt64) {
        guard let source = sources[key], source.id == sourceId,
              isCurrent(source), source.status != .failed,
              let frame = source.output?.take()
        else { return }
        let first = !source.published
        if usesStrictCoverage {
            guard frame.covers(source.request) else {
                refuseFrame(source)
                return
            }
            if first { source.firstFrameReservation = nil }
        }
        if usesStrictCoverage || coordinator.enforcesBudget {
            guard coordinator.admitPreview(
                frame, replacing: source.request.handle, in: self,
                prioritizingPresentation: !source.stopsAfterFirstFrame
            ) else {
                refuseFrame(source, bytes: frame.surface.allocationSize)
                return
            }
        } else {
            coordinator.invalidateBudgetEstimate()
        }
        let capturedAt = coordinator.nextUse()
        source.publishedAt = capturedAt
        previewCache[source.request.handle] = CachedPreview(
            frame: frame,
            token: source.request.token,
            lastRequestedUse: source.lastRequestedUse,
            capturedAt: capturedAt
        )
        if first { trace(.previewArrived, source: source) }
        onPreview(source.request.handle, frame)
        guard first else { return }
        completeFirstFrame(source)
        if usesStrictCoverage, source.status == .completed { startQueuedSources() }
        onReadinessChange()
    }

    private func refuseFrame(_ source: Source, bytes: Int? = nil) {
        retire(source)
        if let bytes, !usesStrictCoverage || !source.stopsAfterFirstFrame {
            source.status = deferred(bytes: bytes)
        } else {
            sources.removeValue(forKey: ObjectIdentifier(source.request.handle))
        }
        startQueuedSources()
        onReadinessChange()
    }

    private func deferred(bytes: Int) -> Status {
        coordinator.deferPreview(bytes: bytes)
        return .deferred(bytes)
    }

    private func completeFirstFrame(_ source: Source) {
        guard source.stopsAfterFirstFrame, source.published, source.status != .completed else { return }
        retire(source)
        source.status = .completed
    }

    private func streamFailed(key: ObjectIdentifier, sourceId: UInt64) {
        guard let source = sources[key], source.id == sourceId, isCurrent(source), source.output != nil else { return }
        source.firstFrameReservation = nil
        source.output?.invalidate()
        source.status = .failed
        if source.stopsAfterFirstFrame { source.control?.stop() }
        source.control = nil
        FallbackFiringRecorder.shared.note(.capture, "overviewStreamException")
        if usesStrictCoverage { startQueuedSources() }
        onReadinessChange()
    }

    private func makeControl(
        request: OverviewPreviewRequest,
        output: OverviewPreviewStream
    ) async throws -> any OverviewPreviewStreamControl {
        if let streamFactory { return try await streamFactory(request, output) }
        guard request.token == request.handle.token, coordinator.isCaptureEligible(request.token) else {
            throw CancellationError()
        }
        return OverviewNativePreviewStream(
            token: request.token, pixelWidth: request.pixelWidth, pixelHeight: request.pixelHeight, output: output
        )
    }

    func notePreviewUse(_ handle: WindowHandle, use: UInt64) {
        sources[ObjectIdentifier(handle)]?.lastRequestedUse = use
    }

    func remove(token: WindowToken) {
        let handles = Set(previewCache.compactMap { handle, cached in
            cached.token == token || handle.token == token ? handle : nil
        }).union(sources.values.compactMap { source in
            source.request.token == token || source.request.handle.token == token ? source.request.handle : nil
        })
        for handle in handles { remove(handle: handle) }
    }

    private func trace(_ event: OverviewFrameTrace.Event, source: Source) {
        guard traceRecorder.isActive else { return }
        let cached = previewCache[source.request.handle]
        traceRecorder.record(record(
            event, sourceId: source.id, requestedAt: source.requestedAt,
            sequence: UInt64(source.request.token.windowId), token: source.request.token,
            reason: event == .previewRequested ? (cached == nil ? .cacheMiss : .cachedRefresh) : nil,
            pixelWidth: source.request.pixelWidth, pixelHeight: source.request.pixelHeight,
            bytes: cached?.frame.surface.allocationSize ?? 0
        ))
    }

    func record(
        _ event: OverviewFrameTrace.Event, sourceId: UInt64 = 0, requestedAt: CFTimeInterval? = nil,
        sequence: UInt64 = 0, token: WindowToken? = nil, reason: OverviewFrameTrace.PreviewReason? = nil,
        pixelWidth: Int = 0, pixelHeight: Int = 0, bytes: Int = 0, cachedCount: Int? = nil
    ) -> OverviewFrameTrace.Record {
        let now = CACurrentMediaTime()
        return OverviewFrameTrace.Record(
            event: event, mediaTime: now, displayId: 0, generation: sourceId, sequence: sequence, progress: 0,
            durationMs: requestedAt.map { (now - $0) * 1000 } ?? 0, waitMs: 0, targetLeadMs: 0,
            pendingInvalidations: 0, endpointScheduled: false, sessionCompleted: false,
            preview: OverviewFrameTrace.Preview(
                consumer: consumer, cacheId: cacheId, pid: token?.pid ?? 0, windowId: token?.windowId ?? 0,
                reason: reason, firstFrameOnly: stopsAfterFirstFrame, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                bytes: bytes, cachedCount: cachedCount ?? previewCache.count
            )
        )
    }
}
