// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWMExternalClaims
import XCTest

final class ExternalClaimModelsTests: XCTestCase {
    private let defaultReservations = """
    [
      {
        "token": "E8F22EAC-AC44-40B9-AF78-565F67174C91",
        "vendorID": 21331,
        "productID": 1,
        "serialNumber": 32,
        "name": "Producer Display E8F22EAC"
      }
    ]
    """

    private let defaultDisplays = """
    [
      { "id": 42, "uuid": "D732D7B2-D1B1-4EAA-990B-7E059EE5F394" },
      { "id": 43 }
    ]
    """

    private func documentJSON(
        extra: String = "",
        version: Int = 1,
        protocolName: String = ExternalClaimProtocol.name,
        reservations: String? = nil,
        displays: String? = nil
    ) -> Data {
        Data(
            """
            {
              "protocol": "\(protocolName)",
              "version": \(version),
              "session": "5A687D68-7F73-4702-B9C1-813B36804EF2",
              "producer": {
                "id": "4E2BD994-4F81-47B0-A31A-C1E17A58B392",
                "pid": 7421,
                "startTime": { "seconds": 1790000000, "microseconds": 123456 },
                "name": "A Producer"
              },
              "generation": 12,
              "displayReservations": \(reservations ?? defaultReservations),
              "displays": \(displays ?? defaultDisplays),
              "windows": [{ "id": 9001, "ownerPID": 8123 }]
              \(extra)
            }
            """.utf8
        )
    }

    func testDecodesCompleteDocument() throws {
        let document = try ExternalClaimDocument.decode(from: documentJSON())
        XCTAssertEqual(document.protocolName, ExternalClaimProtocol.name)
        XCTAssertEqual(document.version, 1)
        XCTAssertEqual(document.generation, 12)
        XCTAssertEqual(document.producer.pid, 7421)
        XCTAssertEqual(document.producer.startTime.microseconds, 123_456)
        XCTAssertEqual(document.displays.count, 2)
        XCTAssertNil(document.displays[1].uuid)
        XCTAssertEqual(document.windows, [ExternalClaimWindow(id: 9001, ownerPID: 8123)])
    }

    func testIgnoresUnknownFields() throws {
        let data = documentJSON(extra: #", "future": { "enabled": true }"#)
        XCTAssertNoThrow(try ExternalClaimDocument.decode(from: data))
    }

    func testDecodesWindowOwnerReservations() throws {
        let token = UUID(uuidString: "6F1C20D4-37AE-42EF-BDDF-4E4387939DE6")!
        let data = documentJSON(
            extra: #", "windowOwnerReservations": [{"token": "6F1C20D4-37AE-42EF-BDDF-4E4387939DE6", "ownerPID": 8123}]"#
        )
        let document = try ExternalClaimDocument.decode(from: data)
        XCTAssertEqual(
            document.windowOwnerReservations,
            [ExternalClaimWindowOwnerReservation(token: token, ownerPID: 8123)]
        )
        let capability = ExternalClaimCapability(session: UUID(), windowOwnerReservations: false)
        XCTAssertFalse(try ExternalClaimCapability.decode(
            from: JSONEncoder().encode(capability)
        ).windowOwnerReservations)
    }

    func testRejectsUnknownProtocolAndVersion() {
        XCTAssertThrowsError(try ExternalClaimDocument.decode(
            from: documentJSON(protocolName: "another.protocol")
        )) { error in
            XCTAssertEqual(error as? ExternalClaimValidationError, .unsupportedProtocol("another.protocol"))
        }
        XCTAssertThrowsError(try ExternalClaimDocument.decode(from: documentJSON(version: 2))) { error in
            XCTAssertEqual(error as? ExternalClaimValidationError, .unsupportedVersion(2))
        }
    }

    func testRejectsMalformedJSON() {
        XCTAssertThrowsError(try ExternalClaimDocument.decode(from: Data("{".utf8))) { error in
            guard case .malformedDocument = error as? ExternalClaimValidationError else {
                return XCTFail("Expected a malformed document error")
            }
        }
    }

    func testCollapsesDuplicateEntries() throws {
        let display = #"{ "id": 42, "uuid": "D732D7B2-D1B1-4EAA-990B-7E059EE5F394" }"#
        let data = documentJSON(displays: "[\(display), \(display)]")
        let document = try ExternalClaimDocument.decode(from: data)
        XCTAssertEqual(document.displays.count, 1)
    }

    func testCollapsesIdenticalOwnerReservationsButRejectsConflictingValues() throws {
        let token = "6F1C20D4-37AE-42EF-BDDF-4E4387939DE6"
        let identical = #", "windowOwnerReservations": [{"token": "\#(token)", "ownerPID": 8123}, {"token": "\#(token)", "ownerPID": 8123}]"#
        let collapsed = try ExternalClaimDocument.decode(from: documentJSON(extra: identical))
        XCTAssertEqual(collapsed.windowOwnerReservations, [
            ExternalClaimWindowOwnerReservation(
                token: UUID(uuidString: token)!, ownerPID: 8123
            )
        ])

        let conflicting = #", "windowOwnerReservations": [{"token": "\#(token)", "ownerPID": 8123}, {"token": "\#(token)", "ownerPID": 8124}]"#
        XCTAssertThrowsError(try ExternalClaimDocument.decode(from: documentJSON(extra: conflicting))) {
            XCTAssertEqual(
                $0 as? ExternalClaimValidationError,
                .duplicateReservationToken(UUID(uuidString: token)!)
            )
        }
    }

    func testRejectsConflictingDuplicateReservationTokens() {
        let duplicate = """
        [
          {"token":"E8F22EAC-AC44-40B9-AF78-565F67174C91","vendorID":1,"productID":1,"serialNumber":1,"name":"A"},
          {"token":"E8F22EAC-AC44-40B9-AF78-565F67174C91","vendorID":2,"productID":1,"serialNumber":1,"name":"B"}
        ]
        """
        XCTAssertThrowsError(try ExternalClaimDocument.decode(from: documentJSON(reservations: duplicate)))
    }

    func testRejectsZeroGeneration() {
        let document = ExternalClaimDocument(
            session: UUID(),
            producer: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: 7421,
                startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
            ),
            generation: 0
        )
        XCTAssertThrowsError(try document.validated())
    }

    func testRejectsMoreDisplayReservationsThanTheLimit() {
        let reservations = (0 ... ExternalClaimProtocol.maxDisplayEntries).map { index in
            ExternalClaimDisplayReservation(
                token: UUID(),
                vendorID: 1,
                productID: 1,
                serialNumber: UInt32(index + 1),
                name: "Reservation \(index)"
            )
        }
        let document = ExternalClaimDocument(
            session: UUID(),
            producer: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: 7421,
                startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
            ),
            generation: 1,
            displayReservations: reservations
        )
        XCTAssertThrowsError(try document.validated()) { error in
            XCTAssertEqual(
                error as? ExternalClaimValidationError,
                .tooManyDisplayEntries(reservations.count)
            )
        }
    }

    func testDisplayMatchingUsesIDAndOptionalUUID() throws {
        let uuid = UUID()
        let claimed = ExternalClaimDisplay(id: 42, uuid: uuid)
        XCTAssertTrue(claimed.matches(id: 42, uuid: uuid))
        XCTAssertFalse(claimed.matches(id: 42, uuid: nil))
        XCTAssertFalse(claimed.matches(id: 42, uuid: UUID()))
        XCTAssertFalse(claimed.matches(id: 43, uuid: uuid))

        let idOnly = ExternalClaimDisplay(id: 42)
        XCTAssertFalse(idOnly.matches(id: 42, uuid: UUID()))
        XCTAssertTrue(idOnly.matches(id: 42, uuid: nil))
        XCTAssertFalse(idOnly.matches(id: 43, uuid: nil))
    }

    func testWindowMatchingIncludesOwnerPID() {
        let claim = ExternalClaimWindow(id: 9001, ownerPID: 8123)
        XCTAssertTrue(claim.matches(id: 9001, ownerPID: 8123))
        XCTAssertFalse(claim.matches(id: 9001, ownerPID: 8124))
        XCTAssertFalse(claim.matches(id: 9002, ownerPID: 8123))
    }

    func testReservationMatchingRequiresEveryField() {
        let reservation = ExternalClaimDisplayReservation(
            token: UUID(), vendorID: 1, productID: 2, serialNumber: 3, name: "Exact Name"
        )
        XCTAssertTrue(reservation.matches(vendorID: 1, productID: 2, serialNumber: 3, name: "Exact Name"))
        XCTAssertFalse(reservation.matches(vendorID: 1, productID: 2, serialNumber: 3, name: "exact name"))
        XCTAssertFalse(reservation.matches(vendorID: 9, productID: 2, serialNumber: 3, name: "Exact Name"))
    }

    func testGenerationAcceptance() {
        XCTAssertTrue(ExternalClaimGeneration.accepts(previous: nil, replacement: 1))
        XCTAssertTrue(ExternalClaimGeneration.accepts(previous: 11, replacement: 12))
        XCTAssertFalse(ExternalClaimGeneration.accepts(previous: 12, replacement: 12))
        XCTAssertFalse(ExternalClaimGeneration.accepts(previous: 12, replacement: 11))
        XCTAssertFalse(ExternalClaimGeneration.accepts(previous: nil, replacement: 0))
    }

    func testCurrentProcessIdentityIsReadableAndAlive() throws {
        let pid = getpid()
        let startTime = try XCTUnwrap(ExternalClaimStartTime.current(pid: pid))
        let producer = ExternalClaimProducerIdentity(id: UUID(), pid: pid, startTime: startTime)
        XCTAssertTrue(producer.isCurrentProcess())
        XCTAssertFalse(ExternalClaimProducerIdentity(
            id: UUID(), pid: pid, startTime: ExternalClaimStartTime(
                seconds: startTime.seconds, microseconds: startTime.microseconds + 1
            )
        ).isCurrentProcess())
        XCTAssertFalse(ExternalClaimProducerIdentity(
            id: UUID(), pid: -1, startTime: startTime
        ).isCurrentProcess())
    }

    func testAcknowledgementRequiresCurrentGeneration() {
        let session = UUID()
        let producerID = UUID()
        let ack = ExternalClaimAcknowledgement(session: session, producerID: producerID, generation: 12)
        XCTAssertTrue(ack.isCurrent(session: session, producerID: producerID, generation: 12))
        XCTAssertFalse(ack.isCurrent(session: UUID(), producerID: producerID, generation: 12))
        XCTAssertFalse(ack.isCurrent(session: session, producerID: UUID(), generation: 12))
        XCTAssertFalse(ack.isCurrent(session: session, producerID: producerID, generation: 13))
    }

    func testCapabilityRequiresSupportedVersionAndDirectory() throws {
        let capability = ExternalClaimCapability(session: UUID())
        XCTAssertTrue(capability.supportsCurrentVersion)
        XCTAssertTrue(try ExternalClaimCapability.decode(
            from: JSONEncoder().encode(capability)
        ) == capability)

        let wrong = ExternalClaimCapability(session: UUID(), versions: [2])
        XCTAssertFalse(wrong.supportsCurrentVersion)
        XCTAssertThrowsError(try ExternalClaimCapability.decode(from: JSONEncoder().encode(wrong)))
    }
}
