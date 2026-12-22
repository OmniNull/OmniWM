// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

actor CommunityGitHubBudget {
    struct Throttled: Equatable, LocalizedError {
        let until: Date

        var errorDescription: String? {
            "GitHub is limiting requests until \(until.formatted())."
        }
    }

    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    static let concurrencyLimit = 4
    static let retryWithoutDeadline: TimeInterval = 60

    private let now: @Sendable () -> Date
    private var active = 0
    private var waiters: [Waiter] = []
    private var blockedUntil: Date?

    init(now: @escaping @Sendable () -> Date = Date.init) {
        self.now = now
    }

    func perform(
        onWaiting: (@Sendable () -> Void)? = nil,
        _ request: @Sendable () async throws -> (Data, URLResponse)
    ) async throws -> (Data, URLResponse) {
        try await acquire(onWaiting: onWaiting)
        defer { release() }
        try Task.checkCancellation()
        if let throttle = currentThrottle() { throw throttle }
        let result = try await request()
        if let response = result.1 as? HTTPURLResponse { try record(response) }
        return result
    }

    private func acquire(onWaiting: (@Sendable () -> Void)?) async throws {
        try Task.checkCancellation()
        if let throttle = currentThrottle() { throw throttle }
        if active < Self.concurrencyLimit {
            active += 1
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                    onWaiting?()
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func release() {
        if waiters.isEmpty {
            active -= 1
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    private func currentThrottle() -> Throttled? {
        guard let blockedUntil, blockedUntil > now() else { return nil }
        return Throttled(until: blockedUntil)
    }

    private func record(_ response: HTTPURLResponse) throws {
        guard let limit = Self.rateLimit(response, receivedAt: now()) else { return }
        block(until: limit.until)
        if limit.limited, let blockedUntil { throw Throttled(until: blockedUntil) }
    }

    static func rateLimit(_ response: HTTPURLResponse, receivedAt: Date) -> (until: Date, limited: Bool)? {
        let exhausted = response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
        let retry = response.value(forHTTPHeaderField: "Retry-After")
        let limited = response.statusCode == 429 || response.statusCode == 403 && (exhausted || retry != nil)
        guard limited || exhausted else { return nil }
        let reset = exhausted ? Self.resetDate(response.value(forHTTPHeaderField: "X-RateLimit-Reset")) : nil
        let retryAt = limited ? retry.flatMap { Self.retryDate($0, after: receivedAt) } : nil
        let until = max(reset ?? receivedAt, retryAt ?? receivedAt)
        return (until > receivedAt ? until : receivedAt.addingTimeInterval(retryWithoutDeadline), limited)
    }

    private func block(until: Date) {
        let deadline = max(blockedUntil ?? until, until)
        blockedUntil = deadline
        let throttle = Throttled(until: deadline)
        for waiter in waiters { waiter.continuation.resume(throwing: throttle) }
        waiters.removeAll(keepingCapacity: true)
    }

    private static func resetDate(_ value: String?) -> Date? {
        guard let value, let epoch = TimeInterval(value), epoch.isFinite, epoch >= 0 else { return nil }
        return Date(timeIntervalSince1970: epoch)
    }

    private static func retryDate(_ value: String, after now: Date) -> Date? {
        if let seconds = TimeInterval(value), seconds.isFinite, seconds >= 0 {
            return now.addingTimeInterval(seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }
}
