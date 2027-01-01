// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

public struct IPCExternalClaimsProducer: Codable, Equatable, Sendable {
    public let id: String
    public let name: String?
    public let pid: Int32
    public let generation: UInt64
    public let displays: Int
    public let displayReservations: Int
    public let windows: Int
    public let ownerReservations: Int

    public init(
        id: String,
        name: String?,
        pid: Int32,
        generation: UInt64,
        displays: Int,
        displayReservations: Int,
        windows: Int,
        ownerReservations: Int
    ) {
        self.id = id
        self.name = name
        self.pid = pid
        self.generation = generation
        self.displays = displays
        self.displayReservations = displayReservations
        self.windows = windows
        self.ownerReservations = ownerReservations
    }
}

public struct IPCExternalClaimsDisplay: Codable, Equatable, Sendable {
    public let id: Int
    public let uuid: String?

    public init(id: Int, uuid: String?) {
        self.id = id
        self.uuid = uuid
    }
}

public struct IPCExternalClaimsReservation: Codable, Equatable, Sendable {
    public let token: String
    public let vendorID: Int
    public let productID: Int
    public let serialNumber: Int
    public let name: String

    public init(token: String, vendorID: Int, productID: Int, serialNumber: Int, name: String) {
        self.token = token
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.name = name
    }
}

public struct IPCExternalClaimsWindow: Codable, Equatable, Sendable {
    public let id: Int
    public let ownerPID: Int32

    public init(id: Int, ownerPID: Int32) {
        self.id = id
        self.ownerPID = ownerPID
    }
}

public struct IPCExternalClaimsQueryResult: Codable, Equatable, Sendable {
    public let protocolVersion: Int
    public let enabled: Bool
    public let active: Bool
    public let status: String?
    public let session: String?
    public let revision: UInt64
    public let claimedDisplays: Int
    public let heldWindows: Int
    public let boundWindowClaimCount: Int
    public let activeProducerCount: Int
    public let producers: [IPCExternalClaimsProducer]
    public let requestedDisplays: [IPCExternalClaimsDisplay]
    public let effectiveDisplays: [IPCExternalClaimsDisplay]
    public let refusedMainDisplays: [IPCExternalClaimsDisplay]
    public let reservations: [IPCExternalClaimsReservation]
    public let notYetBoundWindows: [IPCExternalClaimsWindow]

    public init(
        protocolVersion: Int,
        enabled: Bool,
        active: Bool,
        status: String?,
        session: String?,
        revision: UInt64,
        claimedDisplays: Int,
        heldWindows: Int,
        boundWindowClaimCount: Int,
        producers: [IPCExternalClaimsProducer],
        requestedDisplays: [IPCExternalClaimsDisplay],
        effectiveDisplays: [IPCExternalClaimsDisplay],
        refusedMainDisplays: [IPCExternalClaimsDisplay],
        reservations: [IPCExternalClaimsReservation],
        notYetBoundWindows: [IPCExternalClaimsWindow]
    ) {
        self.protocolVersion = protocolVersion
        self.enabled = enabled
        self.active = active
        self.status = status
        self.session = session
        self.revision = revision
        self.claimedDisplays = claimedDisplays
        self.heldWindows = heldWindows
        self.boundWindowClaimCount = boundWindowClaimCount
        activeProducerCount = producers.count
        self.producers = producers
        self.requestedDisplays = requestedDisplays
        self.effectiveDisplays = effectiveDisplays
        self.refusedMainDisplays = refusedMainDisplays
        self.reservations = reservations
        self.notYetBoundWindows = notYetBoundWindows
    }
}
