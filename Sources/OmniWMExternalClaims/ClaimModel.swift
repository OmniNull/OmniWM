// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

package enum ClaimWire {
    package static let protocolName = "omniwm.external-claims"
    package static let version = 1
    package static let capabilityFile = "capability.json"
    package static let claimsDirectory = "v1/claims"
    package static let acknowledgementsDirectory = "v1/acks"
    package static let appliedState = "applied"
    package static let provisionalHoldLimit = Duration.seconds(5)
    package static let maximumFileBytes = 1 << 20
    package static let maximumDisplays = 256
    package static let maximumDisplayReservations = 256
    package static let maximumWindows = 65536
    package static let maximumProducers = 64
    package static let maximumTextBytes = 1024
}

package struct ClaimProcess: Sendable, Hashable {
    package let pid: pid_t
    package let startSeconds: UInt64
    package let startMicroseconds: UInt64

    package init(pid: pid_t, startSeconds: UInt64, startMicroseconds: UInt64) {
        self.pid = pid
        self.startSeconds = startSeconds
        self.startMicroseconds = startMicroseconds
    }

    package init?(livePID pid: pid_t) {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_status != UInt32(SZOMB)
        else { return nil }
        self.init(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }

    package var isLive: Bool {
        ClaimProcess(livePID: pid) == self
    }
}

package struct ClaimedDisplay: Sendable, Hashable {
    package let id: UInt32
    package let uuid: UUID?

    package init(id: UInt32, uuid: UUID?) {
        self.id = id
        self.uuid = uuid
    }
}

package struct ClaimedWindow: Sendable, Hashable {
    package let id: UInt32
    package let ownerPID: pid_t

    package init(id: UInt32, ownerPID: pid_t) {
        self.id = id
        self.ownerPID = ownerPID
    }
}

package struct ClaimedDisplayReservation: Sendable, Hashable {
    package let token: String
    package let vendorID: UInt32
    package let productID: UInt32
    package let serialNumber: UInt32
    package let name: String

    package init(token: String, vendorID: UInt32, productID: UInt32, serialNumber: UInt32, name: String) {
        self.token = token
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.name = name
    }
}

package struct ClaimedOwnerReservation: Sendable, Hashable {
    package let token: String
    package let ownerPID: pid_t

    package init(token: String, ownerPID: pid_t) {
        self.token = token
        self.ownerPID = ownerPID
    }
}

package struct ProducerClaims: Sendable, Equatable {
    package let producerID: UUID
    package let process: ClaimProcess
    package let name: String?
    package let generation: UInt64
    package let displayReservations: [ClaimedDisplayReservation]
    package let displays: [ClaimedDisplay]
    package let windows: [ClaimedWindow]
    package let ownerReservations: [ClaimedOwnerReservation]

    package init(
        producerID: UUID,
        process: ClaimProcess,
        name: String? = nil,
        generation: UInt64,
        displayReservations: [ClaimedDisplayReservation] = [],
        displays: [ClaimedDisplay] = [],
        windows: [ClaimedWindow] = [],
        ownerReservations: [ClaimedOwnerReservation] = []
    ) {
        self.producerID = producerID
        self.process = process
        self.name = name
        self.generation = generation
        self.displayReservations = displayReservations
        self.displays = displays
        self.windows = windows
        self.ownerReservations = ownerReservations
    }
}

package struct ClaimSnapshot: Sendable, Equatable {
    package let session: UUID
    package let revision: UInt64
    package let producers: [ProducerClaims]

    package init(session: UUID, revision: UInt64, producers: [ProducerClaims]) {
        self.session = session
        self.revision = revision
        self.producers = producers
    }
}

package struct ClaimSkip: Sendable, Hashable {
    package enum Resource: Sendable, Hashable {
        case display(id: UInt32)
        case window(id: UInt32, ownerPID: pid_t)
        case reservation(token: String)
    }

    package let resource: Resource
    package let reason: String

    package init(_ resource: Resource, reason: String) {
        self.resource = resource
        self.reason = reason
    }
}

package struct ClaimDecision: Sendable, Equatable {
    package let producerID: UUID
    package let generation: UInt64
    package let skipped: [ClaimSkip]

    package init(producerID: UUID, generation: UInt64, skipped: [ClaimSkip] = []) {
        self.producerID = producerID
        self.generation = generation
        self.skipped = skipped
    }
}

extension ClaimWire {
    package static func producerID(fileName: String) -> UUID? {
        let suffix = ".json"
        guard fileName.hasSuffix(suffix) else { return nil }
        return canonicalUUID(String(fileName.dropLast(suffix.count)))
    }

    package static func claims(from data: Data, producerID: UUID, session: UUID) -> ProducerClaims? {
        guard data.count <= maximumFileBytes,
              let wire = try? JSONDecoder().decode(WireDocument.self, from: data),
              wire.protocol == protocolName,
              wire.version == version,
              wire.session == session.uuidString,
              canonicalUUID(wire.producer.id) == producerID,
              wire.producer.pid > 0,
              wire.generation > 0
        else { return nil }
        return wire.validated(producerID: producerID)
    }

    package static func capability(session: UUID, windowOwnerReservations: Bool) throws -> Data {
        try encoder.encode(
            WireCapability(
                protocol: protocolName,
                versions: [version],
                session: session.uuidString,
                claimsDirectory: claimsDirectory,
                windowOwnerReservations: windowOwnerReservations
            )
        )
    }

    package static func acknowledgement(session: UUID, decision: ClaimDecision) throws -> Data {
        try encoder.encode(
            WireAcknowledgement(
                protocol: protocolName,
                version: version,
                session: session.uuidString,
                producerID: decision.producerID.uuidString,
                generation: decision.generation,
                state: appliedState,
                skipped: decision.skipped.map(WireAcknowledgement.Skip.init)
            )
        )
    }

    static func canonicalUUID(_ text: String) -> UUID? {
        guard let value = UUID(uuidString: text), value.uuidString == text else { return nil }
        return value
    }

    static func isBounded(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= maximumTextBytes
    }

    static func unique<Element: Hashable>(_ elements: [Element]) -> [Element] {
        guard elements.count > 1 else { return elements }
        var seen = Set<Element>(minimumCapacity: elements.count)
        return elements.filter { seen.insert($0).inserted }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

private struct WireDocument: Decodable {
    struct Producer: Decodable {
        let id: String
        let pid: Int32
        let startTime: StartTime
        let name: String?
    }

    struct StartTime: Decodable {
        let seconds: UInt64
        let microseconds: UInt64
    }

    struct Display: Decodable {
        let id: UInt32
        let uuid: String?

        var claim: ClaimedDisplay? {
            guard let uuid else { return ClaimedDisplay(id: id, uuid: nil) }
            guard let value = UUID(uuidString: uuid) else { return nil }
            return ClaimedDisplay(id: id, uuid: value)
        }
    }

    struct Window: Decodable {
        let id: UInt32
        let ownerPID: Int32

        var claim: ClaimedWindow? {
            guard id > 0, Int32(exactly: id) != nil, ownerPID > 0 else { return nil }
            return ClaimedWindow(id: id, ownerPID: ownerPID)
        }
    }

    struct DisplayReservation: Decodable {
        let token: String
        let vendorID: UInt32
        let productID: UInt32
        let serialNumber: UInt32
        let name: String

        var claim: ClaimedDisplayReservation? {
            guard ClaimWire.isBounded(token), ClaimWire.isBounded(name) else { return nil }
            return ClaimedDisplayReservation(
                token: token,
                vendorID: vendorID,
                productID: productID,
                serialNumber: serialNumber,
                name: name
            )
        }
    }

    struct OwnerReservation: Decodable {
        let token: String
        let ownerPID: Int32

        var claim: ClaimedOwnerReservation? {
            guard ClaimWire.isBounded(token), ownerPID > 0 else { return nil }
            return ClaimedOwnerReservation(token: token, ownerPID: ownerPID)
        }
    }

    let `protocol`: String
    let version: Int
    let session: String
    let producer: Producer
    let generation: UInt64
    let displayReservations: [DisplayReservation]?
    let displays: [Display]?
    let windows: [Window]?
    let windowOwnerReservations: [OwnerReservation]?

    private func reservations<Input, Entry: Equatable>(
        _ entries: [Input], claim: (Input) -> Entry?, token: (Entry) -> String
    ) -> [Entry]? {
        var result: [Entry] = []
        result.reserveCapacity(entries.count)
        var positions: [String: Int] = [:]
        if entries.count > 1 { positions.reserveCapacity(entries.count) }
        for entry in entries {
            guard let value = claim(entry) else { return nil }
            if entries.count > 1 {
                let key = token(value)
                if let index = positions[key] {
                    guard result[index] == value else { return nil }
                    continue
                }
                positions[key] = result.count
            }
            result.append(value)
        }
        return result
    }

    func validated(producerID: UUID) -> ProducerClaims? {
        let reservationEntries = displayReservations ?? []
        let displayEntries = displays ?? []
        let windowEntries = windows ?? []
        let ownerEntries = windowOwnerReservations ?? []
        guard reservationEntries.count <= ClaimWire.maximumDisplayReservations,
              displayEntries.count <= ClaimWire.maximumDisplays,
              windowEntries.count <= ClaimWire.maximumWindows,
              ownerEntries.count <= ClaimWire.maximumWindows,
              producer.name.map(ClaimWire.isBounded) ?? true
        else { return nil }
        guard let claimedReservations = reservations(reservationEntries, claim: { $0.claim }, token: { $0.token }),
              let claimedOwners = reservations(ownerEntries, claim: { $0.claim }, token: { $0.token })
        else { return nil }
        let claimedDisplays = displayEntries.compactMap(\.claim)
        let claimedWindows = windowEntries.compactMap(\.claim)
        guard claimedDisplays.count == displayEntries.count,
              claimedWindows.count == windowEntries.count
        else { return nil }
        return ProducerClaims(
            producerID: producerID,
            process: ClaimProcess(
                pid: producer.pid,
                startSeconds: producer.startTime.seconds,
                startMicroseconds: producer.startTime.microseconds
            ),
            name: producer.name,
            generation: generation,
            displayReservations: claimedReservations,
            displays: ClaimWire.unique(claimedDisplays),
            windows: ClaimWire.unique(claimedWindows),
            ownerReservations: claimedOwners
        )
    }
}

private struct WireCapability: Encodable {
    let `protocol`: String
    let versions: [Int]
    let session: String
    let claimsDirectory: String
    let windowOwnerReservations: Bool
}

private struct WireAcknowledgement: Encodable {
    struct Skip: Encodable {
        let kind: String
        let id: UInt32?
        let ownerPID: Int32?
        let token: String?
        let reason: String

        init(_ skip: ClaimSkip) {
            reason = skip.reason
            switch skip.resource {
            case let .display(id):
                kind = "display"
                self.id = id
                ownerPID = nil
                token = nil
            case let .window(id, ownerPID):
                kind = "window"
                self.id = id
                self.ownerPID = ownerPID
                token = nil
            case let .reservation(token):
                kind = "reservation"
                id = nil
                ownerPID = nil
                self.token = token
            }
        }
    }

    let `protocol`: String
    let version: Int
    let session: String
    let producerID: String
    let generation: UInt64
    let state: String
    let skipped: [Skip]
}
