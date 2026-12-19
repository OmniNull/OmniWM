// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

public enum ExternalClaimProtocol {
    public static let name = "omniwm.external-claims"
    public static let version = 1
    public static let maxFileBytes = 1_048_576
    public static let maxDisplayEntries = 256
    public static let maxWindowEntries = 65_536

    public static let capabilityFile = "capability.json"
    public static let claimsDirectory = "v1/claims"
    public static let acknowledgementsDirectory = "v1/acks"
}

public struct ExternalClaimStartTime: Codable, Equatable, Hashable, Sendable {
    public let seconds: UInt64
    public let microseconds: UInt64

    public init(seconds: UInt64, microseconds: UInt64) {
        self.seconds = seconds
        self.microseconds = microseconds
    }

    public static func current(pid: pid_t) -> ExternalClaimStartTime? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.size
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size))
        guard result == Int32(size) else { return nil }
        return ExternalClaimStartTime(
            seconds: UInt64(info.pbi_start_tvsec),
            microseconds: UInt64(info.pbi_start_tvusec)
        )
    }
}

public struct ExternalClaimProducerIdentity: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let pid: pid_t
    public let startTime: ExternalClaimStartTime
    public let name: String?

    public init(id: UUID, pid: pid_t, startTime: ExternalClaimStartTime, name: String? = nil) {
        self.id = id
        self.pid = pid
        self.startTime = startTime
        self.name = name
    }

    public func isCurrentProcess() -> Bool {
        guard pid > 0, kill(pid, 0) == 0 || errno == EPERM else { return false }
        return ExternalClaimStartTime.current(pid: pid) == startTime
    }
}

public struct ExternalClaimDisplay: Codable, Equatable, Hashable, Sendable {
    public let id: UInt32
    public let uuid: UUID?

    public init(id: UInt32, uuid: UUID? = nil) {
        self.id = id
        self.uuid = uuid
    }

    public func matches(id: UInt32, uuid: UUID?) -> Bool {
        guard self.id == id else { return false }
        guard let expectedUUID = self.uuid else { return true }
        return expectedUUID == uuid
    }
}

public struct ExternalClaimWindow: Codable, Equatable, Hashable, Sendable {
    public let id: UInt32
    public let ownerPID: pid_t

    public init(id: UInt32, ownerPID: pid_t) {
        self.id = id
        self.ownerPID = ownerPID
    }

    public func matches(id: UInt32, ownerPID: pid_t) -> Bool {
        self.id == id && self.ownerPID == ownerPID
    }
}

public struct ExternalClaimDisplayReservation: Codable, Equatable, Hashable, Sendable {
    public let token: UUID
    public let vendorID: UInt32
    public let productID: UInt32
    public let serialNumber: UInt32
    public let name: String

    public init(token: UUID, vendorID: UInt32, productID: UInt32, serialNumber: UInt32, name: String) {
        self.token = token
        self.vendorID = vendorID
        self.productID = productID
        self.serialNumber = serialNumber
        self.name = name
    }

    public func matches(vendorID: UInt32, productID: UInt32, serialNumber: UInt32, name: String) -> Bool {
        self.vendorID == vendorID
            && self.productID == productID
            && self.serialNumber == serialNumber
            && self.name == name
    }
}

public enum ExternalClaimValidationError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedProtocol(String)
    case unsupportedVersion(Int)
    case malformedDocument(String)
    case tooManyDisplayEntries(Int)
    case tooManyWindowEntries(Int)
    case invalidGeneration
    case duplicateReservationToken(UUID)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedProtocol(value): "Unsupported external claims protocol: \(value)"
        case let .unsupportedVersion(value): "Unsupported external claims version: \(value)"
        case let .malformedDocument(value): "Malformed external claims document: \(value)"
        case let .tooManyDisplayEntries(value): "Too many display entries: \(value)"
        case let .tooManyWindowEntries(value): "Too many window entries: \(value)"
        case .invalidGeneration: "External claim generation must be at least one"
        case let .duplicateReservationToken(token): "Conflicting reservation token: \(token.uuidString)"
        }
    }
}

public struct ExternalClaimDocument: Codable, Equatable, Sendable {
    public let protocolName: String
    public let version: Int
    public let session: UUID
    public let producer: ExternalClaimProducerIdentity
    public let generation: UInt64
    public let displayReservations: [ExternalClaimDisplayReservation]
    public let displays: [ExternalClaimDisplay]
    public let windows: [ExternalClaimWindow]

    enum CodingKeys: String, CodingKey {
        case protocolName = "protocol"
        case version
        case session
        case producer
        case generation
        case displayReservations
        case displays
        case windows
    }

    public init(
        session: UUID,
        producer: ExternalClaimProducerIdentity,
        generation: UInt64,
        displayReservations: [ExternalClaimDisplayReservation] = [],
        displays: [ExternalClaimDisplay] = [],
        windows: [ExternalClaimWindow] = [],
        protocolName: String = ExternalClaimProtocol.name,
        version: Int = ExternalClaimProtocol.version
    ) {
        self.protocolName = protocolName
        self.version = version
        self.session = session
        self.producer = producer
        self.generation = generation
        self.displayReservations = displayReservations
        self.displays = displays
        self.windows = windows
    }

    public static func decode(from data: Data) throws -> ExternalClaimDocument {
        do {
            let document = try JSONDecoder().decode(ExternalClaimDocument.self, from: data)
            return try document.validated()
        } catch let error as ExternalClaimValidationError {
            throw error
        } catch {
            throw ExternalClaimValidationError.malformedDocument(String(describing: error))
        }
    }

    public func validated() throws -> ExternalClaimDocument {
        guard protocolName == ExternalClaimProtocol.name else {
            throw ExternalClaimValidationError.unsupportedProtocol(protocolName)
        }
        guard version == ExternalClaimProtocol.version else {
            throw ExternalClaimValidationError.unsupportedVersion(version)
        }
        guard generation >= 1 else {
            throw ExternalClaimValidationError.invalidGeneration
        }
        guard displays.count <= ExternalClaimProtocol.maxDisplayEntries else {
            throw ExternalClaimValidationError.tooManyDisplayEntries(displays.count)
        }
        guard windows.count <= ExternalClaimProtocol.maxWindowEntries else {
            throw ExternalClaimValidationError.tooManyWindowEntries(windows.count)
        }

        var reservationsByToken: [UUID: ExternalClaimDisplayReservation] = [:]
        for reservation in displayReservations {
            guard !reservation.name.isEmpty else {
                throw ExternalClaimValidationError.malformedDocument("Reservation name must not be empty")
            }
            if let existing = reservationsByToken[reservation.token], existing != reservation {
                throw ExternalClaimValidationError.duplicateReservationToken(reservation.token)
            }
            reservationsByToken[reservation.token] = reservation
        }

        return ExternalClaimDocument(
            session: session,
            producer: producer,
            generation: generation,
            displayReservations: unique(displayReservations),
            displays: unique(displays),
            windows: unique(windows),
            protocolName: protocolName,
            version: version
        )
    }

    private func unique<Value: Hashable>(_ values: [Value]) -> [Value] {
        var seen: Set<Value> = []
        return values.filter { seen.insert($0).inserted }
    }
}

public struct ExternalClaimCapability: Codable, Equatable, Sendable {
    public let protocolName: String
    public let versions: [Int]
    public let session: UUID
    public let claimsDirectory: String

    enum CodingKeys: String, CodingKey {
        case protocolName = "protocol"
        case versions
        case session
        case claimsDirectory
    }

    public init(
        session: UUID,
        versions: [Int] = [ExternalClaimProtocol.version],
        claimsDirectory: String = ExternalClaimProtocol.claimsDirectory,
        protocolName: String = ExternalClaimProtocol.name
    ) {
        self.protocolName = protocolName
        self.versions = versions
        self.session = session
        self.claimsDirectory = claimsDirectory
    }

    public var supportsCurrentVersion: Bool {
        protocolName == ExternalClaimProtocol.name
            && versions.contains(ExternalClaimProtocol.version)
            && claimsDirectory == ExternalClaimProtocol.claimsDirectory
    }

    public static func decode(from data: Data) throws -> ExternalClaimCapability {
        let capability = try JSONDecoder().decode(ExternalClaimCapability.self, from: data)
        guard capability.supportsCurrentVersion else {
            throw ExternalClaimValidationError.malformedDocument("Capability does not describe this protocol version")
        }
        return capability
    }
}

public enum ExternalClaimAcknowledgementState: String, Codable, Equatable, Sendable {
    case applied
}

public enum ExternalClaimSkippedKind: String, Codable, Equatable, Sendable {
    case display
    case window
    case reservation
}

public struct ExternalClaimSkippedResource: Codable, Equatable, Hashable, Sendable {
    public let kind: ExternalClaimSkippedKind
    public let id: UInt32?
    public let ownerPID: pid_t?
    public let token: UUID?
    public let reason: String

    public init(
        kind: ExternalClaimSkippedKind,
        id: UInt32? = nil,
        ownerPID: pid_t? = nil,
        token: UUID? = nil,
        reason: String
    ) {
        self.kind = kind
        self.id = id
        self.ownerPID = ownerPID
        self.token = token
        self.reason = reason
    }
}

public struct ExternalClaimAcknowledgement: Codable, Equatable, Sendable {
    public let protocolName: String
    public let version: Int
    public let session: UUID
    public let producerID: UUID
    public let generation: UInt64
    public let state: ExternalClaimAcknowledgementState
    public let skipped: [ExternalClaimSkippedResource]

    enum CodingKeys: String, CodingKey {
        case protocolName = "protocol"
        case version
        case session
        case producerID
        case generation
        case state
        case skipped
    }

    public init(
        session: UUID,
        producerID: UUID,
        generation: UInt64,
        state: ExternalClaimAcknowledgementState = .applied,
        skipped: [ExternalClaimSkippedResource] = [],
        protocolName: String = ExternalClaimProtocol.name,
        version: Int = ExternalClaimProtocol.version
    ) {
        self.protocolName = protocolName
        self.version = version
        self.session = session
        self.producerID = producerID
        self.generation = generation
        self.state = state
        self.skipped = skipped
    }

    public func isCurrent(session: UUID, producerID: UUID, generation: UInt64) -> Bool {
        protocolName == ExternalClaimProtocol.name
            && version == ExternalClaimProtocol.version
            && state == .applied
            && self.session == session
            && self.producerID == producerID
            && self.generation == generation
    }

    public func isSkipped(_ resource: ExternalClaimSkippedResource) -> Bool {
        skipped.contains(resource)
    }
}

public enum ExternalClaimGeneration {
    public static func accepts(previous: UInt64?, replacement: UInt64) -> Bool {
        guard replacement >= 1 else { return false }
        guard let previous else { return true }
        return replacement > previous
    }
}
