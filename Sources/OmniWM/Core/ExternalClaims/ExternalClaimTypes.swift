// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMExternalClaims

struct ExternalClaimProducerState: Equatable, Sendable {
    let identity: ExternalClaimProducerIdentity
    let generation: UInt64
    let displayReservations: [ExternalClaimDisplayReservation]
    let displays: [ExternalClaimDisplay]
    let windows: [ExternalClaimWindow]
    let windowOwnerReservations: [ExternalClaimWindowOwnerReservation]

    init(
        identity: ExternalClaimProducerIdentity,
        generation: UInt64,
        displayReservations: [ExternalClaimDisplayReservation],
        displays: [ExternalClaimDisplay],
        windows: [ExternalClaimWindow],
        windowOwnerReservations: [ExternalClaimWindowOwnerReservation] = []
    ) {
        self.identity = identity
        self.generation = generation
        self.displayReservations = displayReservations
        self.displays = displays
        self.windows = windows
        self.windowOwnerReservations = windowOwnerReservations
    }
}

struct ExternalClaimSnapshot: Equatable, Sendable {
    static let empty = ExternalClaimSnapshot(revision: 0, producers: [])

    let revision: UInt64
    let producers: [ExternalClaimProducerState]
    let displayReservations: [ExternalClaimDisplayReservation]
    let displays: [ExternalClaimDisplay]
    let windows: [ExternalClaimWindow]
    let windowOwnerReservations: [ExternalClaimWindowOwnerReservation]

    init(revision: UInt64, producers: [ExternalClaimProducerState]) {
        self.revision = revision
        self.producers = producers.sorted {
            $0.identity.id.uuidString < $1.identity.id.uuidString
        }
        displayReservations = Self.unique(
            producers.flatMap(\.displayReservations),
            sortedBy: { $0.token.uuidString < $1.token.uuidString }
        )
        displays = Self.unique(
            producers.flatMap(\.displays),
            sortedBy: {
                $0.id == $1.id
                    ? ($0.uuid?.uuidString ?? "") < ($1.uuid?.uuidString ?? "")
                    : $0.id < $1.id
            }
        )
        windows = Self.unique(
            producers.flatMap(\.windows),
            sortedBy: { $0.id == $1.id ? $0.ownerPID < $1.ownerPID : $0.id < $1.id }
        )
        windowOwnerReservations = Self.unique(
            producers.flatMap(\.windowOwnerReservations),
            sortedBy: { $0.token.uuidString < $1.token.uuidString }
        )
    }

    var activeProducerCount: Int {
        producers.count
    }

    func claims(displayID: UInt32, uuid: UUID?) -> Bool {
        displays.contains { $0.matches(id: displayID, uuid: uuid) }
    }

    func claims(windowID: UInt32, ownerPID: Int32) -> Bool {
        windows.contains { $0.matches(id: windowID, ownerPID: ownerPID) }
    }

    func reservation(
        vendorID: UInt32,
        productID: UInt32,
        serialNumber: UInt32,
        name: String
    ) -> ExternalClaimDisplayReservation? {
        displayReservations.first {
            $0.matches(
                vendorID: vendorID,
                productID: productID,
                serialNumber: serialNumber,
                name: name
            )
        }
    }

    func hasClaim(by producerID: UUID, display: ExternalClaimDisplay) -> Bool {
        producers.contains {
            $0.identity.id == producerID && $0.displays.contains(display)
        }
    }

    private static func unique<Value: Hashable>(
        _ values: [Value],
        sortedBy areInIncreasingOrder: (Value, Value) -> Bool
    ) -> [Value] {
        Array(Set(values)).sorted(by: areInIncreasingOrder)
    }
}
