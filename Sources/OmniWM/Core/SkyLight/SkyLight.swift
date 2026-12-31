// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import Synchronization

@MainActor
final class SkyLight {
    static let shared = SkyLight()

    let connections: SkyLightConnectionFunctions
    let queries: SkyLightQueryFunctions
    let transactions: SkyLightTransactionFunctions
    let notifications: SkyLightNotificationFunctions
    let surfaces: SkyLightSurfaceFunctions
    let spaces: SkyLightSpaceFunctions

    typealias ConnectionNotifyCallback = @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
        Int,
        UnsafeMutableRawPointer?,
        Int32
    ) -> Void

    typealias NotifyCallback = @convention(c) (
        UInt32,
        UnsafeMutableRawPointer?,
        Int,
        Int32
    ) -> Void

    private var deferredWindowInfoConnection: WindowInfoConnection?
    private var immediateWindowInfoConnection: WindowInfoConnection?
    private var deferredCaptureConnection: WindowInfoConnection?
    private var deferredPictureConnection: WindowInfoConnection?
    private var swipeCapture: SkyLightSwipeCapture?

    private let capabilitySymbols: [String]
    let screencaptureSelectionExclusionKey = "IgnoreForScreencaptureWindowSelection" as CFString

    private init() {
        var resolver = SkyLightSymbolResolver()
        connections = SkyLightConnectionFunctions(resolver: &resolver)
        queries = SkyLightQueryFunctions(resolver: &resolver)
        transactions = SkyLightTransactionFunctions(resolver: &resolver)
        notifications = SkyLightNotificationFunctions(resolver: &resolver)
        surfaces = SkyLightSurfaceFunctions(resolver: &resolver)
        spaces = SkyLightSpaceFunctions(resolver: &resolver)
        capabilitySymbols = resolver.capabilitySymbols
    }

    func getMainConnectionID() -> Int32 {
        connections.mainConnectionID()
    }

    func capabilityReport() -> [String] {
        capabilitySymbols
    }

    func commit(_ transaction: CFTypeRef) {
        MainThreadAXSpanTrace.measure(.windowServerCommit) {
            transactions.transactionCommit(transaction, 0)
        }
    }

    func windowInfoConnection() -> WindowInfoConnection? {
        if deferredWindowInfoConnection == nil {
            deferredWindowInfoConnection = makeWindowInfoConnection()
        }
        return deferredWindowInfoConnection
    }

    func immediateQueryConnection() -> WindowInfoConnection? {
        if immediateWindowInfoConnection == nil {
            immediateWindowInfoConnection = makeWindowInfoConnection()
        }
        return immediateWindowInfoConnection
    }

    func captureConnection() -> WindowInfoConnection? {
        if deferredCaptureConnection == nil {
            deferredCaptureConnection = makeWindowInfoConnection()
        }
        return deferredCaptureConnection
    }

    func pictureConnection() -> WindowInfoConnection? {
        if deferredPictureConnection == nil {
            deferredPictureConnection = makeWindowInfoConnection(queue: Self.windowPictureQueue)
        }
        return deferredPictureConnection
    }

    func inputConnection() -> WindowInfoConnection? {
        makeWindowInfoConnection()
    }

    nonisolated static func visitOnScreenWindows(
        on connection: WindowInfoConnection?, _ visit: (OnScreenWindow) -> Bool
    ) -> Bool {
        if connection?.visitOnScreenWindows(visit) == true { return true }
        FallbackFiringRecorder.shared.note(.skylight, "onScreenWindowQueryFailed")
        return OnScreenWindow.visitWindowList(visit)
    }

    func workspaceSwipeCapture() -> SkyLightSwipeCapture? {
        if let swipeCapture { return swipeCapture }
        guard let connection = makeWindowInfoConnection(), let capture = surfaces.captureWindowListInRect
        else { return nil }
        let worker = SkyLightSwipeCapture(connection: connection, capture: capture)
        swipeCapture = worker
        return worker
    }

    private func makeWindowInfoConnection(queue: DispatchQueue = windowInfoQueue) -> WindowInfoConnection? {
        guard let newConnection = connections.newConnection,
              let releaseConnection = connections.releaseConnection else { return nil }
        return WindowInfoConnection(
            mainConnectionId: getMainConnectionID(),
            queue: queue,
            queries: queries,
            create: {
                var cid: Int32 = 0
                let error = newConnection(0, &cid)
                return (error, cid)
            },
            release: { _ = releaseConnection($0) }
        )
    }

    func stopWindowInfoQueries() {
        deferredWindowInfoConnection = nil
        immediateWindowInfoConnection = nil
        deferredCaptureConnection = nil
        deferredPictureConnection = nil
        swipeCapture = nil
    }

    final class WindowInfoConnection: Sendable {
        private let mainConnectionId: Int32
        private let queue: DispatchQueue
        private let queries: SkyLightQueryFunctions?
        private let create: @Sendable () -> (CGError, Int32)
        private let release: @Sendable (Int32) -> Void
        private let session = Mutex<(connectionId: Int32?, onScreenRequest: CFTypeRef?)>((nil, nil))

        nonisolated init(
            mainConnectionId: Int32,
            queue: DispatchQueue = windowInfoQueue,
            queries: SkyLightQueryFunctions? = nil,
            create: @escaping @Sendable () -> (CGError, Int32),
            release: @escaping @Sendable (Int32) -> Void
        ) {
            self.mainConnectionId = mainConnectionId
            self.queue = queue
            self.queries = queries
            self.create = create
            self.release = release
        }

        deinit {
            guard let cid = session.withLock({ $0.connectionId }) else { return }
            let release = release
            queue.async {
                release(cid)
            }
        }

        nonisolated func perform<Result: Sendable>(
            _ read: @escaping @Sendable (Int32) -> Result?
        ) async throws -> Result? {
            try await SkyLight.performWindowInfoQuery(on: queue) { [self] in
                performNow(read)
            }
        }

        nonisolated func performNow<Result: Sendable>(_ read: (Int32) -> Result?) -> Result? {
            session.withLock { session in
                open(&session.connectionId).flatMap(read)
            }
        }

        nonisolated func onScreenWindows(
            matching isWanted: @escaping @Sendable (OnScreenWindow) -> Bool
        ) async throws -> [OnScreenWindow]? {
            try await SkyLight.performWindowInfoQuery(on: queue) { [self] in
                var windows: [OnScreenWindow] = []
                let isComplete = visitOnScreenWindows { window in
                    if isWanted(window) { windows.append(window) }
                    return true
                }
                return isComplete ? windows : nil
            }
        }

        nonisolated func visitOnScreenWindows(_ visit: (OnScreenWindow) -> Bool) -> Bool {
            guard let queries, let onScreen = queries.onScreen else { return false }
            return session.withLock { session in
                guard let connectionId = open(&session.connectionId) else { return false }
                if session.onScreenRequest == nil {
                    session.onScreenRequest = SkyLightQueryFunctions.OnScreen.makeRequest()
                }
                guard let request = session.onScreenRequest,
                      let result = onScreen.queryRun(connectionId, request, 0)?.takeRetainedValue(),
                      let iterator = queries.windowQueryResultCopyWindows(result)?.takeRetainedValue(),
                      queries.windowIteratorGetCount(iterator) > 0
                else { return false }
                while queries.windowIteratorAdvance(iterator) {
                    guard WindowServerInfo.hasVisibleAttribute(queries.windowIteratorGetAttributes(iterator))
                    else { continue }
                    guard visit(OnScreenWindow(
                        id: queries.windowIteratorGetWindowID(iterator),
                        pid: queries.windowIteratorGetPID(iterator),
                        level: queries.windowIteratorGetLevel(iterator),
                        bounds: queries.windowIteratorGetBounds(iterator),
                        frame: onScreen.iteratorGetScreenRect(iterator)
                    )) else { break }
                }
                return true
            }
        }

        private nonisolated func open(_ connectionId: inout Int32?) -> Int32? {
            if connectionId == nil {
                let (error, created) = create()
                guard error == .success, created != 0, created != mainConnectionId else { return nil }
                connectionId = created
            }
            return connectionId
        }
    }

    private nonisolated static let windowInfoQueue = DispatchQueue(
        label: "OmniWM-WindowServerMetadata", qos: .userInteractive
    )

    private nonisolated static let windowPictureQueue = DispatchQueue(
        label: "OmniWM-WindowPictures", qos: .userInitiated
    )

    nonisolated static func performWindowInfoQuery<Result: Sendable>(
        on queue: DispatchQueue = windowInfoQueue,
        _ read: @escaping @Sendable () -> Result?
    ) async throws -> Result? {
        try Task.checkCancellation()
        let job = RunLoopJob()
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    let result = job.isCancelled ? nil : autoreleasepool(invoking: read)
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            job.cancel()
        }
        try Task.checkCancellation()
        return result
    }

    private(set) var isTransactionScopeActive = false
    private(set) var scopedTransaction: CFTypeRef?

    func withTransactionScope(_ body: () -> Void) {
        guard !isTransactionScopeActive else {
            body()
            return
        }
        isTransactionScopeActive = true
        body()
        isTransactionScopeActive = false
        guard let transaction = scopedTransaction else { return }
        scopedTransaction = nil
        commit(transaction)
    }

    private func activeScopedTransaction() -> CFTypeRef? {
        guard isTransactionScopeActive else { return nil }
        if scopedTransaction == nil {
            scopedTransaction = transactions.transactionCreate(getMainConnectionID())?.takeRetainedValue()
        }
        return scopedTransaction
    }

    @discardableResult
    func withTransaction(_ ops: (CFTypeRef) -> Void) -> Bool {
        if let transaction = activeScopedTransaction() {
            ops(transaction)
            return true
        }
        guard let transaction = transactions.transactionCreate(getMainConnectionID())?.takeRetainedValue() else {
            FallbackFiringRecorder.shared.note(.skylight, "transactionCreateNil")
            return false
        }
        ops(transaction)
        commit(transaction)
        return true
    }

    enum TransactionSubmissionResult: Equatable, Sendable {
        case submitted
        case deferred
        case unavailable
    }

    @discardableResult
    func batchMoveWindows(
        _ positions: [(windowId: UInt32, origin: CGPoint)]
    ) -> TransactionSubmissionResult {
        guard !positions.isEmpty else { return .submitted }
        if let transaction = activeScopedTransaction() {
            for position in positions {
                transactions.transactionMoveWindowWithGroup(
                    transaction,
                    position.windowId,
                    position.origin
                )
            }
            return .deferred
        }
        guard let transaction = transactions.transactionCreate(getMainConnectionID())?.takeRetainedValue() else {
            FallbackFiringRecorder.shared.note(.skylight, "transactionCreateNil")
            return .unavailable
        }
        for position in positions {
            transactions.transactionMoveWindowWithGroup(
                transaction,
                position.windowId,
                position.origin
            )
        }
        commit(transaction)
        return .submitted
    }
}
