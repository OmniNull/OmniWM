// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import Synchronization
import XCTest

final class CommunityGitHubBudgetTests: XCTestCase {
    private struct Reply: Sendable {
        let status: Int
        var headers: [String: String] = [:]

        func send() throws -> (Data, URLResponse) {
            let url = try XCTUnwrap(URL(string: "https://api.github.com/repos/example/styles"))
            let response = try XCTUnwrap(HTTPURLResponse(
                url: url, statusCode: status, httpVersion: nil, headerFields: headers
            ))
            return (Data(), response)
        }
    }

    private actor Requests {
        private var active: [Int: CheckedContinuation<Void, Never>] = [:]

        func work(_ id: Int, started: XCTestExpectation, reply: Reply) async throws -> (Data, URLResponse) {
            await withCheckedContinuation { continuation in
                active[id] = continuation
                started.fulfill()
            }
            return try reply.send()
        }

        func finish(_ id: Int) {
            active.removeValue(forKey: id)?.resume()
        }
    }

    private static let reference = Date(timeIntervalSince1970: 0)
    private static let failureBound: TimeInterval = 5
    private static let success = Reply(status: 200)

    @MainActor
    func testQueuedRequestsGetOneSlotOnCompletionAndCanBeCancelled() async throws {
        let limit = CommunityGitHubBudget.concurrencyLimit
        let budget = CommunityGitHubBudget()
        let requests = Requests()
        let active = expectation(description: "Each REST slot has a request")
        active.expectedFulfillmentCount = limit
        let occupants = (0 ..< limit).map { id in
            Task { try await budget.perform { try await requests.work(id, started: active, reply: Self.success) } }
        }
        await fulfillment(of: [active], timeout: Self.failureBound)

        let waiting = expectation(description: "Two requests have queued behind the active slots")
        waiting.expectedFulfillmentCount = 2
        let cancelled = Task {
            try await budget.perform(onWaiting: { waiting.fulfill() }, {
                XCTFail("The cancelled request reached the transport")
                return try Self.success.send()
            })
        }
        let started = expectation(description: "One queued request takes the released slot")
        let next = Task {
            try await budget.perform(onWaiting: { waiting.fulfill() }, {
                try await requests.work(limit, started: started, reply: Self.success)
            })
        }
        await fulfillment(of: [waiting], timeout: Self.failureBound)
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("The cancelled request succeeded")
        } catch is CancellationError {}

        await requests.finish(0)
        _ = try await occupants[0].value
        await fulfillment(of: [started], timeout: Self.failureBound)
        await requests.finish(limit)
        _ = try await next.value
        for (id, task) in occupants.enumerated().dropFirst() {
            await requests.finish(id)
            _ = try await task.value
        }
    }

    @MainActor
    func testPrimaryExhaustionDefersQueuedRequestsUntilReset() async throws {
        let date = Mutex(Self.reference)
        let delay: TimeInterval = 120
        let reset = Self.reference.addingTimeInterval(delay)
        let budget = CommunityGitHubBudget(now: { date.withLock { $0 } })
        let requests = Requests()
        let limit = CommunityGitHubBudget.concurrencyLimit
        let active = expectation(description: "All REST requests have reached the transport")
        active.expectedFulfillmentCount = limit
        let limited = Reply(status: 403, headers: [
            "X-RateLimit-Remaining": "0",
            "X-RateLimit-Reset": String(reset.timeIntervalSince1970)
        ])
        let occupants = (0 ..< limit).map { id in
            let reply = id == 0 ? limited : Self.success
            return Task { try await budget.perform { try await requests.work(id, started: active, reply: reply) } }
        }
        await fulfillment(of: [active], timeout: Self.failureBound)

        let waiting = expectation(description: "Another request has joined the queue")
        let queued = Task {
            try await budget.perform(onWaiting: { waiting.fulfill() }, {
                XCTFail("A deferred request reached the transport")
                return try Self.success.send()
            })
        }
        await fulfillment(of: [waiting], timeout: Self.failureBound)
        await requests.finish(0)
        await assertThrottled(until: reset) { _ = try await occupants[0].value }
        await assertThrottled(until: reset) { _ = try await queued.value }
        await assertBlocked(budget, until: reset)

        for (id, task) in occupants.enumerated().dropFirst() {
            await requests.finish(id)
            _ = try await task.value
        }
        date.withLock { $0 = reset }
        _ = try await budget.perform { try Self.success.send() }
    }

    @MainActor
    func testRetryAfterAppliesEvenWithQuotaRemaining() async throws {
        let delay: TimeInterval = 120
        let reset = Self.reference.addingTimeInterval(delay)
        for status in [403, 429] {
            let budget = CommunityGitHubBudget(now: { Self.reference })
            let reply = Reply(status: status, headers: [
                "X-RateLimit-Remaining": "12",
                "X-RateLimit-Reset": String(reset.addingTimeInterval(delay).timeIntervalSince1970),
                "Retry-After": String(delay)
            ])
            await assertThrottled(until: reset) {
                _ = try await budget.perform { try reply.send() }
            }
            await assertBlocked(budget, until: reset)
        }
    }

    @MainActor
    func testExhaustionWithoutAResetUsesFallbackCooldown() async throws {
        let budget = CommunityGitHubBudget(now: { Self.reference })
        let reply = Reply(status: Self.success.status, headers: ["X-RateLimit-Remaining": "0"])
        _ = try await budget.perform { try reply.send() }
        let until = Self.reference.addingTimeInterval(CommunityGitHubBudget.retryWithoutDeadline)
        await assertBlocked(budget, until: until)
    }

    @MainActor
    func testExhaustingLastRequestReturnsItAndLeavesRawDownloadsAvailable() async throws {
        let budget = CommunityGitHubBudget(now: { Self.reference })
        let fixture = try ShellGitHubStyleBrowseFixture()
        let browse = try await ShellGitHubStyleSource.browse(fixture.address, session: fixture.session)
        let source = browse.source.withBudget(budget)
        let reset = Self.reference.addingTimeInterval(CommunityGitHubBudget.retryWithoutDeadline)
        let reply = Reply(status: Self.success.status, headers: [
            "X-RateLimit-Remaining": "0",
            "X-RateLimit-Reset": String(reset.timeIntervalSince1970)
        ])
        _ = try await budget.perform { try reply.send() }
        let requestCount = fixture.requests.count

        let listings = try await source.styles()
        XCTAssertEqual(listings.map(\.name), browse.listings.map(\.name))
        let manifest = "\(fixture.raw)/\(ShellStyleManifest.fileName)"
        XCTAssertEqual(Array(fixture.requests.dropFirst(requestCount)), [manifest])
        let listing = try XCTUnwrap(listings.first)
        let payload = try await source.payload(for: listing)
        XCTAssertEqual(payload.files, fixture.files.sorted { $0.path < $1.path })
        XCTAssertFalse(fixture.requests.dropFirst(requestCount).contains { $0.hasPrefix(fixture.api) })
        let unpinned = ShellGitHubStyleSource(
            owner: fixture.owner, repository: fixture.repository, ref: fixture.commit, session: fixture.session
        ).withBudget(budget)
        await assertThrottled(until: reset) { _ = try await unpinned.payload(for: listing) }
    }

    @MainActor
    private func assertBlocked(_ budget: CommunityGitHubBudget, until: Date) async {
        await assertThrottled(until: until) {
            _ = try await budget.perform {
                XCTFail("A blocked request reached the transport")
                return try Self.success.send()
            }
        }
    }

    @MainActor
    private func assertThrottled(until: Date, _ attempt: () async throws -> Void) async {
        do {
            try await attempt()
            XCTFail("Expected a deferred request")
        } catch let error as CommunityGitHubBudget.Throttled {
            XCTAssertEqual(error.until, until)
        } catch {
            XCTFail("Expected a deferred request, received \(error)")
        }
    }
}
