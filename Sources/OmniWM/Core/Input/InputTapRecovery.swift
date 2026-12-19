// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class InputTapRecovery {
    enum Availability {
        case ready
        case suspended
        case transitioning
    }

    private static let backoff = [1, 2, 5, 10]
    private(set) var failureCount = 0
    private(set) var lastFailure: Date?
    private(set) var retryTask: Task<Void, Never>?
    private var retry: (() -> Void)?
    private var delays: ArraySlice<Int> = []
    private(set) var needsAttention = false
    var sessionAvailability: () -> Availability = { .ready }
    var ownerAllowsRetry: () -> Bool = { true }
    var onChange: () -> Void = {}
    var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    private var availability: Availability {
        ownerAllowsRetry() ? sessionAvailability() : .suspended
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
        delays = Self.backoff[...]
        scheduleRetries()
    }

    private func scheduleRetries() {
        let sleep = sleep
        retryTask = Task { [weak self] in
            var checks = Self.backoff.count
            while let seconds = self?.delays.first {
                do { try await sleep(.seconds(seconds)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                switch availability {
                case .suspended:
                    retryTask = nil
                    return
                case .transitioning:
                    checks -= 1
                    if checks == 0 { delays = [] }
                case .ready:
                    delays.removeFirst()
                    needsAttention = false
                    retry?()
                }
            }
            guard !Task.isCancelled else { return }
            self?.retryTask = nil
            self?.needsAttention = true
            self?.onChange()
        }
    }

    func retryNow() {
        guard let retry else { return }
        if availability == .ready {
            if needsAttention { cancelSchedule() }
            retry()
        } else if needsAttention {
            delays = Self.backoff.prefix(1)
        }
        resumeIfDeferred()
    }

    func resumeIfDeferred() {
        guard retryTask == nil, !delays.isEmpty, availability != .suspended else { return }
        scheduleRetries()
    }

    private func cancelSchedule() {
        retryTask?.cancel()
        retryTask = nil
        delays = []
    }

    func clear() {
        guard retry != nil else { return }
        cancelSchedule()
        retry = nil
        needsAttention = false
        failureCount = 0
        lastFailure = nil
        onChange()
    }
}
