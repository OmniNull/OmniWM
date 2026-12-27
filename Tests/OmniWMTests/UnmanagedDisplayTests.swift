// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class UnmanagedDisplayTests: XCTestCase {
    private let agentName = "Agent Desktop"

    func testTurningADisplayOffMovesItsWorkspacesUntilItIsTurnedOnAgain() async throws {
        let fixture = try makeFixture()
        let manager = fixture.manager
        let window = fixture.window(on: fixture.secondary)
        await fixture.admit(window)
        manager.setWorkspace(for: window.token, to: fixture.destination)
        XCTAssertEqual(manager.monitorId(for: fixture.destination), fixture.secondary.id)
        let revision = manager.monitorRevision

        setManaged(false, fixture.secondary, in: fixture)

        XCTAssertEqual(manager.monitors.map(\.id), [fixture.primary.id])
        XCTAssertEqual(manager.monitorRevision, revision + 1)
        XCTAssertEqual(manager.workspace(for: window.token), fixture.destination)
        XCTAssertEqual(manager.monitorId(for: fixture.destination), fixture.primary.id)

        setManaged(true, fixture.secondary, in: fixture)

        XCTAssertEqual(manager.monitors.map(\.id), [fixture.primary.id, fixture.secondary.id])
        XCTAssertEqual(manager.monitorId(for: fixture.destination), fixture.secondary.id)
        XCTAssertTrue(fixture.controller.settings.monitors.unmanaged.isEmpty)
    }

    func testMainDisplayStaysManagedWhenListed() throws {
        let fixture = try makeFixture()
        fixture.controller.settings.monitors.unmanaged = [fixture.primary, fixture.secondary].map(OutputId.init(from:))

        XCTAssertTrue(fixture.controller.updateManagedDisplays())

        XCTAssertEqual(fixture.manager.monitors.map(\.id), [fixture.primary.id])
    }

    func testReloadedSettingsTurnADisplayOff() throws {
        let fixture = try makeFixture()
        let settings = fixture.controller.settings
        var export = settings.toExport()
        export.unmanagedMonitors = [OutputId(from: fixture.secondary)]

        settings.applyExport(export)
        fixture.controller.applyPersistedSettings(settings, startServices: false)

        XCTAssertEqual(fixture.manager.monitors.map(\.id), [fixture.primary.id])
    }

    func testOnlyANameRowCoversEveryDisplayWithThatName() throws {
        let fixture = try makeFixture()
        let settings = fixture.controller.settings.monitors
        let first = fixture.display(named: agentName, leftOf: fixture.primary, displayUUID: UUID().uuidString)
        let second = fixture.display(named: agentName, leftOf: first)
        let third = fixture.display(named: agentName, leftOf: second)
        let connected = [fixture.primary, first, second, third]
        func managed(without rows: OutputId...) -> [Monitor.ID] {
            settings.unmanaged = rows
            return settings.managedDisplays(in: connected).map(\.id)
        }

        XCTAssertEqual(managed(without: OutputId(name: agentName.uppercased())), [fixture.primary.id])
        XCTAssertEqual(managed(without: OutputId(from: first)), [fixture.primary.id, second.id, third.id])
        XCTAssertEqual(managed(without: OutputId(from: second)), [fixture.primary.id, first.id, third.id])
        XCTAssertEqual(managed(without: OutputId(displayUUID: UUID().uuidString, name: agentName)), connected.map(\.id))
        XCTAssertEqual(settings.managedDisplays(in: [fixture.primary, third]).map(\.id), [fixture.primary.id, third.id])
        _ = managed(without: OutputId(from: second))
        XCTAssertEqual(settings.managedDisplays(in: [fixture.primary, third]).map(\.id), [fixture.primary.id, third.id])
    }

    func testTurningOneDisplayOnKeepsTheOthersItsNameRowCoveredOff() throws {
        let fixture = try makeFixture()
        let settings = fixture.controller.settings.monitors
        let agent = fixture.display(named: agentName, leftOf: fixture.primary)
        let sibling = fixture.display(named: agentName, leftOf: agent)
        let connected = [fixture.primary, fixture.secondary, agent, sibling]
        settings.unmanaged = [OutputId(name: agentName), OutputId(from: fixture.secondary)]

        settings.setManaged(true, for: agent, among: connected)

        XCTAssertEqual(settings.unmanaged, [sibling, fixture.secondary].map(OutputId.init(from:)))
        XCTAssertEqual(settings.managedDisplays(in: connected).map(\.id), [fixture.primary.id, agent.id])
    }

    func testNewWindowsOnADisplayThatIsOffAreLeftAlone() async throws {
        let fixture = try makeFixture()
        setManaged(false, fixture.secondary, in: fixture)
        let sized = fixture.window(on: fixture.secondary)
        let unsized = fixture.window(on: fixture.secondary).reporting(serverFrame: .zero)
        let turnedOff = ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame)

        for window in [sized, unsized] {
            fixture.beginCreate(window)
            await fixture.finishCreates()
            XCTAssertNil(fixture.manager.entry(for: window.token))
            await reevaluate(window, in: fixture)
            XCTAssertNil(fixture.manager.entry(for: window.token))
        }

        for frame in [.zero, turnedOff.unsizedAtCenter] {
            await fixture.admit(fixture.window(on: fixture.primary).reporting(serverFrame: frame))
        }
    }

    func testColumnsStayOffDisplaysThatAreWithheld() throws {
        let fixture = try makeFixture()
        let controller = fixture.controller
        connect([fixture.primary], to: fixture)
        controller.syncMonitorsToNiriEngine()
        addColumns(to: fixture)
        XCTAssertFalse(visibleFrames(over: fixture.secondary, in: fixture).isEmpty)

        controller.settings.monitors.unmanaged = [OutputId(from: fixture.secondary)]
        connect([fixture.primary, fixture.secondary], to: fixture)
        XCTAssertEqual(visibleFrames(over: fixture.secondary, in: fixture), [])

        connect([fixture.primary], to: fixture)
        XCTAssertFalse(visibleFrames(over: fixture.secondary, in: fixture).isEmpty)

        controller.publishClaimedDisplays([ExternalDisplayBounds(
            appKit: fixture.secondary.frame,
            windowServer: ScreenCoordinateSpace.toWindowServer(rect: fixture.secondary.frame)
        )])
        controller.publishParkingObstacles()
        XCTAssertEqual(visibleFrames(over: fixture.secondary, in: fixture), [])
    }

    func testSetupIsNotOfferedForOneManagedDisplay() throws {
        let fixture = try makeFixture()
        let settings = fixture.controller.settings.monitors
        let connected = [fixture.primary, fixture.secondary]
        settings.setManaged(false, for: fixture.secondary, among: connected)

        XCTAssertFalse(MonitorSetupPresentationPolicy.shouldAutomaticallyPresent(
            status: .notPresented, monitors: settings.managedDisplays(in: connected), launchOverlayFinished: true
        ))
        XCTAssertTrue(MonitorSetupPresentationPolicy.shouldAutomaticallyPresent(
            status: .notPresented, monitors: connected, launchOverlayFinished: true
        ))
    }

    private func makeFixture() throws -> NiriInitialPlacementFixture {
        let fixture = try NiriInitialPlacementFixture()
        let controller = fixture.controller
        let inventory = controller.serviceLifecycleManager.topologyInventory
        inventory.sampleProvider = { nil }
        inventory.sleeper = { _ in throw CancellationError() }
        controller.hasStartedServices = true
        addTeardownBlock { @MainActor in
            controller.hasStartedServices = false
            inventory.cancel()
            fixture.stop()
        }
        connect([fixture.primary, fixture.secondary], to: fixture)
        return fixture
    }

    private func connect(_ monitors: [Monitor], to fixture: NiriInitialPlacementFixture) {
        fixture.controller.serviceLifecycleManager.monitorConfiguration.applyMonitorConfigurationChanged(
            currentMonitors: monitors,
            performPostUpdateActions: false
        )
    }

    private func setManaged(_ managed: Bool, _ monitor: Monitor, in fixture: NiriInitialPlacementFixture) {
        let controller = fixture.controller
        controller.settings.monitors.setManaged(
            managed, for: monitor, among: controller.serviceLifecycleManager.withheldDisplays.connected
        )
        controller.updateWorkspaceConfig()
    }

    private func reevaluate(
        _ window: NiriInitialPlacementFixture.Window, in fixture: NiriInitialPlacementFixture
    ) async {
        fixture.handler.ruleReevaluation.axWindowRefProvider = { $0 == window.token ? window.axRef : nil }
        let outcome = await fixture.controller.reevaluateWindowRules(for: [.window(window.token)])
        XCTAssertTrue(outcome.resolvedAnyTarget)
    }

    private func addColumns(to fixture: NiriInitialPlacementFixture) {
        let columnsPerDisplay = Int((fixture.primary.frame.width / columnSpan(in: fixture)).rounded())
        var last: NiriWindow?
        for window in 1 ... columnsPerDisplay + 1 {
            last = fixture.engine.addWindow(
                token: WindowToken(pid: pid_t(window), windowId: window), to: fixture.source, afterSelection: last?.id
            )
        }
    }

    private func columnSpan(in fixture: NiriInitialPlacementFixture) -> CGFloat {
        fixture.primary.frame.width * (fixture.controller.settings.niri.defaultContainerPrimarySpan ?? 1)
    }

    private func visibleFrames(over display: Monitor, in fixture: NiriInitialPlacementFixture) -> [CGRect] {
        var state = ViewportState()
        state.viewOffset = columnSpan(in: fixture) / 2
        let layout = fixture.engine.calculateCombinedLayoutUsingPools(
            in: fixture.source, monitor: fixture.primary, gaps: LayoutGaps(horizontal: 0, vertical: 0), state: state
        )
        return layout.frames.filter { token, frame in
            layout.hiddenHandles[token] == nil && frame.intersects(display.frame)
        }.map(\.value)
    }
}
