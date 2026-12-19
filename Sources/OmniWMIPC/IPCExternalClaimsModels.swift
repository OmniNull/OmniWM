// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

public struct IPCExternalClaimProducerSummary: Codable, Equatable, Sendable {
    public let id: String
    public let pid: Int32
    public let name: String?
    public let generation: UInt64
    public let displayCount: Int
    public let windowCount: Int
    public let reservationCount: Int

    public init(
        id: String,
        pid: Int32,
        name: String?,
        generation: UInt64,
        displayCount: Int,
        windowCount: Int,
        reservationCount: Int
    ) {
        self.id = id
        self.pid = pid
        self.name = name
        self.generation = generation
        self.displayCount = displayCount
        self.windowCount = windowCount
        self.reservationCount = reservationCount
    }
}

public struct IPCExternalClaimDisplayEntry: Codable, Equatable, Sendable {
    public let id: Int
    public let uuid: String?

    public init(id: Int, uuid: String?) {
        self.id = id
        self.uuid = uuid
    }
}

public struct IPCExternalClaimReservationEntry: Codable, Equatable, Sendable {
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

public struct IPCExternalClaimWindowEntry: Codable, Equatable, Sendable {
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
    public let session: String?
    public let revision: UInt64
    public let activeProducerCount: Int
    public let producers: [IPCExternalClaimProducerSummary]
    public let requestedDisplays: [IPCExternalClaimDisplayEntry]
    public let effectiveDisplays: [IPCExternalClaimDisplayEntry]
    public let refusedMainDisplays: [IPCExternalClaimDisplayEntry]
    public let reservations: [IPCExternalClaimReservationEntry]
    public let boundWindowClaimCount: Int
    public let notYetBoundWindows: [IPCExternalClaimWindowEntry]

    public init(
        protocolVersion: Int,
        enabled: Bool,
        session: String?,
        revision: UInt64,
        activeProducerCount: Int,
        producers: [IPCExternalClaimProducerSummary],
        requestedDisplays: [IPCExternalClaimDisplayEntry],
        effectiveDisplays: [IPCExternalClaimDisplayEntry],
        refusedMainDisplays: [IPCExternalClaimDisplayEntry],
        reservations: [IPCExternalClaimReservationEntry],
        boundWindowClaimCount: Int,
        notYetBoundWindows: [IPCExternalClaimWindowEntry]
    ) {
        self.protocolVersion = protocolVersion
        self.enabled = enabled
        self.session = session
        self.revision = revision
        self.activeProducerCount = activeProducerCount
        self.producers = producers
        self.requestedDisplays = requestedDisplays
        self.effectiveDisplays = effectiveDisplays
        self.refusedMainDisplays = refusedMainDisplays
        self.reservations = reservations
        self.boundWindowClaimCount = boundWindowClaimCount
        self.notYetBoundWindows = notYetBoundWindows
    }
}
