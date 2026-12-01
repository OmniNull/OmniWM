// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Dispatch
import Foundation
import ScreenCaptureKit

@MainActor
final class PreviewCaptureCoordinator {
    static let shared = PreviewCaptureCoordinator()

    struct SharedPreview {
        let frame: OverviewPreviewFrame
        let capturedAt: UInt64
    }

    private final class WeakCapture {
        weak var capture: OverviewThumbnailCapture?

        init(_ capture: OverviewThumbnailCapture) {
            self.capture = capture
        }
    }

    @MainActor
    private final class DiscoveryRace {
        var continuation: CheckedContinuation<Void, Never>?
        var outcome: Result<[SCWindow], any Error>?

        func finish(_ outcome: Result<[SCWindow], any Error>?) {
            guard let continuation else { return }
            self.outcome = outcome
            self.continuation = nil
            continuation.resume()
        }
    }

    private struct RetainedFrame {
        let bytes: Int
        var lastUse: UInt64 = 0
        var pinned = false
        var holders: [(capture: OverviewThumbnailCapture, handle: WindowHandle)] = []
    }

    typealias WindowDiscovery = @MainActor () async throws -> [SCWindow]

    private static let discoveryTimeout: Duration = .seconds(3)

    private let ownedWindowRegistry: OwnedWindowRegistry
    private let discoverWindows: WindowDiscovery
    private let sleep: @MainActor (Duration) async throws -> Void
    private let memoryPressure: any DispatchSourceMemoryPressure
    private var captures: [WeakCapture] = []
    private var windowsByToken: [WindowToken: SCWindow] = [:]
    private var discoveryTask: Task<Int?, Never>?
    private var clock: UInt64 = 0
    private var memoryPressureObservers: [UUID: @MainActor (Bool) -> Void] = [:]
    private(set) var isUnderMemoryPressure = false

    init(
        ownedWindowRegistry: OwnedWindowRegistry = .shared,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        discoverWindows: @escaping WindowDiscovery = {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false).windows
        }
    ) {
        self.ownedWindowRegistry = ownedWindowRegistry
        self.sleep = sleep
        self.discoverWindows = discoverWindows
        memoryPressure = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: .main
        )
        memoryPressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleMemoryPressure(self?.memoryPressure.data ?? [])
            }
        }
        memoryPressure.activate()
    }

    isolated deinit {
        memoryPressure.cancel()
    }

    func register(_ capture: OverviewThumbnailCapture) {
        captures.append(WeakCapture(capture))
    }

    func addMemoryPressureObserver(_ observer: @escaping @MainActor (Bool) -> Void) -> UUID {
        let id = UUID()
        memoryPressureObservers[id] = observer
        return id
    }

    func removeMemoryPressureObserver(_ id: UUID) {
        memoryPressureObservers.removeValue(forKey: id)
    }

    func handleMemoryPressure(_ events: DispatchSource.MemoryPressureEvent) {
        if events.contains(.warning) || events.contains(.critical) {
            isUnderMemoryPressure = true
            releaseCaches(reason: .memoryPressure)
        } else if events.contains(.normal) {
            isUnderMemoryPressure = false
        } else {
            return
        }
        for observer in memoryPressureObservers.values { observer(isUnderMemoryPressure) }
    }

    func nextUse() -> UInt64 {
        clock &+= 1
        return clock
    }

    func window(for token: WindowToken) async -> (window: SCWindow?, discoveredCount: Int?) {
        if let window = windowsByToken[token] { return (window, nil) }
        if let discoveryTask {
            _ = await discoveryTask.value
            return (windowsByToken[token], nil)
        }
        let task = Task { @MainActor [weak self] () -> Int? in
            guard let self else { return nil }
            do {
                guard let windows = try await discoverWindowsWithinTimeout() else {
                    FallbackFiringRecorder.shared.note(.capture, "overviewContentTimeout")
                    return nil
                }
                windowsByToken = Dictionary(uniqueKeysWithValues: windows.compactMap { window in
                    guard let app = window.owningApplication,
                          ownedWindowRegistry.isCaptureEligible(windowNumber: Int(window.windowID))
                    else { return nil }
                    return (WindowToken(pid: app.processID, windowId: Int(window.windowID)), window)
                })
                return windowsByToken.count
            } catch {
                ScreenCapturePermissionMonitor.shared.noteCaptureFailure(error)
                FallbackFiringRecorder.shared.note(.capture, "overviewContentException")
                return nil
            }
        }
        discoveryTask = task
        let discoveredCount = await task.value
        discoveryTask = nil
        return (windowsByToken[token], discoveredCount)
    }

    private func discoverWindowsWithinTimeout() async throws -> [SCWindow]? {
        let race = DiscoveryRace()
        await withCheckedContinuation { continuation in
            race.continuation = continuation
            let timeout = Task { @MainActor [sleep] in
                do {
                    try await sleep(Self.discoveryTimeout)
                } catch {
                    return
                }
                race.finish(nil)
            }
            Task { @MainActor [discoverWindows] in
                do {
                    let windows = try await discoverWindows()
                    race.finish(.success(windows))
                } catch {
                    race.finish(.failure(error))
                }
                timeout.cancel()
            }
        }
        return try race.outcome?.get()
    }

    func sharedPreview(
        for token: WindowToken,
        excluding requester: OverviewThumbnailCapture? = nil,
        satisfying request: OverviewPreviewRequest? = nil
    ) -> SharedPreview? {
        var newest: SharedPreview?
        for capture in liveCaptures() where capture !== requester {
            guard let candidate = capture.retainedPreview(matching: token),
                  request.map({ candidate.frame.covers($0) }) ?? true,
                  candidate.capturedAt > newest?.capturedAt ?? 0
            else { continue }
            newest = candidate
        }
        return newest
    }

    func availableRetainedBytes(for requester: OverviewThumbnailCapture) -> Int {
        let captures = liveCaptures()
        var remaining = captures.map(\.maximumRetainedBytes).max() ?? requester.maximumRetainedBytes
        var countedFrames: Set<ObjectIdentifier> = []
        for capture in captures where capture !== requester {
            capture.forEachRetainedPreview { _, frame, _ in
                if countedFrames.insert(ObjectIdentifier(frame)).inserted {
                    remaining -= frame.surface.allocationSize
                }
            }
        }
        return max(0, remaining)
    }

    func trimRetainedPreviews() {
        let captures = liveCaptures()
        guard let budget = captures.map(\.maximumRetainedBytes).max() else { return }
        var frames: [ObjectIdentifier: RetainedFrame] = [:]
        for capture in captures {
            let pinned = capture.isPresenting
            capture.forEachRetainedPreview { handle, frame, lastUse in
                let key = ObjectIdentifier(frame)
                var entry = frames[key] ?? RetainedFrame(bytes: frame.surface.allocationSize)
                entry.lastUse = max(entry.lastUse, lastUse)
                entry.pinned = entry.pinned || pinned
                entry.holders.append((capture, handle))
                frames[key] = entry
            }
        }
        guard frames.values.reduce(0, { $0 + $1.bytes }) > budget else { return }
        var remaining = budget - frames.values.filter(\.pinned).reduce(0) { $0 + $1.bytes }
        for entry in frames.values.filter({ !$0.pinned }).sorted(by: { $0.lastUse > $1.lastUse }) {
            if entry.bytes <= remaining {
                remaining -= entry.bytes
            } else {
                for holder in entry.holders {
                    holder.capture.evictRetainedPreview(for: holder.handle)
                }
            }
        }
    }

    func windowRemoved(_ token: WindowToken) {
        windowsByToken[token] = nil
        for capture in liveCaptures() {
            capture.remove(token: token)
        }
    }

    func releaseCaches(reason: OverviewThumbnailCapture.CacheReleaseReason) {
        for capture in liveCaptures() {
            capture.releaseCache(reason: reason)
        }
    }

    private func liveCaptures() -> [OverviewThumbnailCapture] {
        captures.removeAll { $0.capture == nil }
        return captures.compactMap(\.capture)
    }
}

extension OverviewThumbnailCapture {
    enum CacheReleaseReason {
        case memoryPressure, shutdown, explicitRelease, scaleChanged

        var traceReason: OverviewFrameTrace.PreviewReason {
            switch self {
            case .memoryPressure: .memoryPressure
            case .shutdown: .shutdown
            case .explicitRelease: .explicitRelease
            case .scaleChanged: .scaleChanged
            }
        }
    }
}
