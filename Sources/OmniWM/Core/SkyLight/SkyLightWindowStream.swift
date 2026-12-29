// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import IOSurface
import Synchronization

actor SkyLightWindowStream {
    typealias FrameHandler = @Sendable (_ surface: IOSurface, _ windowSize: CGSize, _ windowRect: CGRect) -> Void

    struct Pace {
        let framesPerSecond: Double
        let queueDepth: Int
        let refusesProtectedWindows: Bool

        static let preview = Pace(framesPerSecond: 30, queueDepth: 3, refusesProtectedWindows: false)
        static let edgePicture = Pace(framesPerSecond: 5, queueDepth: 3, refusesProtectedWindows: false)
        static let slide = Pace(framesPerSecond: 60, queueDepth: 2, refusesProtectedWindows: true)
    }

    enum PictureSize {
        case fitting(CGSize)
        case exact(CGSize, tolerance: CGFloat, displayScale: CGFloat)
    }

    enum StartFailure: Error {
        case windowUnavailable
        case denied
        case refused
    }

    struct Functions: Sendable {
        var create: SkyLightSurfaceFunctions.CreateWindowStreamFunc
        let start: SkyLightSurfaceFunctions.ControlWindowStreamFunc
        let stop: SkyLightSurfaceFunctions.ControlWindowStreamFunc
        let capturedShape: @Sendable (_ update: CFTypeRef?) -> CGSize?
        let outline: @Sendable (_ token: WindowToken, _ windowId: UInt32) -> @Sendable (Int32) -> WindowOutline?
        let naturalScale: @Sendable (_ windowId: UInt32, _ connectionId: Int32) -> CGFloat?
        let isProtected: @Sendable (_ windowId: UInt32, _ connectionId: Int32) -> Bool
        let isDenied: @Sendable () -> Bool
    }

    static let frameQueue = DispatchQueue(label: "app.omniwm.window-stream.frames", qos: .userInitiated)
    private static let startQueue = DispatchQueue(
        label: "app.omniwm.window-stream.start", qos: .userInitiated, attributes: .concurrent
    )

    private nonisolated let queue = DispatchSerialQueue(label: "app.omniwm.window-stream", target: startQueue)
    private let token: WindowToken
    private let size: PictureSize
    private let pace: Pace
    private let functions: Functions
    private let connection: SkyLight.WindowInfoConnection
    private let onFrame: FrameHandler
    private let onStop: @Sendable () -> Void
    private nonisolated let shownMargins = Mutex(WindowShadowMargins.activeWindow)
    private var stream: Unmanaged<CFTypeRef>?
    private var isStopping = false

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(
        token: WindowToken, size: PictureSize, pace: Pace,
        functions: Functions, connection: SkyLight.WindowInfoConnection,
        onFrame: @escaping FrameHandler, onStop: @escaping @Sendable () -> Void
    ) {
        self.token = token
        self.size = size
        self.pace = pace
        self.functions = functions
        self.connection = connection
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func start() throws {
        try Task.checkCancellation()
        guard stream == nil else { return }
        guard let windowId = UInt32(exactly: token.windowId), windowId != 0
        else { throw StartFailure.windowUnavailable }
        let outline = functions.outline(token, windowId)
        guard let (window, placement) = connection.performNow({ place(windowId, outlined: outline, on: $0) })
        else { throw StartFailure.windowUnavailable }
        shownMargins.withLock { $0 = window.margins }
        let handler: SkyLightSurfaceFunctions.WindowStreamHandler = { [
            self, connection, capturedShape = functions.capturedShape, onFrame
        ] status, _, surface, update in
            switch CGDisplayStreamFrameStatus(rawValue: status) {
            case .frameComplete:
                guard let surface else { return }
                let current = connection.performNow(outline) ?? window
                let size = placement.size(current.size, capturedAs: capturedShape(update))
                let pictured = WindowOutline(size: size, margins: current.margins)
                onFrame(surface, size, rect(of: pictured, in: surface, placed: placement))
            case .stopped:
                Task { await self.ended() }
            default:
                break
            }
        }
        guard let created = functions.create(
            windowId, SkyLightSurfaceFunctions.fullBackingCaptureOptions | SkyLightSurfaceFunctions.withShadow,
            properties(for: placement), Self.frameQueue, handler
        ) else { throw functions.isDenied() ? StartFailure.denied : StartFailure.refused }
        do {
            try Task.checkCancellation()
            guard functions.start(created.takeUnretainedValue()) == CGError.success.rawValue else {
                throw StartFailure.refused
            }
        } catch {
            created.release()
            throw error
        }
        stream = created
    }

    func stop() {
        guard let stream, !isStopping else { return }
        isStopping = true
        if functions.stop(stream.takeUnretainedValue()) != CGError.success.rawValue { releaseBetweenFrames() }
    }

    private func ended() {
        releaseBetweenFrames()
        onStop()
    }

    private func releaseBetweenFrames() {
        guard let stream else { return }
        self.stream = nil
        Self.frameQueue.sync { stream.release() }
    }

    private func place(
        _ windowId: UInt32, outlined outline: (Int32) -> WindowOutline?, on connectionId: Int32
    ) -> (WindowOutline, WindowPicturePlacement)? {
        guard !(pace.refusesProtectedWindows && functions.isProtected(windowId, connectionId)),
              let window = outline(connectionId), window.size.hasFinitePositiveDimensions()
        else { return nil }
        switch size {
        case let .fitting(pixels):
            return (window, WindowPicturePlacement(of: window, fitting: pixels))
        case let .exact(expected, tolerance, displayScale):
            guard abs(window.size.width - expected.width) <= tolerance,
                  abs(window.size.height - expected.height) <= tolerance
            else { return nil }
            let scale = min(functions.naturalScale(windowId, connectionId) ?? displayScale, displayScale)
            return (window, WindowPicturePlacement(of: window, naturalScale: scale))
        }
    }

    private nonisolated func rect(
        of window: WindowOutline, in surface: IOSurface, placed placement: WindowPicturePlacement
    ) -> CGRect {
        let current = placement.rect(of: window)
        return shownMargins.withLock { shown in
            guard window.margins != shown else { return current }
            let previous = placement.rect(of: WindowOutline(size: window.size, margins: shown))
            let (atPrevious, atCurrent) = surface.opacitySteps(atLeftEdgesOf: previous, current)
            if atPrevious > atCurrent { return previous }
            shown = window.margins
            return current
        }
    }

    private func properties(for placement: WindowPicturePlacement) -> CFDictionary {
        [
            "kCGDisplayStreamMinimumFrameTime": 1 / pace.framesPerSecond,
            "kCGDisplayStreamQueueDepth": pace.queueDepth,
            "kCGDisplayStreamShowCursor": false,
            "kCGDisplayStreamPreserveAspectRatio": true,
            "CGDisplayStreamRequestedSize": placement.requestedPixels.dictionaryRepresentation,
            "AlwaysScaleToFit": placement.naturalScale == nil,
            "IncludeChildWinClip": true
        ] as CFDictionary
    }
}

extension IOSurface {
    fileprivate func opacitySteps(atLeftEdgesOf first: CGRect, _ second: CGRect) -> (Int, Int) {
        guard bytesPerElement == MemoryLayout<UInt32>.size, lock(options: .readOnly, seed: nil) == KERN_SUCCESS
        else { return (0, 0) }
        defer { unlock(options: .readOnly, seed: nil) }
        return (opacityStep(atLeftEdgeOf: first), opacityStep(atLeftEdgeOf: second))
    }

    private func opacityStep(atLeftEdgeOf rect: CGRect) -> Int {
        let blurredPixels = 3
        let opacityByte = 3
        let row = Int(rect.midY)
        let edge = Int(rect.minX.rounded())
        guard 0 ..< height ~= row, 0 ..< width ~= edge else { return 0 }
        let pixels = baseAddress.assumingMemoryBound(to: UInt8.self) + row * bytesPerRow
        let inside = Int(pixels[edge * bytesPerElement + opacityByte])
        return edge < blurredPixels
            ? inside : inside - Int(pixels[(edge - blurredPixels) * bytesPerElement + opacityByte])
    }
}

extension SkyLight {
    var windowStreamFunctions: SkyLightWindowStream.Functions? {
        guard let create = surfaces.createWindowStream, let start = surfaces.startWindowStream,
              let stop = surfaces.stopWindowStream
        else { return nil }
        return SkyLightWindowStream.Functions(
            create: create, start: start, stop: stop,
            capturedShape: { [getRects = surfaces.getStreamUpdateRects] update in
                let windowRectangle: Int32 = 4
                var count = 0
                guard let update, let rectangles = getRects?(update, windowRectangle, &count), count > 0
                else { return nil }
                return rectangles.pointee.size
            },
            outline: SkyLightWindowIdentity(queries).outline,
            naturalScale: { [getResolution = surfaces.getWindowResolution] windowId, cid in
                var scale: CGFloat = 0
                return getResolution?(cid, windowId, &scale) == .success && scale > 0 ? scale : nil
            },
            isProtected: { [getSharingState = surfaces.getWindowSharingState] windowId, cid in
                var state = CGWindowSharingType.none.rawValue
                guard let getSharingState else { return false }
                return getSharingState(cid, windowId, &state) != .success || state == CGWindowSharingType.none.rawValue
            },
            isDenied: { !PrivacyAccess.allowsScreenCapture }
        )
    }

    func windowStream(
        for token: WindowToken, size: SkyLightWindowStream.PictureSize, pace: SkyLightWindowStream.Pace,
        onFrame: @escaping SkyLightWindowStream.FrameHandler, onStop: @escaping @Sendable () -> Void
    ) -> SkyLightWindowStream? {
        guard let functions = windowStreamFunctions, let connection = captureConnection() else { return nil }
        return SkyLightWindowStream(
            token: token, size: size, pace: pace,
            functions: functions, connection: connection, onFrame: onFrame, onStop: onStop
        )
    }
}
