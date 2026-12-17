// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class InputTapRecovery {
    private(set) var failureCount = 0
    private(set) var lastFailure: Date?
    private(set) var retryTask: Task<Void, Never>?
    private var retry: (() -> Void)?
    private var delays: ArraySlice<Int> = []
    var sessionAllowsRetry: () -> Bool = { true }
    var ownerAllowsRetry: () -> Bool = { true }
    var onChange: () -> Void = {}
    var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    var needsAttention: Bool {
        retry != nil && retryTask == nil && delays.isEmpty
    }

    private var canRetry: Bool {
        sessionAllowsRetry() && ownerAllowsRetry()
    }

    isolated deinit {
        retryTask?.cancel()
    }

    func failed(retry: @escaping () -> Void) {
        failureCount += 1
        lastFailure = Date()
        guard self.retry == nil else {
            if needsAttention { onChange() }
            return
        }
        self.retry = retry
        delays = [1, 2, 5, 10]
        scheduleRetries()
    }

    private func scheduleRetries() {
        let sleep = sleep
        retryTask = Task { [weak self] in
            while let seconds = self?.delays.first {
                do { try await sleep(.seconds(seconds)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                guard canRetry else {
                    retryTask = nil
                    return
                }
                delays.removeFirst()
                retry?()
            }
            guard !Task.isCancelled else { return }
            self?.retryTask = nil
            self?.onChange()
        }
    }

    func retryNow() {
        guard let retry, canRetry else { return }
        retry()
        resumeIfDeferred()
    }

    func resumeIfDeferred() {
        guard retryTask == nil, !delays.isEmpty, canRetry else { return }
        scheduleRetries()
    }

    func clear() {
        guard retry != nil else { return }
        retryTask?.cancel()
        retryTask = nil
        retry = nil
        delays = []
        failureCount = 0
        lastFailure = nil
        onChange()
    }
}
