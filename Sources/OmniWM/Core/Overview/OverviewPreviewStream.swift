// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Synchronization

final class OverviewPreviewStream: Sendable {
    private struct State {
        var active = true
        var scheduled = false
        var pending: OverviewPreviewFrame?
    }

    private let state = Mutex(State())
    private let onReady: @Sendable () -> Void
    private let onFailure: @Sendable () -> Void

    init(onReady: @escaping @Sendable () -> Void, onFailure: @escaping @Sendable () -> Void) {
        self.onReady = onReady
        self.onFailure = onFailure
    }

    func offer(_ frame: OverviewPreviewFrame) {
        let schedule = state.withLock { value in
            guard value.active else { return false }
            value.pending = frame
            guard !value.scheduled else { return false }
            value.scheduled = true
            return true
        }
        if schedule { onReady() }
    }

    func take() -> OverviewPreviewFrame? {
        state.withLock { value in
            let frame = value.pending
            value.pending = nil
            value.scheduled = false
            return frame
        }
    }

    func invalidate() {
        _ = deactivate()
    }

    func sourceStopped() {
        if deactivate() { onFailure() }
    }

    private func deactivate() -> Bool {
        state.withLock { value in
            let wasActive = value.active
            value.active = false
            value.pending = nil
            return wasActive
        }
    }
}

@MainActor
protocol OverviewPreviewStreamControl: AnyObject {
    func start() async throws
    func stop()
}

@MainActor
final class OverviewNativePreviewStream: OverviewPreviewStreamControl {
    private var stream: SkyLightWindowStream?

    init(
        token: WindowToken, pixelWidth: Int, pixelHeight: Int, pace: SkyLightWindowStream.Pace = .preview,
        output: OverviewPreviewStream
    ) {
        stream = SkyLight.shared.windowStream(
            for: token,
            size: .fitting(CGSize(width: pixelWidth, height: pixelHeight)),
            pace: pace,
            onFrame: { surface, windowSize, windowRect in
                if let frame = OverviewPreviewFrame(
                    surface: surface, windowSize: windowSize, windowRect: windowRect
                ) {
                    output.offer(frame)
                } else {
                    output.sourceStopped()
                }
            },
            onStop: { output.sourceStopped() }
        )
    }

    isolated deinit {
        stop()
    }

    func start() async throws {
        guard let stream else { throw SkyLightWindowStream.StartFailure.refused }
        try await stream.start()
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        Task { await stream.stop() }
    }
}
