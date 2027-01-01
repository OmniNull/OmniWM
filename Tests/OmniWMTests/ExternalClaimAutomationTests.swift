// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
@testable import OmniWMCtl
import OmniWMExternalClaims
import OmniWMIPC
import XCTest

@MainActor
final class ExternalClaimAutomationTests: XCTestCase {
    private let sessionToken = "external-claim-tests"

    func testTheSummaryQueryAndManagedSelectorAreListedAndParse() throws {
        let summary = try CLIParser.parse(arguments: ["omniwmctl", "query", IPCQueryName.externalClaims.rawValue])
        XCTAssertEqual(summary.request.payload, .query(IPCQueryRequest(name: .externalClaims)))
        XCTAssertNotNil(IPCAutomationManifest.queryDescriptor(for: .externalClaims))

        let managed = try CLIParser.parse(
            arguments: ["omniwmctl", "query", IPCQueryName.displays.rawValue, IPCQuerySelectorName.managed.flag]
        )
        XCTAssertEqual(
            managed.request.payload,
            .query(IPCQueryRequest(name: .displays, selectors: IPCQuerySelectors(managed: true)))
        )
        XCTAssertTrue(IPCAutomationManifest.displayFieldCatalog.contains("externally-claimed"))
        let decoder = JSONDecoder()
        let summaryPayload = Data(#"{"name":"external-claims","selectors":{},"fields":[]}"#.utf8)
        let managedPayload = Data(#"{"name":"displays","selectors":{"managed":true},"fields":[]}"#.utf8)
        XCTAssertEqual(summary.request.payload, .query(try decoder.decode(IPCQueryRequest.self, from: summaryPayload)))
        XCTAssertEqual(managed.request.payload, .query(try decoder.decode(IPCQueryRequest.self, from: managedPayload)))
    }

    func testTheSummaryRoundTripsOnTheWireAndInTheCLI() throws {
        let claimedUUID = UUID().uuidString
        let claimed = IPCExternalClaimsDisplay(id: 40, uuid: claimedUUID)
        let refused = IPCExternalClaimsDisplay(id: 50, uuid: nil)
        let requested = [claimed, refused]
        let effective = [claimed]
        let reservation = IPCExternalClaimsReservation(
            token: UUID().uuidString, vendorID: 11, productID: 22, serialNumber: 33, name: "Virtual screen"
        )
        let reservations = [reservation]
        let boundWindowIDs = [71, 72]
        let unbound = IPCExternalClaimsWindow(id: 73, ownerPID: getpid())
        let pending = [unbound]
        let producer = IPCExternalClaimsProducer(
            id: UUID().uuidString, name: "Agent Screen", pid: getpid(), generation: UInt64.max,
            displays: requested.count, displayReservations: reservations.count,
            windows: boundWindowIDs.count + pending.count, ownerReservations: 0
        )
        let payload = IPCExternalClaimsQueryResult(
            protocolVersion: ClaimWire.version, enabled: true, active: true, status: nil,
            session: UUID().uuidString, revision: producer.generation,
            claimedDisplays: effective.count, heldWindows: producer.windows,
            boundWindowClaimCount: boundWindowIDs.count,
            producers: [producer], requestedDisplays: requested, effectiveDisplays: effective,
            refusedMainDisplays: [refused], reservations: reservations, notYetBoundWindows: pending
        )
        let response = IPCResponse.success(
            id: "external-claims",
            kind: .query,
            result: IPCResult(externalClaims: payload)
        )
        let line = try IPCWire.encodeResponseLine(response)
        XCTAssertEqual(try IPCWire.decodeResponse(from: line), response)
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let rows = String(decoding: output.data, as: UTF8.self).split(separator: "\n")
            .map { $0.split(separator: "\t").map(String.init) }
        let descriptor = "\(reservation.vendorID)/\(reservation.productID)/\(reservation.serialNumber)"
        let resources = [
            ["requested-display", String(claimed.id), claimedUUID],
            ["requested-display", String(refused.id), "-"],
            ["effective-display", String(claimed.id), claimedUUID],
            ["refused-main-display", String(refused.id), "-"],
            ["reservation", reservation.token, descriptor + " " + reservation.name],
            ["unbound-window", String(unbound.id), String(unbound.ownerPID)]
        ]
        XCTAssertEqual(rows.first, CLIStateRenderer.externalClaimsSummaryHeaders)
        XCTAssertEqual(rows.dropFirst().first, [
            String(payload.protocolVersion), String(payload.enabled), String(payload.active),
            try XCTUnwrap(payload.session), String(payload.revision), String(payload.producers.count),
            String(payload.requestedDisplays.count), String(payload.claimedDisplays),
            String(payload.reservations.count), String(payload.heldWindows), String(payload.boundWindowClaimCount),
            String(payload.notYetBoundWindows.count), "-"
        ])
        let producerRows = Array(rows.dropFirst(2).prefix(1 + payload.producers.count))
        XCTAssertEqual(producerRows.first, CLIStateRenderer.externalClaimsProducerHeaders)
        XCTAssertEqual(producerRows.last, [
            producer.id, try XCTUnwrap(producer.name), String(producer.pid), String(producer.generation),
            String(producer.displays), String(producer.displayReservations), String(producer.windows),
            String(producer.ownerReservations)
        ])
        let resourceRows = Array(rows.suffix(1 + resources.count))
        XCTAssertEqual(resourceRows.first, CLIStateRenderer.externalClaimsResourceHeaders)
        XCTAssertEqual(Array(resourceRows.dropFirst()), resources)
    }

    func testInspectionListsRequestedEffectiveRefusedReservedAndUnboundResources() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        XCTAssertTrue(fixture.primary.isMain)
        let displays = [fixture.primary, fixture.secondary].map {
            ClaimDisplay(
                monitor: $0, windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: $0.frame),
                vendor: 1, product: 2, serial: $0.displayId
            )
        }
        let absent = fixture.window()
        let runtime = ExternalClaims(controller: fixture.controller, platform: ClaimPlatform(
            screens: { displays },
            inventory: { _ in [:] },
            settledInventory: { _ in [:] },
            resolve: { _, _ in nil }
        ))
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let reservation = ClaimedDisplayReservation(
            token: UUID().uuidString, vendorID: displays[1].vendor, productID: displays[1].product,
            serialNumber: displays[1].serial, name: UUID().uuidString
        )
        let window = ClaimedWindow(id: absent.windowId, ownerPID: absent.token.pid)
        let producer = ProducerClaims(
            producerID: UUID(), process: process, generation: 1,
            displayReservations: [reservation], displays: displays.reversed().map(\.identity), windows: [window]
        )
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        fixture.controller.serviceLifecycleManager.externalClaims = runtime
        fixture.manager.applyMonitorConfigurationChange([fixture.primary])
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
        let router = IPCQueryRouter(controller: fixture.controller, appVersion: nil, sessionToken: sessionToken)
        let summary = router.externalClaimsResult()
        XCTAssertEqual(summary.protocolVersion, ClaimWire.version)
        XCTAssertEqual(summary.activeProducerCount, snapshot.producers.count)
        XCTAssertEqual(summary.revision, snapshot.revision)
        XCTAssertNil(summary.session)
        XCTAssertFalse(summary.active)
        XCTAssertEqual(summary.producers.map(\.id), [producer.producerID.uuidString])
        XCTAssertEqual(summary.requestedDisplays.map(\.id), producer.displays.map { Int($0.id) })
        XCTAssertEqual(summary.effectiveDisplays.map(\.id), [Int(fixture.secondary.displayId)])
        XCTAssertEqual(summary.refusedMainDisplays.map(\.id), [Int(fixture.primary.displayId)])
        XCTAssertEqual(summary.claimedDisplays, summary.effectiveDisplays.count)
        XCTAssertEqual(summary.reservations.map(\.token), [reservation.token])
        XCTAssertEqual(summary.reservations.map(\.name), [reservation.name])
        XCTAssertEqual(
            summary.notYetBoundWindows,
            [IPCExternalClaimsWindow(id: Int(window.id), ownerPID: window.ownerPID)]
        )
        XCTAssertEqual(summary.boundWindowClaimCount + summary.notYetBoundWindows.count, producer.windows.count)
        let heights = router.displaysResult(.init(name: .displays, fields: ["menu-bar-height"]))
        XCTAssertEqual(
            heights.displays.last?.menuBarHeight,
            Double(max(0, fixture.secondary.frame.maxY - fixture.secondary.visibleFrame.maxY))
        )
        await runtime.stop()
    }

    func testClaimedDisplayProjectionAndManagedFilter() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let display = ClaimDisplay(
            monitor: fixture.secondary,
            windowServerFrame: ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame),
            vendor: 1, product: 2, serial: fixture.secondary.displayId
        )
        let runtime = ExternalClaims(controller: fixture.controller, platform: ClaimPlatform(screens: { [display] }))
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let producer = ProducerClaims(producerID: UUID(), process: process, generation: 1, displays: [display.identity])
        let snapshot = ClaimSnapshot(session: UUID(), revision: producer.generation, producers: [producer])
        fixture.controller.serviceLifecycleManager.externalClaims = runtime
        fixture.manager.applyMonitorConfigurationChange([fixture.primary])
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
        let router = IPCQueryRouter(controller: fixture.controller, appVersion: nil, sessionToken: sessionToken)
        let all = router.displaysResult(.init(name: .displays))
        XCTAssertEqual(all.displays.map(\.name), [fixture.primary.name, fixture.secondary.name])
        XCTAssertEqual(all.displays.map(\.externallyClaimed), [false, true])
        XCTAssertNil(all.displays.last?.activeWorkspace)
        let claimed = try XCTUnwrap(all.displays.last)
        let gaps = fixture.controller.settings.gaps.resolved(for: fixture.secondary)
        XCTAssertEqual(claimed.innerGap, Double(gaps.innerGap))
        XCTAssertEqual(claimed.outerGapLeft, Double(gaps.outerGapLeft))
        XCTAssertEqual(claimed.fullscreenUsesOuterGaps, gaps.fullscreenUsesOuterGaps)
        XCTAssertNotNil(claimed.orientation)
        XCTAssertEqual(claimed.barFrames, [])
        XCTAssertNotNil(claimed.reservedInsets)
        let managed = router.displaysResult(.init(name: .displays, selectors: .init(managed: true)))
        XCTAssertEqual(managed.displays, Array(all.displays.prefix(1)))
        let names = router.displaysResult(.init(name: .displays, fields: ["name"]))
        XCTAssertTrue(names.displays.allSatisfy { $0.externallyClaimed == nil })
        let projected = router.displaysResult(.init(name: .displays, fields: ["externally-claimed"]))
        XCTAssertTrue(projected.displays.allSatisfy { $0.name == nil })
        let response = IPCResponse.success(id: "displays", kind: .query, result: IPCResult(displays: projected))
        let line = try IPCWire.encodeResponseLine(response)
        XCTAssertEqual(try IPCWire.decodeResponse(from: line), response)
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let lastColumn = String(decoding: output.data, as: UTF8.self).split(separator: "\n")
            .compactMap { $0.split(separator: "\t").last }
        XCTAssertEqual(lastColumn, ["EXTERNALLY CLAIMED", "false", "true"])
        await runtime.stop()
    }

    func testDisplaysThatAreOffAreListedButNotManaged() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let controller = fixture.controller
        controller.settings.monitors.unmanaged = [OutputId(from: fixture.secondary)]
        controller.serviceLifecycleManager.monitorConfiguration.applyMonitorConfigurationChanged(
            currentMonitors: [fixture.primary, fixture.secondary], performPostUpdateActions: false
        )
        let router = IPCQueryRouter(controller: controller, appVersion: nil, sessionToken: sessionToken)
        let all = router.displaysResult(.init(name: .displays))
        XCTAssertEqual(all.displays.map(\.name), [fixture.primary.name, fixture.secondary.name])
        XCTAssertEqual(all.displays.map(\.externallyClaimed), [false, false])
        XCTAssertNil(all.displays.last?.activeWorkspace)
        let managed = router.displaysResult(.init(name: .displays, selectors: .init(managed: true)))
        XCTAssertEqual(managed.displays, Array(all.displays.prefix(1)))
    }

    func testWaitingForAnAXIdentityIsUnboundAndSharedRequestsCountOnce() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        let runtime = ExternalClaims(controller: fixture.controller, platform: ClaimPlatform(
            screens: { [] }, inventory: { _ in [window.windowId: window.info] },
            settledInventory: { _ in [:] }, resolve: { _, _ in nil }
        ))
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let request = ClaimedWindow(id: window.windowId, ownerPID: window.token.pid)
        let producers = [UUID(), UUID()].map {
            ProducerClaims(producerID: $0, process: process, generation: 1, windows: [request])
        }
        let snapshot = ClaimSnapshot(session: UUID(), revision: 1, producers: producers)
        runtime.snapshot = snapshot
        await runtime.apply(snapshot)
        fixture.controller.serviceLifecycleManager.externalClaims = runtime
        let router = IPCQueryRouter(controller: fixture.controller, appVersion: nil, sessionToken: sessionToken)
        let report = router.externalClaimsResult()
        XCTAssertEqual(report.activeProducerCount, producers.count)
        XCTAssertEqual(report.heldWindows, Set(producers.flatMap(\.windows)).count)
        XCTAssertEqual(report.boundWindowClaimCount, 0)
        XCTAssertEqual(
            report.notYetBoundWindows,
            [IPCExternalClaimsWindow(id: Int(request.id), ownerPID: request.ownerPID)]
        )
        await runtime.stop()
    }

    func testWindowActionRejectsIDsOutsideTheWindowServerRange() throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let executor = IPCWindowRequestExecutor(controller: fixture.controller, sessionToken: sessionToken)
        for id in [Int(UInt32.min) - 1, Int(UInt32.max) + 1] {
            let opaque = IPCWindowOpaqueID.encode(pid: getpid(), windowId: id, sessionToken: sessionToken)
            XCTAssertEqual(executor.handle(.init(name: .navigate, windowId: opaque)), .invalidArguments)
        }
    }

    func testAHeldWindowReportsItsOwnErrorAndIsCountedInTheSummary() async throws {
        let fixture = try NiriInitialPlacementFixture()
        defer { fixture.stop() }
        let window = fixture.window()
        await fixture.admit(window)
        let runtime = ExternalClaims(controller: fixture.controller, platform: ClaimPlatform(
            screens: { [] },
            inventory: { ids in ids.contains(window.windowId) ? [window.windowId: window.info] : [:] },
            settledInventory: { ids in ids.contains(window.windowId) ? [window.windowId: window.info] : [:] },
            resolve: { id, pid in id == window.windowId && pid == window.token.pid ? window.axRef : nil }
        ))
        let process = try XCTUnwrap(ClaimProcess(livePID: getpid()))
        let claim = ClaimSnapshot(session: UUID(), revision: 1, producers: [
            ProducerClaims(
                producerID: UUID(), process: process, generation: UInt64.max,
                windows: [ClaimedWindow(id: window.windowId, ownerPID: window.token.pid)]
            )
        ])
        runtime.snapshot = claim
        await runtime.apply(claim)
        fixture.controller.serviceLifecycleManager.externalClaims = runtime
        XCTAssertNil(fixture.manager.entry(for: window.token))
        XCTAssertTrue(runtime.holdsWindow(id: window.windowId, ownerPID: window.token.pid))

        let request = IPCWindowRequest(
            name: .focus, windowId: IPCWindowOpaqueID.encode(token: window.token, sessionToken: sessionToken)
        )
        let executor = IPCWindowRequestExecutor(controller: fixture.controller, sessionToken: sessionToken)
        XCTAssertEqual(executor.handle(request), .windowExternallyClaimed)
        let response = IPCApplicationBridge.response(for: .windowExternallyClaimed, id: "claimed", kind: .window)
        XCTAssertEqual(response.code, .windowExternallyClaimed)

        let router = IPCQueryRouter(controller: fixture.controller, appVersion: nil, sessionToken: sessionToken)
        let summary = router.externalClaimsResult()
        XCTAssertEqual(summary.producers.first?.generation, UInt64.max)
        XCTAssertEqual(summary.heldWindows, runtime.windows.bindings.count)
        XCTAssertEqual(summary.producers.map(\.windows), claim.producers.map(\.windows.count))
        XCTAssertEqual(summary.claimedDisplays, runtime.screens.excluded.count)
        XCTAssertEqual(summary.boundWindowClaimCount, claim.producers.map(\.windows.count).reduce(0, +))
        XCTAssertTrue(summary.notYetBoundWindows.isEmpty)
        XCTAssertEqual(summary.producers.map(\.id), claim.producers.map(\.producerID.uuidString))
        let stale = IPCWindowRequest(
            name: .focus, windowId: IPCWindowOpaqueID.encode(token: window.token, sessionToken: UUID().uuidString)
        )
        XCTAssertEqual(executor.handle(stale), .staleWindowId)
        let other = fixture.window(pid: window.token.pid)
        let missing = IPCWindowRequest(
            name: .focus, windowId: IPCWindowOpaqueID.encode(token: other.token, sessionToken: sessionToken)
        )
        XCTAssertEqual(executor.handle(missing), .notFound)
        await runtime.stop()
    }
}
