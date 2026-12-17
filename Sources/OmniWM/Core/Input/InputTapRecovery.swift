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
    private var deferredRequest = false
    var sessionAvailability: () -> Availability = { .ready }
    var ownerAllowsRetry: () -> Bool = { true }
    var onChange: () -> Void = {}
    var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    var needsAttention: Bool {
        retry != nil && delays.isEmpty && (retryTask == nil || deferredRequest)
    }

    private var nextDelay: Int? {
        deferredRequest ? 1 : delays.first
    }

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
            while let seconds = self?.nextDelay {
                do { try await sleep(.seconds(seconds)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                switch availability {
                case .suspended:
                    retryTask = nil
                    return
                case .transitioning:
                    // A live lock can precede its notification or outlast unlock. A second callback is not guaranteed.
                    checks -= 1
                    if checks == 0 {
                        delays = []
                        deferredRequest = false
                    }
                case .ready:
                    if deferredRequest {
                        deferredRequest = false
                    } else {
                        delays.removeFirst()
                    }
                    retry?()
                }
            }
            guard !Task.isCancelled else { return }
            self?.retryTask = nil
            self?.onChange()
        }
    }

    func retryNow() {
        guard let retry else { return }
        if availability == .ready {
            if deferredRequest { cancelSchedule() }
            retry()
        } else if needsAttention {
            // Keep one explicit request without replenishing automatic attempts.
            deferredRequest = true
        }
        resumeIfDeferred()
    }

    func resumeIfDeferred() {
        guard retryTask == nil, nextDelay != nil, availability != .suspended else { return }
        scheduleRetries()
    }

    private func cancelSchedule() {
        retryTask?.cancel()
        retryTask = nil
        deferredRequest = false
        delays = []
    }

    func clear() {
        guard retry != nil else { return }
        cancelSchedule()
        retry = nil
        failureCount = 0
        lastFailure = nil
        onChange()
    }
}
