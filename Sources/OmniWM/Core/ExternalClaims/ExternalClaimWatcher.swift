// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Dispatch
import Foundation
import OmniWMExternalClaims
import os

enum ExternalClaimWatcherError: Error, LocalizedError {
    case directoryUnavailable(String)

    var errorDescription: String? {
        switch self {
        case let .directoryUnavailable(path): "External claims directory is unavailable: \(path)"
        }
    }
}

/// Watches only the claims directory. All snapshot writes still happen in the
/// store; this type only schedules refreshes and reports changed revisions.
final class ExternalClaimWatcher: @unchecked Sendable {
    private let store: ExternalClaimStore
    private let queue = DispatchQueue(label: "com.barut.OmniWM.external-claims.watcher")
    private let lock = NSLock()
    private let logger = Logger(subsystem: "com.barut.OmniWM", category: "ExternalClaims")

    private var source: DispatchSourceFileSystemObject?
    private var timer: DispatchSourceTimer?
    private var callback: (@MainActor @Sendable (ExternalClaimSnapshot) -> Void)?
    private var lastReportedRevision: UInt64 = 0
    private var generation: UInt64 = 0
    private var isRunning = false

    init(store: ExternalClaimStore) {
        self.store = store
    }

    func start(onChange: @escaping @MainActor @Sendable (ExternalClaimSnapshot) -> Void) throws {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            return
        }
        generation &+= 1
        isRunning = true
        callback = onChange
        lastReportedRevision = store.snapshot.revision
        let startGeneration = generation
        lock.unlock()

        do {
            try installDirectorySource(generation: startGeneration)
        } catch {
            lock.lock()
            isRunning = false
            callback = nil
            generation &+= 1
            lock.unlock()
            throw error
        }

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            self?.refreshAndNotify(generation: startGeneration)
        }
        lock.lock()
        guard isRunning, generation == startGeneration else {
            lock.unlock()
            timer.cancel()
            return
        }
        self.timer = timer
        lock.unlock()
        timer.resume()
    }

    func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        isRunning = false
        generation &+= 1
        callback = nil
        let oldSource = source
        source = nil
        let oldTimer = timer
        timer = nil
        lock.unlock()
        oldSource?.cancel()
        oldTimer?.cancel()
    }

    private func installDirectorySource(generation expectedGeneration: UInt64) throws {
        let directory = store.claimPaths.claimsDirectory
        let descriptor = open(directory.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else {
            throw ExternalClaimWatcherError.directoryUnavailable(directory.path)
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .extend, .attrib, .link],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let flags = source.data
            self.refreshAndNotify(generation: expectedGeneration)
            if flags.contains(.delete) || flags.contains(.rename) {
                self.reinstallDirectorySource(previous: expectedGeneration)
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }

        lock.lock()
        guard isRunning, generation == expectedGeneration else {
            lock.unlock()
            source.cancel()
            return
        }
        let oldSource = self.source
        self.source = source
        lock.unlock()
        oldSource?.cancel()
        source.resume()
    }

    private func reinstallDirectorySource(previous expectedGeneration: UInt64) {
        queue.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stillCurrent = self.isRunning && self.generation == expectedGeneration
            self.lock.unlock()
            guard stillCurrent else { return }
            do {
                try self.installDirectorySource(generation: expectedGeneration)
            } catch {
                self.logger.error("Could not reinstall the external claims directory watcher")
            }
        }
    }

    private func refreshAndNotify(generation expectedGeneration: UInt64) {
        let snapshot = store.refreshNow()

        lock.lock()
        guard isRunning, generation == expectedGeneration else {
            lock.unlock()
            return
        }
        guard snapshot.revision != lastReportedRevision else {
            lock.unlock()
            return
        }
        lastReportedRevision = snapshot.revision
        let callback = callback
        lock.unlock()

        guard let callback else { return }
        Task { @MainActor in
            callback(snapshot)
        }
    }
}
