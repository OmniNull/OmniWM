// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import IOSurface

actor SkyLightWindowStream {
    typealias FrameHandler = @Sendable (_ surface: IOSurface, _ windowSize: CGSize) -> Void

    struct Pace {
        let framesPerSecond: Double
        let queueDepth: Int
        let asksForExactSize: Bool
        let refusesProtectedWindows: Bool

        static let preview = Pace(
            framesPerSecond: 5, queueDepth: 3, asksForExactSize: true, refusesProtectedWindows: false
        )
        static let slide = Pace(
            framesPerSecond: 5, queueDepth: 2, asksForExactSize: false, refusesProtectedWindows: true
        )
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
        let windowBounds: SkyLightTransactionFunctions.GetWindowBoundsFunc
        let ownsWindow: @Sendable (_ token: WindowToken, _ windowId: UInt32, _ connectionId: Int32) -> Bool
        let isProtected: @Sendable (_ windowId: UInt32, _ connectionId: Int32) -> Bool
        let isDenied: @Sendable () -> Bool
    }

    static let frameQueue = DispatchQueue(label: "app.omniwm.window-stream.frames", qos: .userInitiated)
    private static let startQueue = DispatchQueue(
        label: "app.omniwm.window-stream.start", qos: .userInitiated, attributes: .concurrent
    )

    private nonisolated let queue = DispatchSerialQueue(label: "app.omniwm.window-stream", target: startQueue)
    private let token: WindowToken
    private let pixelSize: CGSize
    private let pace: Pace
    private let functions: Functions
    private let connection: SkyLight.WindowInfoConnection
    private let onFrame: FrameHandler
    private let onStop: @Sendable () -> Void
    private var stream: Unmanaged<CFTypeRef>?
    private var isStopping = false

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(
        token: WindowToken, pixelSize: CGSize, pace: Pace,
        functions: Functions, connection: SkyLight.WindowInfoConnection,
        onFrame: @escaping FrameHandler, onStop: @escaping @Sendable () -> Void
    ) {
        self.token = token
        self.pixelSize = pixelSize
        self.pace = pace
        self.functions = functions
        self.connection = connection
        self.onFrame = onFrame
        self.onStop = onStop
    }

    func start() throws {
        try Task.checkCancellation()
        guard stream == nil else { return }
        guard let windowId = UInt32(exactly: token.windowId), windowId != 0,
              connection.performNow({ cid in
                  functions.ownsWindow(token, windowId, cid)
                      && !(pace.refusesProtectedWindows && functions.isProtected(windowId, cid))
              }) == true
        else { throw StartFailure.windowUnavailable }
        let handler: SkyLightSurfaceFunctions.WindowStreamHandler = { [
            self, connection, capturedShape = functions.capturedShape, windowBounds = functions.windowBounds, onFrame,
            asksForExactSize = pace.asksForExactSize
        ] status, _, surface, update in
            switch CGDisplayStreamFrameStatus(rawValue: status) {
            case .frameComplete:
                guard let surface else { return }
                let captured = capturedShape(update)
                if !asksForExactSize, let captured {
                    onFrame(surface, captured)
                    return
                }
                let current = connection.performNow { cid -> CGSize? in
                    var bounds = CGRect.zero
                    return windowBounds(cid, windowId, &bounds) == .success ? bounds.size : nil
                }
                if let size = Self.windowSize(current, capturedAs: captured) { onFrame(surface, size) }
            case .stopped:
                Task { await self.ended() }
            default:
                break
            }
        }
        guard let created = functions.create(
            windowId, SkyLightSurfaceFunctions.fullBackingCaptureOptions, properties, Self.frameQueue, handler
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

    private static func windowSize(_ current: CGSize?, capturedAs wholePoints: CGSize?) -> CGSize? {
        guard let wholePoints else { return current }
        let rounding: CGFloat = 1
        guard let current,
              (wholePoints.width - rounding) * current.height <= current.width * wholePoints.height,
              (wholePoints.height - rounding) * current.width <= current.height * wholePoints.width
        else { return wholePoints }
        return current
    }

    private var properties: CFDictionary {
        [
            "kCGDisplayStreamMinimumFrameTime": 1 / pace.framesPerSecond,
            "kCGDisplayStreamQueueDepth": pace.queueDepth,
            "kCGDisplayStreamShowCursor": false,
            "kCGDisplayStreamPreserveAspectRatio": true,
            "CGDisplayStreamRequestedSize": pixelSize.dictionaryRepresentation,
            "AlwaysScaleToFit": true,
            "IncludeChildWinClip": true
        ] as CFDictionary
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
            windowBounds: transactions.getWindowBounds, ownsWindow: SkyLightWindowIdentity(queries).matches,
            isProtected: { [getSharingState = surfaces.getWindowSharingState] windowId, cid in
                var state = CGWindowSharingType.none.rawValue
                guard let getSharingState else { return false }
                return getSharingState(cid, windowId, &state) != .success || state == CGWindowSharingType.none.rawValue
            },
            isDenied: { !PrivacyAccess.allowsScreenCapture }
        )
    }

    func windowStream(
        for token: WindowToken, pixelSize: CGSize, pace: SkyLightWindowStream.Pace,
        onFrame: @escaping SkyLightWindowStream.FrameHandler, onStop: @escaping @Sendable () -> Void
    ) -> SkyLightWindowStream? {
        guard let functions = windowStreamFunctions, let connection = captureConnection() else { return nil }
        return SkyLightWindowStream(
            token: token, pixelSize: pixelSize, pace: pace,
            functions: functions, connection: connection, onFrame: onFrame, onStop: onStop
        )
    }
}
