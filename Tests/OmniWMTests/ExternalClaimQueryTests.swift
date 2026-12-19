// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation
@testable import OmniWMCtl
import OmniWMIPC
import XCTest

final class ExternalClaimQueryTests: XCTestCase {
    private func payload() -> IPCExternalClaimsQueryResult {
        IPCExternalClaimsQueryResult(
            protocolVersion: 1,
            enabled: true,
            session: "5A687D68-7F73-4702-B9C1-813B36804EF2",
            revision: 12,
            activeProducerCount: 1,
            producers: [IPCExternalClaimProducerSummary(
                id: "4E2BD994-4F81-47B0-A31A-C1E17A58B392",
                pid: 7421,
                name: "A Producer",
                generation: 12,
                displayCount: 1,
                windowCount: 1,
                reservationCount: 1
            )],
            requestedDisplays: [IPCExternalClaimDisplayEntry(id: 42, uuid: nil)],
            effectiveDisplays: [IPCExternalClaimDisplayEntry(id: 42, uuid: nil)],
            refusedMainDisplays: [],
            reservations: [IPCExternalClaimReservationEntry(
                token: "E8F22EAC-AC44-40B9-AF78-565F67174C91",
                vendorID: 21331,
                productID: 1,
                serialNumber: 32,
                name: "Producer Display"
            )],
            boundWindowClaimCount: 0,
            notYetBoundWindows: [IPCExternalClaimWindowEntry(id: 9001, ownerPID: 8123)]
        )
    }

    func testResultRoundTripsOnTheWireAndThroughTheWriter() throws {
        let result = IPCResult(externalClaims: payload())
        let response = IPCResponse.success(id: "external-claims", kind: .query, result: result)
        let line = try IPCWire.encodeResponseLine(response)
        XCTAssertEqual(try IPCWire.decodeResponse(from: line), response)

        for pretty in [false, true] {
            var reference = try IPCWire.makeEncoder(prettyPrinted: pretty).encode(response)
            reference.append(0x0A)
            XCTAssertEqual(try IPCWire.encodeResponseLine(response, prettyPrinted: pretty), reference)
        }
        let text = try XCTUnwrap(String(data: line, encoding: .utf8))
        XCTAssertTrue(text.contains("notYetBoundWindows"))
        XCTAssertFalse(text.contains("title"))
    }

    func testQueryIsRegisteredAndParsesFromTheCLI() throws {
        XCTAssertNotNil(IPCAutomationManifest.queryDescriptor(for: .externalClaims))
        let parsed = try CLIParser.parse(arguments: ["omniwmctl", "query", "external-claims"])
        XCTAssertEqual(parsed.request.payload, .query(IPCQueryRequest(name: .externalClaims)))
        XCTAssertTrue(
            CLICompletionSelector.suggestions(words: ["omniwmctl", "query", ""])
                .contains("external-claims")
        )
    }

    func testHumanOutputShowsProducerAndClaimCounts() throws {
        let response = IPCResponse.success(
            id: "external-claims",
            kind: .query,
            result: IPCResult(externalClaims: payload())
        )
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        XCTAssertTrue(text.contains("A Producer"))
        XCTAssertTrue(text.contains("7421"))
        XCTAssertTrue(text.contains("12"))
    }

    func testManagedDisplaySelectorAndExternallyClaimedFieldAreExposed() throws {
        let parsed = try CLIParser.parse(arguments: [
            "omniwmctl", "query", "displays", "--managed"
        ])
        guard case let .query(query) = parsed.request.payload else {
            return XCTFail("Expected a query request")
        }
        XCTAssertEqual(query.selectors.managed, true)
        let descriptor = try XCTUnwrap(IPCAutomationManifest.queryDescriptor(for: .displays))
        XCTAssertTrue(descriptor.selectors.contains { $0.name == .managed })
        XCTAssertTrue(descriptor.fields.contains("externally-claimed"))

        let payload = IPCDisplaysQueryResult(displays: [
            IPCDisplayQuerySnapshot(id: "display:42", externallyClaimed: true)
        ])
        let response = IPCResponse.success(
            id: "displays", kind: .query, result: IPCResult(displays: payload)
        )
        let line = try IPCWire.encodeResponseLine(response)
        XCTAssertEqual(try IPCWire.decodeResponse(from: line), response)
        XCTAssertTrue(String(decoding: line, as: UTF8.self).contains("externallyClaimed"))
    }
}
