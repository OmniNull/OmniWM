// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMExternalClaims
import XCTest

final class ExternalClaimDisplayResolverTests: XCTestCase {
    private func snapshot(_ reservations: [ExternalClaimDisplayReservation]) -> ExternalClaimSnapshot {
        let producer = ExternalClaimProducerState(
            identity: ExternalClaimProducerIdentity(
                id: UUID(),
                pid: getpid(),
                startTime: ExternalClaimStartTime(seconds: 1, microseconds: 2)
            ),
            generation: 1,
            displayReservations: reservations,
            displays: [],
            windows: []
        )
        return ExternalClaimSnapshot(revision: 1, producers: [producer])
    }

    private func reservation(
        token: UUID = UUID(),
        vendorID: UInt32 = 10,
        productID: UInt32 = 20,
        serialNumber: UInt32 = 30,
        name: String = "Display A"
    ) -> ExternalClaimDisplayReservation {
        ExternalClaimDisplayReservation(
            token: token, vendorID: vendorID, productID: productID,
            serialNumber: serialNumber, name: name
        )
    }

    private func display(
        id: UInt32,
        uuid: UUID = UUID(),
        vendorID: UInt32 = 10,
        productID: UInt32 = 20,
        serialNumber: UInt32 = 30,
        name: String = "Display A",
        isMain: Bool = false
    ) -> ExternalClaimRawDisplay {
        ExternalClaimRawDisplay(
            id: id, uuid: uuid, vendorID: vendorID, productID: productID,
            serialNumber: serialNumber, name: name, isMain: isMain
        )
    }

    func testReservationBindsOnlyWhenOneNewDisplayMatches() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let claim = reservation()
        _ = resolver.update(snapshot: .empty, rawDisplays: [], session: session)
        let pending = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [],
            session: session
        )
        XCTAssertTrue(pending.boundDisplays.isEmpty)
        XCTAssertTrue(pending.unresolvedReservations.isEmpty)

        let newDisplay = display(id: 42)
        let bound = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [newDisplay],
            session: session
        )
        XCTAssertEqual(bound.boundDisplays, [ExternalClaimDisplay(id: 42, uuid: newDisplay.uuid)])
    }

    func testBoundTokenSurvivesLaterMatchingDisplays() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let claim = reservation()
        let first = display(id: 42)
        let second = display(id: 43)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [], session: session)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [first], session: session)
        let after = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [first, second],
            session: session
        )
        XCTAssertEqual(after.boundDisplays.count, 1)
        XCTAssertEqual(after.boundDisplays[0].id, 42)
        XCTAssertEqual(after.boundDisplays[0].uuid, first.uuid)
    }

    func testTwoDistinctNamesBindTheirOwnDisplays() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let firstClaim = reservation(name: "Producer One")
        let secondClaim = reservation(name: "Producer Two")
        let first = display(id: 42, name: "Producer One")
        let second = display(id: 43, name: "Producer Two")
        _ = resolver.update(snapshot: snapshot([firstClaim, secondClaim]), rawDisplays: [], session: session)
        let result = resolver.update(
            snapshot: snapshot([firstClaim, secondClaim]),
            rawDisplays: [first, second],
            session: session
        )
        XCTAssertEqual(Set(result.boundDisplays.map(\.id)), [42, 43])
        XCTAssertTrue(result.unresolvedReservations.isEmpty)
    }

    func testSharedMatchesMakeBothTokensAmbiguous() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let firstClaim = reservation(token: UUID())
        let secondClaim = reservation(token: UUID())
        let first = display(id: 42)
        let second = display(id: 43)
        _ = resolver.update(snapshot: snapshot([firstClaim, secondClaim]), rawDisplays: [], session: session)
        let result = resolver.update(
            snapshot: snapshot([firstClaim, secondClaim]),
            rawDisplays: [first, second],
            session: session
        )
        XCTAssertTrue(result.boundDisplays.isEmpty)
        XCTAssertEqual(result.unresolvedReservations[firstClaim.token], "ambiguousDisplayReservation")
        XCTAssertEqual(result.unresolvedReservations[secondClaim.token], "ambiguousDisplayReservation")
    }

    func testOneDisplayMatchingTwoTokensIsAmbiguous() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let firstClaim = reservation()
        let secondClaim = reservation()
        _ = resolver.update(snapshot: snapshot([firstClaim, secondClaim]), rawDisplays: [], session: session)
        let result = resolver.update(
            snapshot: snapshot([firstClaim, secondClaim]),
            rawDisplays: [display(id: 42)],
            session: session
        )
        XCTAssertTrue(result.boundDisplays.isEmpty)
        XCTAssertEqual(result.unresolvedReservations.count, 2)
    }

    func testAlreadyPresentMatchIsRefused() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let existing = display(id: 42)
        _ = resolver.update(snapshot: .empty, rawDisplays: [existing], session: session)
        let claim = reservation()
        let result = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [existing],
            session: session
        )
        XCTAssertTrue(result.boundDisplays.isEmpty)
        XCTAssertEqual(result.unresolvedReservations[claim.token], "alreadyPresent")
    }

    func testMainDisplayIsNeverEffectivelyClaimed() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let claim = reservation()
        let ordinary = display(id: 42)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [], session: session)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [ordinary], session: session)

        let mainDisplay = display(id: 42, uuid: ordinary.uuid!, isMain: true)
        let asMain = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [mainDisplay],
            session: session
        )
        XCTAssertTrue(asMain.boundDisplays.isEmpty)
        XCTAssertEqual(asMain.unresolvedReservations[claim.token], "mainDisplay")

        let afterMainChange = resolver.update(
            snapshot: snapshot([claim]),
            rawDisplays: [ordinary],
            session: session
        )
        XCTAssertEqual(afterMainChange.boundDisplays, [ExternalClaimDisplay(id: 42, uuid: ordinary.uuid)])
    }

    func testRemovingReservationReleasesTheBinding() {
        var resolver = ExternalClaimDisplayResolver()
        let session = UUID()
        let claim = reservation()
        let initial = display(id: 42)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [], session: session)
        _ = resolver.update(snapshot: snapshot([claim]), rawDisplays: [initial], session: session)
        let released = resolver.update(snapshot: .empty, rawDisplays: [initial], session: session)
        XCTAssertTrue(released.boundDisplays.isEmpty)

        let refusedReuse = resolver.update(
            snapshot: snapshot([reservation()]),
            rawDisplays: [initial, display(id: 43)],
            session: session
        )
        XCTAssertTrue(refusedReuse.boundDisplays.isEmpty)
    }
}
