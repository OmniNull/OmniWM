// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMExternalClaims

struct ExternalClaimRawDisplay: Equatable, Hashable, Sendable {
    let id: UInt32
    let uuid: UUID?
    let vendorID: UInt32
    let productID: UInt32
    let serialNumber: UInt32
    let name: String
    let isMain: Bool

    init(
        id: UInt32,
        uuid: UUID?,
        vendorID: UInt32 = 0,
        productID: UInt32 = 0,
        serialNumber: UInt32 = 0,
        name: String = "",
        isMain: Bool = false
    ) {
        self.id = id
        self.uuid = uuid
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.name = name
        self.isMain = isMain
    }

    init(monitor: Monitor) {
        self.init(
            id: monitor.displayId,
            uuid: monitor.displayUUID.flatMap(UUID.init(uuidString:)),
            vendorID: monitor.vendorID,
            productID: monitor.productID,
            serialNumber: monitor.serialNumber,
            name: monitor.name,
            isMain: monitor.isMain
        )
    }

    func matches(_ reservation: ExternalClaimDisplayReservation) -> Bool {
        reservation.matches(
            vendorID: vendorID,
            productID: productID,
            serialNumber: serialNumber,
            name: name
        )
    }
}

struct ExternalClaimDisplayResolution: Equatable, Sendable {
    let boundDisplays: [ExternalClaimDisplay]
    let unresolvedReservations: [UUID: String]
}

/// Resolves fresh display reservations against raw display observations.
/// A token binds at most one newly appearing display for the capability session.
struct ExternalClaimDisplayResolver: Sendable {
    private struct BoundDisplay: Equatable, Sendable {
        let id: UInt32
        let uuid: UUID?
    }

    private var session: UUID?
    private var seenDisplayIDs: Set<UInt32> = []
    private var bindings: [UUID: BoundDisplay] = [:]
    private var pendingTokens: Set<UUID> = []
    private var alreadyPresentTokens: Set<UUID> = []
    private var ambiguousTokens: Set<UUID> = []
    private var hasSampledDisplayInventory = false

    mutating func reset(session: UUID?) {
        self.session = session
        seenDisplayIDs = []
        bindings = [:]
        pendingTokens = []
        alreadyPresentTokens = []
        ambiguousTokens = []
        hasSampledDisplayInventory = false
    }

    mutating func update(
        snapshot: ExternalClaimSnapshot,
        rawDisplays: [ExternalClaimRawDisplay],
        session: UUID?
    ) -> ExternalClaimDisplayResolution {
        guard let session else {
            reset(session: nil)
            return ExternalClaimDisplayResolution(boundDisplays: [], unresolvedReservations: [:])
        }
        if self.session != session {
            reset(session: session)
        }

        let reservationsByToken = Dictionary(
            snapshot.displayReservations.map { ($0.token, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let liveTokens = Set(reservationsByToken.keys)
        bindings = bindings.filter { liveTokens.contains($0.key) }
        pendingTokens.formIntersection(liveTokens)
        alreadyPresentTokens.formIntersection(liveTokens)
        ambiguousTokens.formIntersection(liveTokens)

        let newlyAppearing = hasSampledDisplayInventory
            ? rawDisplays.filter { !seenDisplayIDs.contains($0.id) }
            : []
        let boundDisplayIDs = Set(bindings.values.map(\.id))
        var unresolved: [UUID: String] = Dictionary(
            uniqueKeysWithValues: alreadyPresentTokens.map { ($0, "alreadyPresent") }
                + ambiguousTokens.map { ($0, "ambiguousDisplayReservation") }
        )

        for token in liveTokens
            where bindings[token] == nil
            && !pendingTokens.contains(token)
            && !alreadyPresentTokens.contains(token)
            && !ambiguousTokens.contains(token)
        {
            guard let reservation = reservationsByToken[token] else { continue }
            if rawDisplays.contains(where: { $0.matches(reservation) }) {
                alreadyPresentTokens.insert(token)
                unresolved[token] = "alreadyPresent"
            } else {
                pendingTokens.insert(token)
            }
        }

        let unboundNewDisplays = newlyAppearing.filter { !boundDisplayIDs.contains($0.id) }
        var candidatesByToken: [UUID: [ExternalClaimRawDisplay]] = [:]
        var candidateTokensByDisplay: [UInt32: [UUID]] = [:]

        for token in pendingTokens {
            guard let reservation = reservationsByToken[token] else { continue }
            let candidates = unboundNewDisplays.filter { $0.matches(reservation) }
            candidatesByToken[token] = candidates
            for display in candidates {
                candidateTokensByDisplay[display.id, default: []].append(token)
            }
        }

        let consideringTokens = pendingTokens
        for token in consideringTokens {
            guard let candidatesByToken = candidatesByToken[token] else { continue }
            if candidatesByToken.count > 1 {
                unresolved[token] = "ambiguousDisplayReservation"
                ambiguousTokens.insert(token)
                pendingTokens.remove(token)
                continue
            }
            guard let candidate = candidatesByToken.first else { continue }
            guard candidateTokensByDisplay[candidate.id]?.count == 1 else {
                unresolved[token] = "ambiguousDisplayReservation"
                ambiguousTokens.insert(token)
                pendingTokens.remove(token)
                continue
            }
            bindings[token] = BoundDisplay(id: candidate.id, uuid: candidate.uuid)
            pendingTokens.remove(token)
        }

        let mainDisplayID = rawDisplays.first(where: \.isMain)?.id
        var boundDisplays: [ExternalClaimDisplay] = []
        for (token, binding) in bindings {
            guard let raw = rawDisplays.first(where: {
                $0.id == binding.id && $0.uuid == binding.uuid
            }) else { continue }
            if raw.id == mainDisplayID {
                unresolved[token] = "mainDisplay"
                continue
            }
            boundDisplays.append(ExternalClaimDisplay(id: raw.id, uuid: raw.uuid))
        }

        seenDisplayIDs.formUnion(rawDisplays.map(\.id))
        hasSampledDisplayInventory = true
        return ExternalClaimDisplayResolution(
            boundDisplays: boundDisplays.sorted {
                $0.id == $1.id
                    ? ($0.uuid?.uuidString ?? "") < ($1.uuid?.uuidString ?? "")
                    : $0.id < $1.id
            },
            unresolvedReservations: unresolved
        )
    }
}
