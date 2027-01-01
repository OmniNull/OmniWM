// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims
import ScriptARCCounters

@MainActor
package func runExternalClaimsAudit(in directory: URL) async throws {
    _ = NSApplication.shared
    script_arc_install()
    let deferred = !CommandLine.arguments.contains("--synchronous-state")
    print("claims/deferred-state \(deferred)")
    let fixture = try PlacementAdmissionAudit(
        in: directory.appendingPathComponent("placement"), route: .absent, deferRuntimeSaves: deferred
    )
    defer { fixture.close() }
    try await fixture.measureClaims(in: directory.appendingPathComponent("external-claims"))
    await fixture.controller.settings.runtimeState.waitForPendingSave()
}

extension PlacementAdmissionAudit {
    func measureClaims(in root: URL) async throws {
        let info = WindowServerInfo(
            id: windowId, pid: token.pid, level: CGWindowLevelForKey(.normalWindow),
            frame: manager.monitor(for: source)!.visibleFrame, isOrderedIn: true
        )
        let platform = ClaimPlatform(
            screens: { [] }, inventory: { [windowId] _ in [windowId: info] },
            settledInventory: { [windowId] _ in [windowId: info] }, resolve: { [axRef] _, _ in axRef }
        )
        let runtime = ExternalClaims(controller: controller, platform: platform)
        handler.windowInfoProvider = { _ in info }
        measureLookup("off", candidate: token, ref: axRef, held: false)
        let (snapshots, changes) = AsyncStream.makeStream(of: ClaimSnapshot.self)
        let start = DispatchTime.now().uptimeNanoseconds
        let session = try await ClaimSession.open(root: root) { changes.yield($0) }
        runtime.session = session
        let initial = await session.reconcile()
        try await session.advertise(windowOwnerReservations: true)
        print("claims/start ns=\(DispatchTime.now().uptimeNanoseconds - start)")
        precondition(initial.producers.isEmpty)
        measureLookup("idle", candidate: token, ref: axRef, held: false)
        let candidate = handler.prepareCreateCandidate(
            windowId: windowId, windowInfo: info, fallbackToken: token, fallbackAXRef: axRef
        )
        guard case let .prepared(prepared) = candidate else { throw ScriptARCError("Missing claims candidate") }
        handler.trackPreparedCreate(prepared)
        try await measureTransfers(runtime, root: root, snapshots: snapshots, session: session.id)
        let stop = DispatchTime.now().uptimeNanoseconds
        await runtime.stop()
        changes.finish()
        print("claims/stop ns=\(DispatchTime.now().uptimeNanoseconds - stop)")
        precondition(handler.externalAdmission == nil)
        measureLookup("restored", candidate: token, ref: axRef, held: false)
    }

    private func measureLookup(_ name: String, candidate: WindowToken, ref: AXWindowRef, held: Bool) {
        let handler = self.handler
        measureDecisions(name, held: held) {
            handler.admissionExclusion(for: candidate, axRef: ref, frame: nil) == .externallyHeld
        }
    }

    @inline(__always)
    private func measureDecisions(_ name: String, held: Bool, matchesClaim: () -> Bool) {
        let samples = ScriptARCFixture.decodeSamples
        let batch = ScriptARCFixture.totalRows
        var durations = [UInt64]()
        durations.reserveCapacity(samples)
        var matches = 0
        script_arc_begin()
        for _ in 0 ..< batch where matchesClaim() {
            matches += 1
        }
        script_arc_end()
        script_arc_report("claims/" + name, "claims/off", 0)
        for _ in 0 ..< samples {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0 ..< batch where matchesClaim() {
                matches += 1
            }
            durations.append(DispatchTime.now().uptimeNanoseconds - start)
        }
        precondition(matches == (held ? (samples + 1) * batch : 0))
        durations.sort()
        print(
            "lookup/\(name) samples=\(samples) batch=\(batch) ns/batch p50=\(durations[samples / 2])"
                + " p95=\(durations[(samples - 1) * 95 / 100]) p99=\(durations[(samples - 1) * 99 / 100])"
        )
    }

    private func measureTransfers(
        _ runtime: ExternalClaims, root: URL, snapshots: AsyncStream<ClaimSnapshot>, session: UUID
    ) async throws {
        let producer = UUID()
        let paths = ClaimPaths(root: root)
        var iterator = snapshots.makeAsyncIterator()
        guard let process = ClaimProcess(livePID: getpid()) else { throw ScriptARCError("Missing process") }
        let ack = URL(fileURLWithPath: paths.acknowledgement(producer))
        for generation in 1 ... (ScriptARCFixture.decodeSamples * 2) {
            let claiming = !generation.isMultiple(of: 2)
            let file = try makePublication(
                paths: paths,
                owner: process,
                session: session,
                producer: producer,
                generation: generation
            )
            let published = DispatchTime.now().uptimeNanoseconds
            guard rename(file.temporary, file.destination) == 0, let next = await iterator.next(),
                  next.producers.first?.generation == UInt64(generation)
            else { throw ScriptARCError("Invalid delivery") }
            let received = DispatchTime.now().uptimeNanoseconds
            runtime.snapshot = next
            script_arc_begin()
            await runtime.apply(next)
            script_arc_end()
            let written = DispatchTime.now().uptimeNanoseconds
            let data = try Data(contentsOf: ack)
            let read = DispatchTime.now().uptimeNanoseconds
            let decision = ClaimDecision(producerID: producer, generation: UInt64(generation), skipped: [])
            let expected = try ClaimWire.acknowledgement(session: session, decision: decision)
            guard data == expected, (manager.entry(for: token) == nil) == claiming else {
                throw ScriptARCError("Transfer or receipt failed at generation \(generation)")
            }
            let phase = claiming ? "take" : "return"
            script_arc_report("claims/" + phase, "claims/off", 0)
            print(
                "claims/\(phase) generation=\(generation) delivery_ns=\(received - published) apply_ack_ns=\(written - received)"
                    + " read_ns=\(read - written) total_ns=\(read - published)"
            )
            if generation == 1 {
                let other = fixture.token
                guard let ref = manager.entry(for: other)?.axRef
                else { throw ScriptARCError("Missing unrelated window") }
                measureLookup("unrelated", candidate: other, ref: ref, held: false)
                measureLookup("held", candidate: token, ref: axRef, held: true)
                let held = IntakeEvent.cgs(.frameChanged(windowId: windowId))
                let unrelated = IntakeEvent.cgs(.frameChanged(windowId: UInt32(other.windowId)))
                measureDecisions("held-frame", held: true) { runtime.intercept(held) }
                measureDecisions("unrelated-frame", held: false) { runtime.intercept(unrelated) }
                try measureDisplayFilter(runtime, snapshot: next, candidate: other, ref: ref)
            }
        }
    }

    private func measureDisplayFilter(
        _ runtime: ExternalClaims, snapshot: ClaimSnapshot, candidate: WindowToken, ref: AXWindowRef
    ) throws {
        guard let first = manager.monitor(for: source),
              let second = manager.monitors.first(where: { $0.id != first.id }),
              let producer = snapshot.producers.first else { throw ScriptARCError("Missing display fixture") }
        let display = ClaimDisplay(
            monitor: second, windowServerFrame: second.frame, vendor: 1, product: 2, serial: second.displayId
        )
        let reservation = ProducerClaims(
            producerID: producer.producerID, process: producer.process, generation: producer.generation,
            displays: [display.identity], windows: producer.windows
        )
        let claimed = ClaimSnapshot(session: snapshot.session, revision: snapshot.revision, producers: [reservation])
        runtime.sampleDisplays(claimed, raw: [display])
        precondition(runtime.screens.excluded == [second.displayId])
        let handler = self.handler
        let frame = first.frame
        measureDecisions("unrelated-display", held: false) {
            handler.admissionExclusion(for: candidate, axRef: ref, frame: frame) == .externallyHeld
        }
        runtime.sampleDisplays(snapshot, raw: [])
    }

    private func makePublication(
        paths: ClaimPaths, owner: ClaimProcess, session: UUID, producer: UUID, generation: Int
    ) throws -> (temporary: String, destination: String) {
        let resources = generation.isMultiple(of: 2) ? [] : [["id": Int(windowId), "ownerPID": Int(token.pid)]]
        let document: [String: Any] = [
            "protocol": ClaimWire.protocolName, "version": ClaimWire.version, "session": session.uuidString,
            "producer": [
                "id": producer.uuidString,
                "pid": owner.pid,
                "startTime": [
                    "seconds": owner.startSeconds,
                    "microseconds": owner.startMicroseconds
                ]
            ] as [String: Any],
            "generation": generation, "windows": resources
        ]
        let data = try JSONSerialization.data(withJSONObject: document)
        let temporary = paths.claims + "/." + producer.uuidString
        guard FileManager.default.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600])
        else {
            throw ScriptARCError("Failed to create fixture claim")
        }
        return (temporary, paths.claims + "/" + producer.uuidString + ".json")
    }
}
