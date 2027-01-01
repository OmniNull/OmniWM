// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class AccessibilityPermissionMonitor {
    static let shared = AccessibilityPermissionMonitor()

    private var task: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    static let pollInterval: Duration = .seconds(1)
    private var continuations: [UUID: AsyncStream<Bool>.Continuation] = [:]
    private var lastYielded = AccessibilityAccess.isGranted

    var isGranted: Bool {
        let granted = AccessibilityAccess.isGranted
        yield(granted)
        return granted
    }

    private init() {
        task = Task {
            let notifications = DistributedNotificationCenter.default()
                .notifications(named: Notification.Name("com.apple.accessibility.api"))
            for await _ in notifications {
                try? await Task.sleep(for: .milliseconds(250))
                yield(AccessibilityAccess.isGranted)
            }
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval, tolerance: Self.pollInterval)
                self?.yield(AccessibilityAccess.isGranted)
            }
        }
    }

    deinit {
        task?.cancel()
        pollTask?.cancel()
        let currentContinuations = Array(continuations.values)
        for continuation in currentContinuations {
            continuation.finish()
        }
    }

    func stream(initial: Bool = true) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let id = UUID()
            if initial { continuation.yield(isGranted) }
            continuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor in self?.continuations[id] = nil }
            }
        }
    }

    private func yield(_ value: Bool) {
        guard value != lastYielded else { return }
        lastYielded = value
        for continuation in continuations.values {
            continuation.yield(value)
        }
    }
}
