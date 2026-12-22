// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Dispatch
import Foundation

package enum ClaimSessionError: Error, Equatable, Sendable {
    case providerActive
}

package actor ClaimSession {
    package nonisolated let id: UUID
    private let paths: ClaimPaths
    private let queue = DispatchQueue(label: "com.barut.OmniWM.external-claims", qos: .utility)
    private let wake: AsyncStream<Void>.Continuation
    private let publication: AsyncStream<ClaimSnapshot>.Continuation
    private var lease: ClaimDescriptor?
    private var directorySource: (any DispatchSourceFileSystemObject)?
    private var exitSources: [UUID: any DispatchSourceProcess] = [:]
    private var producers: [UUID: ProducerClaims] = [:]
    private var stamps: [UUID: ClaimFileStamp] = [:]
    private var acknowledgements: [UUID: Data] = [:]
    private var tasks: [Task<Void, Never>] = []
    private var revision: UInt64 = 0
    private var isClosed = false

    private init(
        paths: ClaimPaths,
        wake: AsyncStream<Void>.Continuation,
        publication: AsyncStream<ClaimSnapshot>.Continuation
    ) {
        id = UUID()
        self.paths = paths
        self.wake = wake
        self.publication = publication
    }

    package static func open(
        root: URL,
        onChange: @escaping @MainActor @Sendable (ClaimSnapshot) -> Void
    ) async throws -> ClaimSession {
        let (wakeups, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let (snapshots, publication) = AsyncStream.makeStream(
            of: ClaimSnapshot.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let session = ClaimSession(paths: ClaimPaths(root: root), wake: wake, publication: publication)
        do {
            try await session.activate()
        } catch {
            wake.finish()
            publication.finish()
            throw error
        }
        let events = Task { [weak session] in
            for await _ in wakeups {
                await session?.reconcile()
            }
        }
        let delivery = Task { @MainActor in
            for await snapshot in snapshots {
                onChange(snapshot)
            }
        }
        await session.adopt([events, delivery])
        return session
    }

    package static func removeStaleAdvertisement(root: URL) -> ClaimStaleCleanup {
        ClaimFile.discardStaleCapability(ClaimPaths(root: root))
    }

    package func advertise(windowOwnerReservations: Bool) throws {
        guard !isClosed else { return }
        let data = try ClaimWire.capability(session: id, windowOwnerReservations: windowOwnerReservations)
        try ClaimFile.store(data, directory: paths.root, name: ClaimWire.capabilityFile)
    }

    @discardableResult
    package func reconcile() -> ClaimSnapshot {
        guard !isClosed else { return snapshot }
        let next = revision + 1
        var changed = false
        let present = scan(changed: &changed)
        for producerID in Array(producers.keys) {
            guard let accepted = producers[producerID] else { continue }
            if present.contains(producerID), accepted.process.isLive { continue }
            withdraw(producerID)
            changed = true
        }
        stamps = stamps.filter { present.contains($0.key) }
        if changed {
            revision = next
            publication.yield(snapshot)
        }
        return snapshot
    }

    @discardableResult
    package func acknowledge(_ decisions: [ClaimDecision], revision basis: UInt64) -> [UUID] {
        guard !isClosed, basis == revision else { return [] }
        var published: [UUID] = []
        for decision in decisions {
            guard let accepted = producers[decision.producerID],
                  accepted.generation == decision.generation, accepted.process.isLive,
                  let data = try? ClaimWire.acknowledgement(session: id, decision: decision)
            else { continue }
            if acknowledgements[decision.producerID] != data {
                let name = decision.producerID.uuidString + ".json"
                guard (try? ClaimFile.store(data, directory: paths.acknowledgements, name: name)) != nil else {
                    continue
                }
                acknowledgements[decision.producerID] = data
            }
            published.append(decision.producerID)
        }
        return published
    }

    package func close() async {
        guard !isClosed else { return }
        isClosed = true
        ClaimFile.discard(paths.capability)
        ClaimFile.discardOwnedFiles(in: paths.acknowledgements)
        directorySource?.cancel()
        directorySource = nil
        for source in exitSources.values {
            source.cancel()
        }
        exitSources = [:]
        producers = [:]
        stamps = [:]
        acknowledgements = [:]
        wake.finish()
        publication.finish()
        lease = nil
        let pending = tasks
        tasks = []
        for task in pending {
            await task.value
        }
    }

    private var snapshot: ClaimSnapshot {
        ClaimSnapshot(
            session: id,
            revision: revision,
            producers: producers.values.sorted { $0.producerID.uuidString < $1.producerID.uuidString }
        )
    }

    private func activate() throws {
        do {
            lease = try ClaimFile.prepare(paths)
        } catch let error as ClaimFileError where error.code == EWOULDBLOCK {
            throw ClaimSessionError.providerActive
        }
        ClaimFile.discard(paths.capability)
        ClaimFile.discardOwnedFiles(in: paths.acknowledgements)
        directorySource = try Self.makeDirectorySource(path: paths.claims, queue: queue, wake: wake)
    }

    private func adopt(_ adopted: [Task<Void, Never>]) {
        tasks = adopted
    }

    private func scan(changed: inout Bool) -> Set<UUID> {
        var present = Set<UUID>()
        for name in ClaimFile.names(in: paths.claims) {
            guard let producerID = ClaimWire.producerID(fileName: name) else { continue }
            let path = paths.claims + "/" + name
            guard let stamp = ClaimFile.stamp(path) else { continue }
            present.insert(producerID)
            guard stamps[producerID] != stamp else { continue }
            stamps[producerID] = stamp
            guard let data = ClaimFile.load(path),
                  let claims = ClaimWire.claims(from: data, producerID: producerID, session: id),
                  accept(claims)
            else { continue }
            changed = true
        }
        return present
    }

    private func accept(_ claims: ProducerClaims) -> Bool {
        let producerID = claims.producerID
        if let current = producers[producerID] {
            guard current.process == claims.process, claims.generation > current.generation else {
                return false
            }
        } else {
            guard producers.count < ClaimWire.maximumProducers, claims.process.isLive else { return false }
            exitSources[producerID] = Self.makeExitSource(pid: claims.process.pid, queue: queue, wake: wake)
            guard claims.process.isLive else {
                exitSources.removeValue(forKey: producerID)?.cancel()
                return false
            }
        }
        producers[producerID] = claims
        return true
    }

    private func withdraw(_ producerID: UUID) {
        producers[producerID] = nil
        exitSources.removeValue(forKey: producerID)?.cancel()
        if acknowledgements.removeValue(forKey: producerID) != nil {
            ClaimFile.discard(paths.acknowledgement(producerID))
        }
    }

    private static func makeDirectorySource(
        path: String,
        queue: DispatchQueue,
        wake: AsyncStream<Void>.Continuation
    ) throws -> any DispatchSourceFileSystemObject {
        let descriptor = try ClaimFile.watch(directory: path)
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor.raw,
            eventMask: [.write, .delete, .rename, .extend, .attrib, .link, .revoke],
            queue: queue
        )
        source.setEventHandler { wake.yield() }
        source.setCancelHandler { withExtendedLifetime(descriptor) {} }
        source.activate()
        return source
    }

    private static func makeExitSource(
        pid: pid_t,
        queue: DispatchQueue,
        wake: AsyncStream<Void>.Continuation
    ) -> any DispatchSourceProcess {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler { wake.yield() }
        source.activate()
        return source
    }
}
