// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMExternalClaims
import os

struct ExternalClaimPaths: Equatable, Sendable {
    let rootDirectory: URL

    init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory.standardizedFileURL
    }

    static var live: ExternalClaimPaths {
        ExternalClaimPaths(
            rootDirectory: FileManager.default.homeDirectoryForCurrentUser
                .appending(
                    path: "Library/Application Support/com.barut.OmniWM/external-claims",
                    directoryHint: .isDirectory
                )
        )
    }

    var capability: URL {
        rootDirectory.appending(path: ExternalClaimProtocol.capabilityFile)
    }

    var claimsDirectory: URL {
        rootDirectory.appending(path: ExternalClaimProtocol.claimsDirectory, directoryHint: .isDirectory)
    }

    var acknowledgementsDirectory: URL {
        rootDirectory.appending(path: ExternalClaimProtocol.acknowledgementsDirectory, directoryHint: .isDirectory)
    }

    func claim(producerID: UUID) -> URL {
        claimsDirectory.appending(path: "\(producerID.uuidString).json")
    }

    func acknowledgement(producerID: UUID) -> URL {
        acknowledgementsDirectory.appending(path: "\(producerID.uuidString).json")
    }

    var managedDirectories: [URL] {
        [
            rootDirectory,
            rootDirectory.appending(path: "v1", directoryHint: .isDirectory),
            claimsDirectory,
            acknowledgementsDirectory
        ]
    }
}

final class ExternalClaimStore: @unchecked Sendable {
    private let paths: ExternalClaimPaths
    private let lock = NSLock()
    private let logger = Logger(subsystem: "com.barut.OmniWM", category: "ExternalClaims")

    private var isSessionActive = false
    private var session: UUID?
    private var acceptedByProducer: [UUID: ExternalClaimProducerState] = [:]
    private var snapshotValue: ExternalClaimSnapshot = .empty

    init(paths: ExternalClaimPaths = .live) {
        self.paths = paths
    }

    var snapshot: ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshotValue
    }

    var currentSession: UUID? {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isSessionActive
    }

    var claimPaths: ExternalClaimPaths {
        paths
    }

    // Starts a new capability session. The caller must stop the old session first.
    func start() throws -> ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }

        if isSessionActive { return snapshotValue }
        try prepareDirectories()
        ExternalClaimFiles.removeFile(paths.capability)
        removeAcknowledgements()

        let newSession = UUID()
        session = newSession
        acceptedByProducer = [:]
        isSessionActive = true

        do {
            try writeCapability(session: newSession)
        } catch {
            isSessionActive = false
            session = nil
            throw error
        }

        _ = refreshLocked()
        return snapshotValue
    }

    // Ends the session without deleting producer files. Cached acknowledgements
    // lose authority as soon as the capability file disappears.
    @discardableResult
    func stop() -> ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }
        guard isSessionActive else { return snapshotValue }

        ExternalClaimFiles.removeFile(paths.capability)
        removeAcknowledgements()
        isSessionActive = false
        session = nil
        acceptedByProducer = [:]
        _ = replaceSnapshotIfChanged()
        return snapshotValue
    }

    @discardableResult
    func refreshNow() -> ExternalClaimSnapshot {
        lock.lock()
        defer { lock.unlock() }
        _ = refreshLocked()
        return snapshotValue
    }

    func acceptedGeneration(for producerID: UUID) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return acceptedByProducer[producerID]?.generation
    }

    func writeAcknowledgement(
        producerID: UUID,
        generation: UInt64,
        skipped: [ExternalClaimSkippedResource] = []
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isSessionActive, let session,
              let accepted = acceptedByProducer[producerID],
              accepted.generation == generation,
              accepted.identity.isCurrentProcess()
        else { return false }

        let acknowledgement = ExternalClaimAcknowledgement(
            session: session,
            producerID: producerID,
            generation: generation,
            skipped: skipped
        )
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try ExternalClaimFiles.writeAtomically(
                encoder.encode(acknowledgement),
                to: paths.acknowledgement(producerID: producerID)
            )
            return true
        } catch {
            logger.error("Could not write an external claims acknowledgement")
            return false
        }
    }

    func removeAcknowledgement(for producerID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        ExternalClaimFiles.removeFile(paths.acknowledgement(producerID: producerID))
    }

    private func prepareDirectories() throws {
        let applicationSupport = paths.rootDirectory.deletingLastPathComponent()
        if !ExternalClaimFiles.isOwnedDirectory(applicationSupport) {
            try FileManager.default.createDirectory(
                at: applicationSupport,
                withIntermediateDirectories: true
            )
        }
        try ExternalClaimFiles.ensureOwnedDirectory(paths.rootDirectory, create: true)
        try ExternalClaimFiles.ensureOwnedDirectory(
            paths.rootDirectory.appending(path: "v1", directoryHint: .isDirectory),
            create: true
        )
        try ExternalClaimFiles.ensureOwnedDirectory(paths.claimsDirectory, create: true)
        try ExternalClaimFiles.ensureOwnedDirectory(paths.acknowledgementsDirectory, create: true)
        try ExternalClaimFiles.verifyOwnedDirectoryChain(paths.managedDirectories)
    }

    private func removeAcknowledgements() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.acknowledgementsDirectory.path)) ?? []
        for name in names {
            ExternalClaimFiles.removeFile(paths.acknowledgementsDirectory.appending(path: name))
        }
    }

    private func writeCapability(session: UUID) throws {
        let capability = ExternalClaimCapability(session: session)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try ExternalClaimFiles.writeAtomically(
            encoder.encode(capability),
            to: paths.capability
        )
    }

    // Requires `lock`. Invalid files leave the last valid document in place.
    private func refreshLocked() -> Bool {
        guard isSessionActive, let session else { return false }

        var canReadDirectory = true
        do {
            try ExternalClaimFiles.verifyOwnedDirectoryChain(paths.managedDirectories)
        } catch {
            canReadDirectory = false
            logger.error("External claims directory check failed; retaining live producer state")
        }

        var presentProducerIDs: Set<UUID> = []
        if canReadDirectory {
            do {
                let names = try ExternalClaimFiles.regularFileNames(
                    in: paths.claimsDirectory,
                    suffix: ".json"
                )
                for name in names {
                    let stem = String(name.dropLast(".json".count))
                    guard let producerID = UUID(uuidString: stem) else { continue }
                    presentProducerIDs.insert(producerID)

                    let url = paths.claimsDirectory.appending(path: name)
                    do {
                        let data = try ExternalClaimFiles.readRegularFile(
                            at: url,
                            maxBytes: ExternalClaimProtocol.maxFileBytes
                        )
                        let document = try ExternalClaimDocument.decode(from: data)
                        guard document.producer.id == producerID else {
                            logger.error("External claim producer does not match its filename")
                            continue
                        }
                        guard document.session == session else { continue }
                        guard document.producer.isCurrentProcess() else {
                            acceptedByProducer.removeValue(forKey: producerID)
                            continue
                        }
                        guard let previous = acceptedByProducer[producerID] else {
                            accept(document)
                            continue
                        }
                        if ExternalClaimGeneration.accepts(
                            previous: previous.generation,
                            replacement: document.generation
                        ) {
                            accept(document)
                        }
                    } catch {
                        logger.error("Ignoring an invalid external claim file")
                    }
                }
            } catch {
                canReadDirectory = false
                logger.error("Could not list external claims; retaining live producer state")
            }
        }

        if canReadDirectory {
            for producerID in Array(acceptedByProducer.keys) {
                if !presentProducerIDs.contains(producerID) {
                    acceptedByProducer.removeValue(forKey: producerID)
                }
            }
        }
        for (producerID, state) in Array(acceptedByProducer) where !state.identity.isCurrentProcess() {
            acceptedByProducer.removeValue(forKey: producerID)
        }

        let liveProducerIDs = Set(acceptedByProducer.keys)
        if canReadDirectory {
            if let names = try? ExternalClaimFiles.regularFileNames(
                in: paths.acknowledgementsDirectory,
                suffix: ".json"
            ) {
                for name in names {
                    let stem = String(name.dropLast(".json".count))
                    if let producerID = UUID(uuidString: stem),
                       !liveProducerIDs.contains(producerID)
                    {
                        ExternalClaimFiles.removeFile(
                            paths.acknowledgementsDirectory.appending(path: name)
                        )
                    }
                }
            }
        }

        return replaceSnapshotIfChanged()
    }

    private func accept(_ document: ExternalClaimDocument) {
        acceptedByProducer[document.producer.id] = ExternalClaimProducerState(
            identity: document.producer,
            generation: document.generation,
            displayReservations: document.displayReservations,
            displays: document.displays,
            windows: document.windows,
            windowOwnerReservations: document.windowOwnerReservations
        )
    }

    // Requires `lock`.
    private func replaceSnapshotIfChanged() -> Bool {
        let next = ExternalClaimSnapshot(
            revision: snapshotValue.revision,
            producers: Array(acceptedByProducer.values)
        )
        guard next.producers != snapshotValue.producers else { return false }
        snapshotValue = ExternalClaimSnapshot(
            revision: snapshotValue.revision &+ 1,
            producers: next.producers
        )
        return true
    }
}
