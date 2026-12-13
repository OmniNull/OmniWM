// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMIPC
import XCTest

@MainActor
extension XCTestCase {
    func nextEvent(
        in stream: AsyncStream<IPCEventEnvelope>,
        matching matches: @escaping @MainActor (IPCEventEnvelope) throws -> Bool = { _ in true }
    ) async throws -> IPCEventEnvelope {
        let received = expectation(description: "IPC envelope received")
        var delivered: Result<IPCEventEnvelope, any Error>?
        let consumer = Task { @MainActor in
            defer { received.fulfill() }
            do {
                for await event in stream {
                    guard try matches(event) else { continue }
                    delivered = .success(event)
                    return
                }
            } catch {
                delivered = .failure(error)
            }
        }
        defer { consumer.cancel() }
        await fulfillment(of: [received], timeout: failureBound)
        return try XCTUnwrap(delivered, "Expected a matching IPC envelope before the deadline").get()
    }
}
