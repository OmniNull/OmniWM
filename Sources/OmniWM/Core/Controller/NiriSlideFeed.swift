// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

@MainActor
final class NiriSlideFeed {
    private var output: OverviewPreviewStream?
    private var stream: SkyLightWindowStream?
    private var start: Task<Void, Never>?

    init?(
        of token: WindowToken, size: CGSize, scale: CGFloat,
        onFrame: @escaping @MainActor (OverviewPreviewFrame) -> Void, onEnd: @escaping @MainActor () -> Void
    ) {
        let output = OverviewPreviewStream(
            onReady: { [weak self] in
                Task { @MainActor in
                    if let frame = self?.output?.take() { onFrame(frame) }
                }
            },
            onFailure: { [weak self] in
                Task { @MainActor in
                    if self != nil { onEnd() }
                }
            }
        )
        guard let stream = SkyLight.shared.windowStream(
            for: token, size: .exact(size, tolerance: NiriSlideStrip.sizeTolerance, displayScale: scale), pace: .slide,
            onFrame: { surface, windowSize, windowRect in
                if NiriSlideStrip.matches(windowSize, size),
                   let frame = OverviewPreviewFrame(
                       surface: surface, windowSize: windowSize, windowRect: windowRect
                   )
                {
                    output.offer(frame)
                } else {
                    output.sourceStopped()
                }
            },
            onStop: { output.sourceStopped() }
        ) else { return nil }
        self.output = output
        self.stream = stream
        start = Task {
            do {
                try await stream.start()
            } catch {
                ScreenCapturePermissionMonitor.shared.noteCaptureFailure(error)
                output.sourceStopped()
            }
        }
    }

    static func estimatedBytes(ofWindow size: CGSize, scale: CGFloat) -> Int {
        let tolerance = NiriSlideStrip.sizeTolerance
        let largest = CGSize(width: size.width + tolerance, height: size.height + tolerance)
        let picture = CGRect(origin: .zero, size: WindowShadowMargins.activeWindow.whole(around: largest))
        return WorkspaceSwipeDisplaySnapshot.estimatedBytes(of: picture, scale: scale)
            * SkyLightWindowStream.Pace.slide.queueDepth
    }

    isolated deinit {
        output?.invalidate()
        start?.cancel()
        guard let stream else { return }
        Task { await stream.stop() }
    }
}
