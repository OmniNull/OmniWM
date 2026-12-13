// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import CoreGraphics
import Foundation
@testable import OmniWM
import OmniWMAutomation
import Synchronization
import XCTest

private let brightnessCalls = Mutex<[[UInt32: Float]]>([])
private let brightnessResult = Mutex<CGError>(.success)
private let dimmingEvents = Mutex<[DimmingEvent]>([])
private let recordSavesFail = Mutex(false)
private let processStarts = Mutex<[pid_t: UInt64]>([:])
private let launchStart: UInt64 = 915_300

private enum DimmingEvent: Equatable {
    case saved(Set<UInt32>)
    case wrote([UInt32: Float])
}

private func recordBrightness(
    _: Int32,
    _ ids: UnsafePointer<UInt32>,
    _ levels: UnsafePointer<Float>,
    _ count: Int
) -> CGError {
    var call: [UInt32: Float] = [:]
    for index in 0 ..< count {
        call[ids[index]] = levels[index]
    }
    brightnessCalls.withLock { $0.append(call) }
    dimmingEvents.withLock { $0.append(.wrote(call)) }
    return brightnessResult.withLock { $0 }
}

private func fakeMainConnection() -> Int32 {
    915_000
}

private func fakeProcessStart(_ pid: pid_t) -> UInt64 {
    processStarts.withLock { $0[pid] ?? launchStart }
}

@MainActor
private final class DimmingWindowServer {
    var owners: [UInt32: pid_t] = [:]
    var ownersAvailable = true
    private(set) var ownerQueries: [Set<UInt32>] = []

    func system(brightness: InactiveDimmingSystem.SetWindowListBrightness?) -> InactiveDimmingSystem {
        InactiveDimmingSystem(
            setWindowListBrightness: brightness,
            mainConnection: fakeMainConnection,
            windowOwners: { [weak self] ids in
                guard let self else { return nil }
                ownerQueries.append(ids)
                return ownersAvailable ? owners.filter { ids.contains($0.key) } : nil
            },
            processStart: fakeProcessStart
        )
    }
}

@MainActor
private struct DimmingFixture {
    let controller: WMController
    let runtimeState: RuntimeStateStore
    let workspace: WorkspaceDescriptor.ID
    let monitor: Monitor
    let windows: [WindowToken]
    let server: DimmingWindowServer

    var manager: WorkspaceManager {
        controller.workspaceManager
    }

    var reconciler: SurfaceReconciler {
        controller.surfaceReconciler
    }

    var records: Set<UInt32> {
        Set(runtimeState.inactiveDimmingRecords.map(\.windowId))
    }

    func id(_ index: Int) -> UInt32 {
        UInt32(windows[index].windowId)
    }

    func ownAllWindows() {
        for token in windows {
            server.owners[UInt32(token.windowId)] = token.pid
        }
    }
}

@MainActor
final class InactiveWindowDimmingTests: XCTestCase {
    private static let pid: pid_t = 915_100
    private static let firstWindowId = 915_200
    private static let displayId: CGDirectDisplayID = 915_001
    private static let monitorSize = CGSize(width: 1600, height: 1000)
    private static let desktopSpace: UInt64 = 915_400
    private static let sheetFacts = AXWindowFacts(
        role: kAXSheetRole as String,
        subrole: kAXUnknownSubrole as String,
        title: nil,
        hasCloseButton: false,
        hasFullscreenButton: false,
        fullscreenButtonEnabled: false,
        hasZoomButton: false,
        hasMinimizeButton: false,
        appPolicy: .regular,
        bundleId: nil,
        attributeFetchSucceeded: true
    )
    private static let enabled: InactiveWindowDimming = {
        var dimming = InactiveWindowDimming.default
        dimming.enabled = true
        return dimming
    }()

    private var level: Float {
        Self.enabled.brightnessLevel
    }

    private func calls() -> [[UInt32: Float]] {
        brightnessCalls.withLock { $0 }
    }

    private func clearCalls() {
        brightnessCalls.withLock { $0.removeAll() }
    }

    private func makeController(deferSaves: Bool) -> (WMController, RuntimeStateStore) {
        brightnessCalls.withLock { $0.removeAll() }
        brightnessResult.withLock { $0 = .success }
        dimmingEvents.withLock { $0.removeAll() }
        recordSavesFail.withLock { $0 = false }
        processStarts.withLock { $0.removeAll() }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("InactiveWindowDimmingTests-\(UUID().uuidString)", isDirectory: true)
        let runtimeState = RuntimeStateStore(
            directory: root.appendingPathComponent("state", isDirectory: true),
            deferSaves: deferSaves,
            writeState: { state, url in
                if recordSavesFail.withLock({ $0 }) { throw CocoaError(.fileWriteUnknown) }
                let records = Set((state.inactiveDimmingRecords ?? []).map(\.windowId))
                dimmingEvents.withLock { $0.append(.saved(records)) }
                try RuntimeStateStore.writeState(state, to: url)
            }
        )
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: runtimeState,
            autosaveEnabled: false
        )
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        return (controller, runtimeState)
    }

    private func makeFixture(
        windowCount: Int = 3,
        dimming: InactiveWindowDimming? = InactiveWindowDimmingTests.enabled,
        deferSaves: Bool = false,
        brightness: InactiveDimmingSystem.SetWindowListBrightness? = recordBrightness
    ) throws -> DimmingFixture {
        let (controller, runtimeState) = makeController(deferSaves: deferSaves)
        controller.settings.workspaceBar.enabled = false
        controller.settings.borders.enabled = false
        let monitor = Self.monitor(displayId: Self.displayId, x: 0)
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let workspace = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        controller.workspaceManager.assignWorkspaceToMonitor(workspace, monitorId: monitor.id)
        _ = controller.workspaceManager.setActiveWorkspace(workspace, on: monitor.id)
        let windows = (0 ..< windowCount).map { WindowToken(pid: Self.pid, windowId: Self.firstWindowId + $0) }
        for token in windows {
            _ = WindowAdmissionTestSupport.track(token, in: workspace, controller: controller)
        }
        XCTAssertTrue(controller.workspaceManager.setManagedFocus(windows[0], in: workspace))
        controller.hasStartedServices = true
        let server = DimmingWindowServer()
        controller.surfaceReconciler.inactiveDimmer.system = server.system(brightness: brightness)
        if let dimming {
            controller.settings.borders.inactiveWindowDimming = dimming
            controller.borderSettingsChanged()
        }
        controller.surfaceReconciler.reconcileNow()
        return DimmingFixture(
            controller: controller, runtimeState: runtimeState, workspace: workspace,
            monitor: monitor, windows: windows, server: server
        )
    }

    private static func monitor(displayId: CGDirectDisplayID, x: CGFloat) -> Monitor {
        let frame = CGRect(origin: CGPoint(x: x, y: 0), size: monitorSize)
        return Monitor(
            id: .init(displayId: displayId), displayId: displayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Dimming \(displayId)", displayUUID: UUID().uuidString
        )
    }

    private func dimmed(_ fixture: DimmingFixture, except bright: Int) -> [UInt32: Float] {
        var expected: [UInt32: Float] = [:]
        for index in fixture.windows.indices where index != bright {
            expected[fixture.id(index)] = level
        }
        return expected
    }

    private func restored(_ fixture: DimmingFixture, except bright: Int) -> [UInt32: Float] {
        dimmed(fixture, except: bright).mapValues { _ in 0 }
    }

    private func record(_ windowId: UInt32, pid: pid_t) -> InactiveDimmingRecord {
        InactiveDimmingRecord(windowId: windowId, pid: pid, start: fakeProcessStart(pid))
    }

    func testEnablingDimsEveryWindowExceptTheFocusedOneInOneBatch() throws {
        let fixture = try makeFixture()

        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        XCTAssertEqual(fixture.records, Set(fixture.windows.indices.map(fixture.id)))
    }

    func testDimmingFollowsTheConfiguredDirectionAndStrength() throws {
        var light = Self.enabled
        light.direction = .light
        XCTAssertEqual(light.brightnessLevel, Float(light.strength))
        XCTAssertEqual(Self.enabled.brightnessLevel, -Float(Self.enabled.strength))

        let fixture = try makeFixture(dimming: light)

        XCTAssertEqual(calls(), [dimmed(fixture, except: 0).mapValues { _ in light.brightnessLevel }])
    }

    func testOrdinaryFocusHandoffMakesOneCallWithTheTwoChangedWindows() throws {
        let fixture = try makeFixture()
        clearCalls()

        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [[fixture.id(0): level, fixture.id(1): 0]])
    }

    func testUnchangedInputsMakeNoCallAndGeometryDoesNotInvalidate() throws {
        let fixture = try makeFixture()
        clearCalls()

        fixture.reconciler.noteSessionStateChanged(.border)
        XCTAssertTrue(fixture.reconciler.inactiveDimmer.isDirty)
        fixture.reconciler.reconcileNow()
        fixture.reconciler.noteInactiveDimmingInvalidation([.workspace, .layout])

        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isDirty)
        XCTAssertEqual(calls(), [])
    }

    func testAppearanceSwitchKeepsTheSameLevels() throws {
        let fixture = try makeFixture()
        clearCalls()

        for dark in [true, false] {
            fixture.controller.refreshEffectiveAppearance(dark: dark)
            fixture.reconciler.reconcileNow()
        }

        XCTAssertEqual(calls(), [])
    }

    func testDisabledDimmingIgnoresInvalidationsAndTouchesNoWindow() throws {
        let fixture = try makeFixture(dimming: nil)

        fixture.reconciler.noteSessionStateChanged(.full)
        fixture.reconciler.noteInactiveDimmingInvalidation([.focus, .fullscreen])

        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isEngaged)
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isDirty)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.records, [])
    }

    func testUnmanagedFocusAndNoFocusPauseDimming() throws {
        let fixture = try makeFixture()
        let unmanaged = WindowToken(pid: Self.pid + 1, windowId: Self.firstWindowId - 1)
        let pauses: [@MainActor () -> Void] = [
            { _ = fixture.manager.recordExternalFocus(pid: unmanaged.pid, windowId: unmanaged.windowId) },
            { _ = fixture.manager.clearNativeFocusOwner() }
        ]
        for pause in pauses {
            clearCalls()
            pause()
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [restored(fixture, except: 0)])

            clearCalls()
            XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[0], in: fixture.workspace))
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        }
    }

    func testOwnedSurfaceFocusKeepsTheLastAppFocusState() throws {
        let fixture = try makeFixture()
        clearCalls()

        XCTAssertTrue(fixture.manager.recordOwnedSurfaceFocus())
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])

        _ = fixture.manager.recordExternalFocus(pid: Self.pid + 1, windowId: Self.firstWindowId - 1)
        fixture.reconciler.reconcileNow()
        clearCalls()
        XCTAssertTrue(fixture.manager.recordOwnedSurfaceFocus())
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
    }

    func testHostedWindowIsNeverDimmedAndItsFocusKeepsTheLastAppWindowBright() throws {
        let fixture = try makeFixture()
        let hosted = WindowToken(pid: getpid(), windowId: Self.firstWindowId + fixture.windows.count)
        let metadata = HostedWindowMetadata(
            appId: HostedWindowMetadata.settingsAppID, title: "Settings", minimumSize: Self.monitorSize
        )
        XCTAssertNotNil(fixture.manager.addHostedWindow(
            token: hosted, metadata: metadata, to: fixture.workspace, initialFrame: fixture.monitor.frame
        ))
        fixture.reconciler.reconcileNow()
        clearCalls()

        XCTAssertTrue(fixture.manager.setManagedFocus(hosted, in: fixture.workspace))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [[fixture.id(0): level, fixture.id(1): 0]])
        XCTAssertFalse(fixture.records.contains(UInt32(hosted.windowId)))
    }

    func testFocusedSheetKeepsItsVerifiedParentBright() throws {
        let fixture = try makeFixture()
        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()
        clearCalls()
        let sheet = WindowToken(pid: Self.pid, windowId: Self.firstWindowId - 1)

        _ = fixture.manager.recordExternalFocus(
            pid: sheet.pid, windowId: sheet.windowId, verifiedManagedParentToken: fixture.windows[1]
        )
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])

        _ = fixture.manager.recordExternalFocus(pid: sheet.pid, windowId: sheet.windowId)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 1)])
    }

    func testNativeFullscreenWindowsAndTheirTransitionsAreRestored() throws {
        let fixture = try makeFixture()
        clearCalls()

        XCTAssertTrue(fixture.manager.requestNativeFullscreenEnter(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [[fixture.id(1): 0]])

        XCTAssertTrue(fixture.manager.markNativeFullscreenSuspended(fixture.windows[2], ownsNativeFocus: false))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [[fixture.id(1): 0], [fixture.id(2): 0]])
    }

    func testRuleExemptAndUtilityWindowsAreNeverDimmed() throws {
        let fixture = try makeFixture()
        let exempt = WindowToken(pid: Self.pid, windowId: Self.firstWindowId + fixture.windows.count)
        let utility = WindowToken(pid: Self.pid, windowId: exempt.windowId + 1)
        let floating = WindowToken(pid: Self.pid, windowId: utility.windowId + 1)
        let tiledUtility = WindowToken(pid: Self.pid, windowId: floating.windowId + 1)
        var effects = ManagedWindowRuleEffects.none
        effects.exemptFromInactiveDimming = true
        _ = fixture.manager.addWindow(
            WindowAdmissionTestSupport.axRef(for: exempt), pid: exempt.pid, windowId: exempt.windowId,
            to: fixture.workspace, ruleEffects: effects
        )
        for (token, subrole, mode) in [
            (utility, kAXFloatingWindowSubrole as String, TrackedWindowMode.floating),
            (floating, kAXStandardWindowSubrole as String, .floating),
            (tiledUtility, kAXSystemFloatingWindowSubrole as String, .tiling)
        ] {
            _ = fixture.manager.addWindow(
                WindowAdmissionTestSupport.axRef(for: token), pid: token.pid, windowId: token.windowId,
                to: fixture.workspace, mode: mode,
                managedReplacementMetadata: ManagedReplacementMetadata(
                    bundleId: nil, workspaceId: fixture.workspace, mode: mode, subrole: subrole
                )
            )
        }
        clearCalls()

        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [[UInt32(floating.windowId): level]])
    }

    func testExcludedDisplayStaysBrightWhileOtherDisplaysDim() throws {
        let fixture = try makeFixture()
        let borders = fixture.controller.settings.borders
        let second = Self.monitor(displayId: Self.displayId + 1, x: fixture.monitor.frame.maxX)
        fixture.manager.applyMonitorConfigurationChange([fixture.monitor, second])
        let name = WorkspaceIDPolicy.lowestUnusedRawID(in: fixture.manager.workspaces.map(\.name))
        fixture.controller.settings.workspaces.configurations.append(
            WorkspaceConfiguration(name: name, monitorAssignment: .specificDisplay(OutputId(from: second)))
        )
        fixture.manager.applySettings()
        let otherWorkspace = try XCTUnwrap(fixture.manager.workspaceId(named: name))
        XCTAssertEqual(fixture.manager.monitorId(for: otherWorkspace), second.id)
        _ = fixture.manager.setActiveWorkspace(otherWorkspace, on: second.id)
        XCTAssertEqual(fixture.manager.activeWorkspace(on: second.id)?.id, otherWorkspace)
        let other = WindowToken(pid: Self.pid, windowId: Self.firstWindowId + fixture.windows.count)
        _ = WindowAdmissionTestSupport.track(other, in: otherWorkspace, controller: fixture.controller)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls().last, [UInt32(other.windowId): level])
        clearCalls()

        MonitorSettingsStore.update(
            MonitorBorderSettings(monitorName: fixture.monitor.name, inactiveWindowDimming: false),
            for: fixture.monitor, in: &borders.monitorOverrides
        )
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 0)])
    }

    func testDisplayOverrideCannotDimWhileTheGlobalSwitchIsOff() throws {
        let fixture = try makeFixture(dimming: nil)
        let borders = fixture.controller.settings.borders
        XCTAssertFalse(borders.inactiveWindowDimming.enabled)
        MonitorSettingsStore.update(
            MonitorBorderSettings(monitorName: fixture.monitor.name, inactiveWindowDimming: true),
            for: fixture.monitor, in: &borders.monitorOverrides
        )
        fixture.controller.borderSettingsChanged()
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isEngaged)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertTrue(fixture.records.isEmpty)

        borders.inactiveWindowDimming = Self.enabled
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])

        clearCalls()
        borders.inactiveWindowDimming.enabled = false
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 0)])
        XCTAssertTrue(fixture.records.isEmpty)
    }

    func testCommandsApplyDimmingDirectionAndStrengthAtOnce() throws {
        let fixture = try makeFixture(dimming: nil)
        XCTAssertEqual(fixture.controller.performInactiveDimming(.toggle), .executed)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])

        clearCalls()
        var light = Self.enabled
        light.direction = .light
        XCTAssertEqual(fixture.controller.performInactiveDimming(.setDirection(.light)), .executed)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 0).mapValues { _ in light.brightnessLevel }])

        clearCalls()
        light.strength = InactiveWindowDimming.strengthRange.upperBound
        XCTAssertEqual(fixture.controller.performInactiveDimming(.setStrength(light.strength)), .executed)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 0).mapValues { _ in light.brightnessLevel }])

        clearCalls()
        XCTAssertEqual(fixture.controller.performInactiveDimming(.set(enabled: false)), .executed)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 0)])
        XCTAssertTrue(fixture.records.isEmpty)
    }

    func testOrdinaryFocusChangeIsFocusOnlyAndTouchesTheTwoWindows() throws {
        let fixture = try makeFixture()
        fixture.ownAllWindows()
        clearCalls()
        let pass = fixture.reconciler.inactiveDimmer.pass

        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[2], in: fixture.workspace))
        XCTAssertTrue(fixture.reconciler.inactiveDimmer.needsFocus)
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.needsEligibility)
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [[fixture.id(0): level, fixture.id(2): 0]])
        XCTAssertEqual(fixture.reconciler.inactiveDimmer.pass, pass)
        XCTAssertEqual(fixture.server.ownerQueries, [])
    }

    func testOnlyVisibleWindowsDimAndWindowsLeavingVisibilityAreRestored() throws {
        let fixture = try makeFixture()
        let other = WindowToken(pid: Self.pid + 1, windowId: Self.firstWindowId + fixture.windows.count)
        _ = WindowAdmissionTestSupport.track(other, in: fixture.workspace, controller: fixture.controller)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls().last, [UInt32(other.windowId): level])
        let hidden = HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .scratchpad)
        let steps: [(@MainActor () -> Void, [UInt32: Float])] = [
            ({ fixture.manager.setHiddenState(hidden, for: fixture.windows[1]) }, [fixture.id(1): 0]),
            ({ _ = fixture.manager.setWindowMinimized(true, token: fixture.windows[2]) }, [fixture.id(2): 0]),
            ({ fixture.manager.setAppHidden(true, pid: other.pid, source: .service) }, [UInt32(other.windowId): 0]),
            ({ fixture.manager.setHiddenState(nil, for: fixture.windows[1]) }, [fixture.id(1): level]),
            ({ _ = fixture.manager.setWindowMinimized(false, token: fixture.windows[2]) }, [fixture.id(2): level]),
            ({ fixture.manager.setAppHidden(false, pid: other.pid, source: .service) }, [UInt32(other.windowId): level])
        ]
        for (change, expected) in steps {
            clearCalls()
            change()
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [expected])
        }
    }

    func testWindowsOnHiddenWorkspacesStayBrightUntilShown() throws {
        let fixture = try makeFixture()
        let other = try XCTUnwrap(fixture.manager.workspaceId(for: "2", createIfMissing: true))
        let parked = WindowToken(pid: Self.pid, windowId: Self.firstWindowId + fixture.windows.count)
        _ = WindowAdmissionTestSupport.track(parked, in: other, controller: fixture.controller)
        clearCalls()
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])

        XCTAssertTrue(fixture.manager.setActiveWorkspace(other, on: fixture.monitor.id))
        fixture.reconciler.reconcileNow()

        var expected = restored(fixture, except: 0)
        expected[UInt32(parked.windowId)] = level
        XCTAssertEqual(calls(), [expected])
    }

    func testDisplayShowingANativeFullscreenSpaceIsExcludedOnTopologyChanges() throws {
        let fixture = try makeFixture()
        let display = try XCTUnwrap(fixture.monitor.displayUUID)
        let desktop = Self.desktopSpace
        let fullscreen = desktop + 1
        var topology = SpaceTopology(
            displays: [.init(displayIdentifier: display, spaceIds: [desktop, fullscreen], currentSpaceId: desktop)],
            activeSpaceId: desktop,
            fullscreenSpaceIds: [fullscreen]
        )
        fixture.manager.commitSpaceTopology(topology)
        fixture.reconciler.reconcileNow()

        for (space, expected) in [(fullscreen, restored(fixture, except: 0)), (desktop, dimmed(fixture, except: 0))] {
            clearCalls()
            topology.displays[0].currentSpaceId = space
            topology.activeSpaceId = space
            fixture.manager.commitSpaceTopology(topology)
            XCTAssertTrue(fixture.reconciler.inactiveDimmer.needsEligibility)
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [expected])
        }
    }

    func testFocusedNativeFullscreenWindowKeepsOtherWindowsDimmed() throws {
        let fixture = try makeFixture()
        clearCalls()

        XCTAssertTrue(fixture.manager.markNativeFullscreenSuspended(fixture.windows[1]))
        XCTAssertEqual(fixture.manager.activeNativeFullscreenFocusOwnerToken, fixture.windows[1])
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [[fixture.id(0): level, fixture.id(1): 0]])
    }

    func testFocusedModalSurfaceKeepsItsParentBrightWithoutBorderContinuity() throws {
        let fixture = try makeFixture()
        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()
        clearCalls()
        let sheet = WindowToken(pid: Self.pid, windowId: Self.firstWindowId - 1)

        _ = fixture.manager.recordExternalFocus(
            pid: sheet.pid, windowId: sheet.windowId, modalParentToken: fixture.windows[1]
        )
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.manager.externalFocusIdentity?.modalParentToken, fixture.windows[1])
        XCTAssertNil(fixture.manager.externalFocusIdentity?.verifiedManagedParentToken)
        XCTAssertNil(fixture.manager.borderFocusToken)

        XCTAssertNotNil(fixture.manager.removeWindow(
            pid: fixture.windows[1].pid,
            windowId: fixture.windows[1].windowId
        ))
        XCTAssertNil(fixture.manager.externalFocusIdentity?.modalParentToken)
    }

    func testFocusedSystemModalSheetKeepsItsParentBrightThroughActivation() throws {
        for rejected in [false, true] {
            let fixture = try makeFixture()
            let parent = fixture.windows[1]
            XCTAssertTrue(fixture.manager.setManagedFocus(parent, in: fixture.workspace))
            fixture.reconciler.reconcileNow()
            clearCalls()
            let sheet = WindowToken(pid: parent.pid, windowId: Self.firstWindowId - 1)
            let sheetInfo = WindowServerInfo(
                id: UInt32(sheet.windowId), pid: sheet.pid, level: 0, frame: .zero, parentId: UInt32(parent.windowId)
            )
            let handler = fixture.controller.axEventHandler
            handler.windowInfoProvider = { windowId in
                switch Int(windowId) {
                case sheet.windowId: sheetInfo
                case parent.windowId: WindowServerInfo(id: windowId, pid: parent.pid, level: 0, frame: .zero)
                default: nil
                }
            }
            handler.frontmostApplicationPIDProvider = { sheet.pid }
            if rejected {
                let evaluation = fixture.controller.evaluateWindowDisposition(
                    token: sheet,
                    evidence: AXWindowDecisionEvidence(facts: Self.sheetFacts, sizeConstraints: .unconstrained),
                    appFullscreen: false,
                    windowInfo: sheetInfo,
                    admissionGeometry: WindowAdmissionGeometryEvidence(isSizeSettable: false, frame: .zero)
                )
                XCTAssertEqual(evaluation.decision.disposition, .unmanaged)
                fixture.controller.windowDispositionEvaluationForTests = { _ in evaluation }
            }

            handler.handleActivationFactsResolved(ActivationFacts(
                pid: sheet.pid, source: .focusedWindowChanged, origin: .external,
                observationGeneration: 0, requestedAtSeq: EventIntake.currentSeq(),
                focusedWindow: FocusedWindowFact(
                    axRef: WindowAdmissionTestSupport.axRef(for: sheet), isFullscreen: false, isSystemModalSurface: true
                )
            ))

            XCTAssertEqual(fixture.manager.externalFocusToken, sheet, "rejected: \(rejected)")
            XCTAssertEqual(fixture.manager.externalFocusIdentity?.modalParentToken, parent, "rejected: \(rejected)")
            XCTAssertNil(fixture.manager.borderFocusToken)
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [], "rejected: \(rejected)")
        }
    }

    func testEnablingWhileOmniWMIsFocusedSeedsFromCommittedFocusAndRevalidatesIt() throws {
        let scratchpad = HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .scratchpad)
        let departures: [(String, @MainActor (DimmingFixture) -> Void)] = [
            ("removed", { _ = $0.manager.removeWindow(pid: $0.windows[0].pid, windowId: $0.windows[0].windowId) }),
            ("minimized", { _ = $0.manager.setWindowMinimized(true, token: $0.windows[0]) }),
            ("hidden", { $0.manager.setHiddenState(scratchpad, for: $0.windows[0]) })
        ]
        for (name, depart) in departures {
            let fixture = try makeFixture(dimming: nil)
            XCTAssertTrue(fixture.manager.recordOwnedSurfaceFocus())
            XCTAssertEqual(fixture.manager.selectedManagedToken, fixture.windows[0])

            XCTAssertEqual(fixture.controller.performInactiveDimming(.set(enabled: true)), .executed)
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [dimmed(fixture, except: 0)], name)

            clearCalls()
            depart(fixture)
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [restored(fixture, except: 0)], name)
        }
    }

    func testEarlyRecoveryRestoresVerifiedRecordsAndKeepsTheRestJournaled() throws {
        let fixture = try makeFixture(dimming: nil)
        let live = record(fixture.id(1), pid: fixture.windows[1].pid)
        let gone = record(UInt32(Self.firstWindowId - 1), pid: Self.pid)
        fixture.runtimeState.inactiveDimmingRecords = [gone, live]
        fixture.server.owners = [live.windowId: live.pid]
        let system = fixture.server.system(brightness: recordBrightness)

        fixture.server.ownersAvailable = false
        InactiveWindowDimmer.recover(fixture.runtimeState, system: system)
        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [gone, live])

        fixture.server.ownersAvailable = true
        InactiveWindowDimmer.recover(fixture.runtimeState, system: system)
        XCTAssertEqual(calls(), [[live.windowId: 0]])
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [])
    }

    func testFailedStartLookupKeepsTheRecordUntilARetryVerifiesIt() throws {
        let fixture = try makeFixture(dimming: nil)
        let dimmedWindow = record(fixture.id(1), pid: fixture.windows[1].pid)
        fixture.runtimeState.inactiveDimmingRecords = [dimmedWindow]
        fixture.ownAllWindows()
        processStarts.withLock { $0[dimmedWindow.pid] = InactiveDimmingSystem.unknownProcessStart }

        fixture.reconciler.replayInactiveDimmingRecords()
        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [dimmedWindow])

        fixture.reconciler.noteInactiveDimmingInvalidation([.workspace, .layout, .focus])
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [dimmedWindow])

        processStarts.withLock { $0[dimmedWindow.pid] = dimmedWindow.start }
        fixture.reconciler.retryInactiveDimmingRestores()
        XCTAssertEqual(calls(), [[dimmedWindow.windowId: 0]])
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [])
    }

    func testWindowsDimOnlyAfterTheirOwnerStartTimeIsVerified() throws {
        let fixture = try makeFixture(dimming: nil)
        processStarts.withLock { $0[Self.pid] = InactiveDimmingSystem.unknownProcessStart }
        fixture.controller.settings.borders.inactiveWindowDimming = Self.enabled
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])

        processStarts.withLock { $0[Self.pid] = launchStart }
        fixture.reconciler.noteInactiveDimmingInvalidation([.workspace, .layout, .focus])
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        XCTAssertEqual(
            Set(fixture.runtimeState.inactiveDimmingRecords.map(\.start)), [launchStart]
        )
    }

    func testUnverifiedLaunchRecordsStayJournaledAndAreRestoredOnServiceStartOrWake() throws {
        for wakes in [false, true] {
            let fixture = try makeFixture(dimming: nil)
            let unmanaged = record(UInt32(Self.firstWindowId - 1), pid: Self.pid)
            fixture.runtimeState.inactiveDimmingRecords = [unmanaged]
            fixture.server.ownersAvailable = false

            fixture.reconciler.replayInactiveDimmingRecords()
            XCTAssertEqual(calls(), [])
            XCTAssertEqual(fixture.records, [unmanaged.windowId])

            fixture.controller.settings.borders.inactiveWindowDimming = Self.enabled
            fixture.controller.borderSettingsChanged()
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
            XCTAssertTrue(fixture.records.contains(unmanaged.windowId))

            clearCalls()
            fixture.server.ownersAvailable = true
            fixture.server.owners[unmanaged.windowId] = unmanaged.pid
            if wakes {
                _ = fixture.manager.recordReconcileEvent(.systemWake(source: .service))
                fixture.reconciler.reconcileNow()
            } else {
                fixture.reconciler.retryInactiveDimmingRestores()
            }
            XCTAssertEqual(calls(), [[unmanaged.windowId: 0]], "wakes: \(wakes)")
            XCTAssertFalse(fixture.records.contains(unmanaged.windowId))
        }
    }

    func testOverviewSuspendsDimmingAndReappliesOnClose() throws {
        let fixture = try makeFixture()
        fixture.controller.motionPolicy.animationsEnabled = false
        clearCalls()
        defer {
            if fixture.controller.isOverviewOpen() { fixture.controller.toggleOverview() }
            fixture.controller.windowActionHandler.invalidateOverviewDeferredActionsForServiceStop()
        }

        fixture.controller.toggleOverview()
        XCTAssertTrue(fixture.controller.isOverviewOpen())
        XCTAssertEqual(calls(), [restored(fixture, except: 0)])
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 0)])

        fixture.controller.toggleOverview()
        XCTAssertFalse(fixture.controller.isOverviewOpen())
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [restored(fixture, except: 0), dimmed(fixture, except: 0)])
    }

    func testOverviewCloseReappliesFromTheCommittedSelection() throws {
        let fixture = try makeFixture()
        fixture.controller.motionPolicy.animationsEnabled = false
        defer {
            if fixture.controller.isOverviewOpen() { fixture.controller.toggleOverview() }
            fixture.controller.windowActionHandler.invalidateOverviewDeferredActionsForServiceStop()
        }
        XCTAssertTrue(fixture.manager.recordOwnedSurfaceFocus())
        fixture.reconciler.reconcileNow()
        fixture.controller.toggleOverview()
        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[2], in: fixture.workspace))
        XCTAssertTrue(fixture.manager.recordOwnedSurfaceFocus())
        fixture.reconciler.reconcileNow()
        clearCalls()

        fixture.controller.toggleOverview()
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [dimmed(fixture, except: 2)])
    }

    func testMetadataTurningUtilityRestoresTheWindowWhileTitleChangesStayFocusOnly() throws {
        let fixture = try makeFixture()
        clearCalls()
        let pass = fixture.reconciler.inactiveDimmer.pass
        var metadata = ManagedReplacementMetadata(
            bundleId: nil, workspaceId: fixture.workspace, mode: .tiling, subrole: kAXStandardWindowSubrole as String
        )

        XCTAssertTrue(fixture.manager.setManagedReplacementMetadata(metadata, for: fixture.windows[1]))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertEqual(fixture.reconciler.inactiveDimmer.pass, pass)

        metadata.subrole = kAXFloatingWindowSubrole as String
        XCTAssertTrue(fixture.manager.setManagedReplacementMetadata(metadata, for: fixture.windows[1]))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [[fixture.id(1): 0]])
    }

    func testUtilityChangeWithDimmingOffRidesTheMetadataInvalidation() throws {
        let fixture = try makeFixture(dimming: nil)
        var metadata = ManagedReplacementMetadata(
            bundleId: nil, workspaceId: fixture.workspace, mode: .tiling, subrole: kAXStandardWindowSubrole as String
        )
        XCTAssertTrue(fixture.manager.setManagedReplacementMetadata(metadata, for: fixture.windows[1]))
        let forward = fixture.manager.onRuntimeInvalidation
        var invalidations: [InvalidationDomain] = []
        fixture.manager.onRuntimeInvalidation = { workspaceId, domains, scope in
            invalidations.append(domains)
            forward?(workspaceId, domains, scope)
        }

        metadata.title = "Renamed"
        XCTAssertTrue(fixture.manager.setManagedReplacementMetadata(metadata, for: fixture.windows[1]))
        let titleChange = invalidations
        invalidations.removeAll()
        metadata.subrole = kAXFloatingWindowSubrole as String
        XCTAssertTrue(fixture.manager.setManagedReplacementMetadata(metadata, for: fixture.windows[1]))

        XCTAssertEqual(invalidations.count, titleChange.count)
        XCTAssertEqual(invalidations.filter { $0.contains(.windowRole) }, [[.focus, .windowRole]])
        XCTAssertFalse(titleChange.contains { $0.contains(.windowRole) })
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isDirty)
    }

    func testEnablingLeavesAFocusedNonModalChildPaused() throws {
        let fixture = try makeFixture(dimming: nil)
        let parent = fixture.windows[1]
        XCTAssertTrue(fixture.manager.setManagedFocus(parent, in: fixture.workspace))
        let child = WindowToken(pid: parent.pid, windowId: Self.firstWindowId - 1)
        var parentLookups = 0
        var parentAvailable = false
        let handler = fixture.controller.axEventHandler
        handler.windowInfoProvider = { windowId in
            switch Int(windowId) {
            case child.windowId:
                return WindowServerInfo(
                    id: windowId, pid: child.pid, level: 0, frame: .zero, parentId: UInt32(parent.windowId)
                )
            case parent.windowId:
                parentLookups += 1
                return parentAvailable ? WindowServerInfo(id: windowId, pid: parent.pid, level: 0, frame: .zero) : nil
            default:
                return nil
            }
        }
        handler.frontmostApplicationPIDProvider = { child.pid }
        handler.handleActivationFactsResolved(ActivationFacts(
            pid: child.pid, source: .focusedWindowChanged, origin: .external,
            observationGeneration: 0, requestedAtSeq: EventIntake.currentSeq(),
            focusedWindow: FocusedWindowFact(
                axRef: WindowAdmissionTestSupport.axRef(for: child), isFullscreen: false, isSystemModalSurface: false
            )
        ))
        XCTAssertEqual(fixture.manager.externalFocusToken, child)
        XCTAssertNil(fixture.manager.externalFocusIdentity?.parentToken)
        XCTAssertNil(fixture.manager.systemModalFocusToken)
        let lookups = parentLookups
        parentAvailable = true

        XCTAssertEqual(fixture.controller.performInactiveDimming(.set(enabled: true)), .executed)
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(parentLookups, lookups)
        XCTAssertNil(fixture.manager.externalFocusIdentity?.parentToken)
        XCTAssertEqual(calls(), [])
    }

    func testModalParentIsVerifiedOnlyWhileDimmingWantsIt() throws {
        let fixture = try makeFixture(dimming: nil)
        let parent = fixture.windows[1]
        XCTAssertTrue(fixture.manager.setManagedFocus(parent, in: fixture.workspace))
        let sheet = WindowToken(pid: parent.pid, windowId: Self.firstWindowId - 1)
        var parentQueries = 0
        let handler = fixture.controller.axEventHandler
        handler.windowInfoProvider = { windowId in
            switch Int(windowId) {
            case sheet.windowId:
                return WindowServerInfo(
                    id: windowId, pid: sheet.pid, level: 0, frame: .zero, parentId: UInt32(parent.windowId)
                )
            case parent.windowId:
                parentQueries += 1
                return WindowServerInfo(id: windowId, pid: parent.pid, level: 0, frame: .zero)
            default:
                return nil
            }
        }
        handler.frontmostApplicationPIDProvider = { sheet.pid }

        handler.handleActivationFactsResolved(ActivationFacts(
            pid: sheet.pid, source: .focusedWindowChanged, origin: .external,
            observationGeneration: 0, requestedAtSeq: EventIntake.currentSeq(),
            focusedWindow: FocusedWindowFact(
                axRef: WindowAdmissionTestSupport.axRef(for: sheet), isFullscreen: false, isSystemModalSurface: true
            )
        ))
        XCTAssertEqual(fixture.manager.externalFocusToken, sheet)
        XCTAssertNil(fixture.manager.externalFocusIdentity?.parentToken)
        XCTAssertEqual(parentQueries, 0)

        XCTAssertEqual(fixture.controller.performInactiveDimming(.set(enabled: true)), .executed)
        XCTAssertEqual(parentQueries, 1)
        XCTAssertEqual(fixture.manager.externalFocusIdentity?.modalParentToken, parent)
        XCTAssertNil(fixture.manager.borderFocusToken)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 1)])
    }

    func testWorkspaceSlidesFreezeDimmingUntilSettled() throws {
        let fixture = try makeFixture()
        let swipe = fixture.controller.layoutRefreshController.workspaceSwipe
        defer { fixture.controller.layoutRefreshController.resetState() }
        let destinationId = try XCTUnwrap(fixture.manager.workspaceId(for: "2", createIfMissing: true))
        let source = WorkspaceSwipePresentation.Workspace(id: fixture.workspace, items: [])
        let destination = WorkspaceSwipePresentation.Workspace(id: destinationId, items: [])
        let flight = WorkspaceSwipePresentation.Flight(
            preparation: .init(
                monitor: fixture.monitor, frame: fixture.monitor.visibleFrame,
                source: source, previous: nil, next: destination
            ),
            destination: destination, axis: .vertical, cumulative: .zero, isNext: true, timestamp: .zero,
            recognitionMovement: nil
        )
        swipe.install(flight, after: nil)
        clearCalls()

        XCTAssertTrue(fixture.manager.setManagedFocus(fixture.windows[1], in: fixture.workspace))
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [])
        XCTAssertTrue(fixture.reconciler.inactiveDimmer.isDirty)

        swipe.cancel(flight, reason: "superseded", settlingFocus: false)
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [[fixture.id(0): level, fixture.id(1): 0]])
    }

    func testDisablingAndTeardownRestoreEveryDimmedWindowAndClearRecords() throws {
        for teardown in [false, true] {
            let fixture = try makeFixture()
            fixture.ownAllWindows()
            clearCalls()

            if teardown {
                fixture.reconciler.cleanup()
            } else {
                fixture.controller.settings.borders.inactiveWindowDimming.enabled = false
                fixture.controller.borderSettingsChanged()
                fixture.reconciler.reconcileNow()
            }

            XCTAssertEqual(calls(), [restored(fixture, except: 0)])
            XCTAssertEqual(fixture.records, [])
            XCTAssertEqual(fixture.reconciler.inactiveDimmer.isEngaged, teardown)
        }
    }

    func testRemovedWindowIsRestoredOnlyWhileTheSameWindowStillExists() throws {
        for stillExists in [false, true] {
            let fixture = try makeFixture()
            clearCalls()
            if stillExists { fixture.ownAllWindows() }

            XCTAssertNotNil(fixture.manager.removeWindow(
                pid: fixture.windows[2].pid,
                windowId: fixture.windows[2].windowId
            ))
            fixture.reconciler.reconcileNow()

            XCTAssertEqual(fixture.server.ownerQueries, [[fixture.id(2)]])
            XCTAssertEqual(calls(), stillExists ? [[fixture.id(2): 0]] : [])
            XCTAssertFalse(fixture.records.contains(fixture.id(2)))
        }
    }

    func testRecordsArePersistedBeforeTheFirstNonzeroWrite() throws {
        let fixture = try makeFixture()

        let events = dimmingEvents.withLock { $0 }
        let firstWrite = try XCTUnwrap(events.firstIndex { if case .wrote = $0 { true } else { false } })
        XCTAssertEqual(events[firstWrite], .wrote(dimmed(fixture, except: 0)))
        XCTAssertTrue(events[..<firstWrite].contains(.saved(Set(fixture.windows.indices.map(fixture.id)))))
    }

    func testDeferredRecordSaveHoldsDimmingUntilTheRecordsAreOnDisk() async throws {
        let fixture = try makeFixture(deferSaves: true)

        XCTAssertEqual(calls(), [])
        XCTAssertTrue(fixture.reconciler.inactiveDimmer.isAwaitingRecords)

        try await XCTUnwrap(fixture.reconciler.inactiveDimmer.recordsSave).value
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        let saved = try JSONDecoder().decode(RuntimeState.self, from: Data(contentsOf: fixture.runtimeState.fileURL))
        XCTAssertEqual(Set(saved.inactiveDimmingRecords?.map(\.windowId) ?? []), fixture.records)
    }

    func testParkedWindowStaysJournaledAndDimsAtOnceWhenRevealed() async throws {
        let fixture = try makeFixture(deferSaves: true)
        try await XCTUnwrap(fixture.reconciler.inactiveDimmer.recordsSave).value
        fixture.reconciler.reconcileNow()
        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        let parked = HiddenState(proportionalPosition: .zero, referenceMonitorId: nil, reason: .layoutTransient(.right))

        for (state, expected) in [(parked, 0), (nil, level)] {
            clearCalls()
            fixture.manager.setHiddenState(state, for: fixture.windows[1])
            fixture.reconciler.reconcileNow()
            XCTAssertEqual(calls(), [[fixture.id(1): expected]])
            XCTAssertTrue(fixture.records.contains(fixture.id(1)))
            XCTAssertFalse(fixture.reconciler.inactiveDimmer.isAwaitingRecords)
        }
    }

    func testFailedRecordSaveKeepsWindowsBrightAndIsReported() async throws {
        let fixture = try makeFixture(deferSaves: true)
        recordSavesFail.withLock { $0 = true }
        let failures = fixture.reconciler.inactiveDimmer.failureCount

        try await XCTUnwrap(fixture.reconciler.inactiveDimmer.recordsSave).value
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [])
        XCTAssertTrue(fixture.reconciler.inactiveDimmer.isAwaitingRecords)
        XCTAssertEqual(fixture.reconciler.inactiveDimmer.failureCount, failures + 1)
        XCTAssertTrue(FallbackFiringRecorder.shared.dump().contains("inactiveDimming.recordsUnsaved"))
    }

    func testLaunchReplayRestoresVerifiedRecordsEvenWhenDimmingIsOff() throws {
        let fixture = try makeFixture(dimming: nil)
        processStarts.withLock { $0[Self.pid] = launchStart }
        let live = record(fixture.id(1), pid: fixture.windows[1].pid)
        let reused = record(fixture.id(2), pid: fixture.windows[2].pid + 1)
        let gone = record(UInt32(Self.firstWindowId - 1), pid: Self.pid)
        let relaunched = InactiveDimmingRecord(
            windowId: fixture.id(0), pid: fixture.windows[0].pid, start: launchStart &+ 1
        )
        fixture.runtimeState.inactiveDimmingRecords = [live, reused, gone, relaunched]
        fixture.ownAllWindows()

        fixture.reconciler.replayInactiveDimmingRecords()

        XCTAssertEqual(
            fixture.server.ownerQueries, [[live.windowId, reused.windowId, gone.windowId, relaunched.windowId]]
        )
        XCTAssertEqual(calls(), [[live.windowId: 0]])
        XCTAssertEqual(fixture.records, [])
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isEngaged)
    }

    func testFailedBatchKeepsUncertainRecordsAndRetries() throws {
        let fixture = try makeFixture()
        let failures = fixture.reconciler.inactiveDimmer.failureCount
        brightnessResult.withLock { $0 = .failure }
        clearCalls()

        fixture.controller.settings.borders.inactiveWindowDimming.enabled = false
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [restored(fixture, except: 0)])
        XCTAssertEqual(fixture.reconciler.inactiveDimmer.failureCount, failures + 1)
        XCTAssertTrue(
            FallbackFiringRecorder.shared.dump().contains("SLSSetWindowListBrightness.error\(CGError.failure.rawValue)")
        )
        XCTAssertEqual(fixture.records, Set(restored(fixture, except: 0).keys))

        brightnessResult.withLock { $0 = .success }
        fixture.reconciler.noteSessionStateChanged(.border)
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [restored(fixture, except: 0), restored(fixture, except: 0)])
        XCTAssertEqual(fixture.records, [])
        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isEngaged)
    }

    func testReusedWindowIdReplacesTheStaleRecord() throws {
        let fixture = try makeFixture(dimming: nil)
        let stale = record(fixture.id(1), pid: fixture.windows[1].pid + 1)
        fixture.runtimeState.inactiveDimmingRecords = [stale]
        fixture.server.owners = [stale.windowId: stale.pid]
        brightnessResult.withLock { $0 = .failure }
        fixture.reconciler.replayInactiveDimmingRecords()
        XCTAssertEqual(fixture.runtimeState.inactiveDimmingRecords, [stale])
        brightnessResult.withLock { $0 = .success }
        let start = launchStart &+ 2
        processStarts.withLock { $0[fixture.windows[1].pid] = start }
        clearCalls()

        fixture.controller.settings.borders.inactiveWindowDimming = Self.enabled
        fixture.controller.borderSettingsChanged()
        fixture.reconciler.reconcileNow()

        XCTAssertEqual(calls(), [dimmed(fixture, except: 0)])
        XCTAssertEqual(
            fixture.runtimeState.inactiveDimmingRecords.first { $0.windowId == stale.windowId },
            InactiveDimmingRecord(windowId: stale.windowId, pid: fixture.windows[1].pid, start: start)
        )
    }

    func testMissingSymbolLeavesWindowsUntouched() throws {
        let fixture = try makeFixture(brightness: nil)

        XCTAssertFalse(fixture.reconciler.inactiveDimmer.isEngaged)
        XCTAssertEqual(fixture.records, [])
        XCTAssertTrue(FallbackFiringRecorder.shared.dump().contains("SLSSetWindowListBrightness.missing"))
    }
}
