// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Foundation
@testable import OmniWM
import XCTest

extension CGRect {
    var unsizedAtCenter: CGRect {
        CGRect(x: midX, y: midY, width: 1, height: 1)
    }
}

@MainActor
final class NiriInitialPlacementFixture {
    struct Window {
        let token: WindowToken
        let axRef: AXWindowRef
        let info: WindowServerInfo
        let decisionEvidence: AXWindowDecisionEvidence
        let geometry: WindowAdmissionGeometryEvidence
        let fullscreen: Bool

        var windowId: UInt32 {
            UInt32(token.windowId)
        }

        func reporting(serverFrame: CGRect, axFrame: CGRect? = nil) -> Window {
            Window(
                token: token, axRef: axRef,
                info: WindowServerInfo(id: info.id, pid: info.pid, level: info.level, frame: serverFrame),
                decisionEvidence: decisionEvidence,
                geometry: axFrame.map { .init(isSizeSettable: geometry.isSizeSettable, frame: $0) } ?? geometry,
                fullscreen: fullscreen
            )
        }
    }

    enum AdmissionRoute: CaseIterable {
        case create
        case focused
        case rescan
    }

    static let primaryName = "1"
    static let secondaryName = "2"
    static let unconfiguredWorkspaceName = "80"

    let base: NiriGatherFixture
    let script: ConfigScriptWindowFixture
    let primary: Monitor
    let secondary: Monitor
    private var staged: [UInt32: Window] = [:]
    private var nextWindowId = 881_000
    private var nextDisplayId: CGDirectDisplayID = 531_012

    var controller: WMController {
        base.controller
    }

    var manager: WorkspaceManager {
        base.manager
    }

    var handler: AXEventHandler {
        controller.axEventHandler
    }

    var engine: NiriLayoutEngine {
        base.engine
    }

    var source: WorkspaceDescriptor.ID {
        base.workspace(Self.primaryName)
    }

    var destination: WorkspaceDescriptor.ID {
        base.workspace(Self.secondaryName)
    }

    init(
        orientation: Monitor.Orientation = .horizontal, layout: LayoutType = .niri,
        bootRestoreCatalog: PersistedWindowRestoreCatalog? = nil
    ) throws {
        let longSide: CGFloat = 1_400
        let shortSide: CGFloat = 950
        let size = orientation == .horizontal
            ? CGSize(width: longSide, height: shortSide)
            : CGSize(width: shortSide, height: longSide)
        primary = Self.monitor(531_010, frame: CGRect(origin: .zero, size: size), isMain: true)
        secondary = Self.monitor(
            531_011, frame: CGRect(origin: CGPoint(x: size.width, y: 0), size: size), isMain: false
        )
        base = try NiriGatherFixture(
            prefix: "InitialPlacement",
            monitors: [primary, secondary],
            workspaces: [
                .init(name: Self.primaryName, layoutType: layout, monitor: primary),
                .init(name: Self.secondaryName, monitor: secondary)
            ],
            bootRestoreCatalog: bootRestoreCatalog
        )
        script = ConfigScriptWindowFixture(base: base)
        script.script.onRulesChanged = { [weak controller = base.controller] in controller?.updateAppRules() }

        configureLayout(orientation)
        installAdmissionFacts()
    }

    private func configureLayout(_ orientation: Monitor.Orientation) {
        controller.settings.borders.enabled = false
        controller.settings.island.enabled = false
        controller.settings.niri.centerFocusedColumn = .never
        controller.settings.niri.defaultContainerPrimarySpan = 1.0 / 3
        controller.settings.niri.fitToVisibleContainerCount = false
        controller.settings.niri.shrinkToFit = false
        controller.settings.niri.singleWindowFit = SingleWindowFit(mode: .containerPrimarySpan)
        controller.settings.monitors.updateOrientationSettings(
            MonitorOrientationSettings(
                monitorName: primary.name, monitorDisplayId: primary.displayId, orientation: orientation
            ),
            for: primary
        )
        base.handler.syncMonitorsToNiriEngine()
        controller.motionPolicy.animationsEnabled = false
        _ = manager.setActiveWorkspace(source, on: primary.id)
        _ = manager.setActiveWorkspace(destination, on: secondary.id)
        _ = manager.focusWorkspace(id: source)
        controller.layoutRefreshController.resetState()
        controller.layoutRefreshController.layoutState.backingScaleByDisplay = [
            primary.displayId: primary.backingScale,
            secondary.displayId: secondary.backingScale
        ]
        controller.layoutRefreshController.layoutState.hasCompletedInitialRefresh = true
        controller.layoutRefreshController.layoutState.isRefreshSuspendedForLockScreen = true
    }

    private func installAdmissionFacts() {
        handler.windowSubscriptionProvider = { _ in true }
        handler.frontmostApplicationPIDProvider = { nil }
        handler.applicationIsTerminatedProvider = { _ in false }
        handler.windowInfoProvider = { [weak self] in self?.staged[$0]?.info }
        handler.windowInfoBatchProvider = { [weak self] ids in
            ids.reduce(into: [:]) { $0[$1] = self?.staged[$1]?.info }
        }
        handler.lifecycleQueries.query = { [weak self] in self?.staged[$0]?.info }
        controller.windowDispositionEvaluationForTests = { [weak self] token in
            guard let self, let window = staged[UInt32(token.windowId)] else { return nil }
            return controller.evaluateWindowDisposition(
                token: token, evidence: window.decisionEvidence, appFullscreen: window.fullscreen,
                windowInfo: window.info, admissionGeometry: window.geometry
            )
        }
    }

    private static func monitor(_ id: UInt32, frame: CGRect, isMain: Bool) -> Monitor {
        Monitor(
            id: .init(displayId: id), displayId: id, frame: frame, visibleFrame: frame,
            hasNotch: false, name: "Placement Display \(id)", isMain: isMain
        )
    }

    func display(named name: String, leftOf neighbor: Monitor, displayUUID: String? = nil) -> Monitor {
        defer { nextDisplayId += 1 }
        let frame = neighbor.frame.offsetBy(dx: -neighbor.frame.width, dy: 0)
        return Monitor(
            id: .init(displayId: nextDisplayId), displayId: nextDisplayId, frame: frame, visibleFrame: frame,
            hasNotch: false, name: name, displayUUID: displayUUID, isMain: false
        )
    }

    func stop() {
        script.script.stop()
        handler.cancelLifecycleQueries()
        handler.resetCreatePlacementContextState()
        controller.layoutRefreshController.resetState()
        controller.axManager.cleanup()
    }

    func window(
        on monitor: Monitor? = nil,
        pid: pid_t? = nil,
        bundleId: String? = nil,
        subrole: String = kAXStandardWindowSubrole as String,
        fullscreen: Bool = false
    ) -> Window {
        let windowId = nextWindowId
        nextWindowId += 1
        let token = WindowToken(pid: pid ?? pid_t(windowId), windowId: windowId)
        let visible = (monitor ?? primary).visibleFrame
        let frame = visible.insetBy(dx: visible.width / 4, dy: visible.height / 4)
        let info = WindowServerInfo(
            id: UInt32(windowId), pid: token.pid, level: 0,
            frame: ScreenCoordinateSpace.toWindowServer(rect: frame)
        )
        let facts = AXWindowFacts(
            role: kAXWindowRole as String, subrole: subrole,
            title: "Window \(windowId)", hasCloseButton: true, hasFullscreenButton: true,
            fullscreenButtonEnabled: true, hasZoomButton: true, hasMinimizeButton: true,
            appPolicy: .regular, bundleId: bundleId ?? "org.omniwm.fixture.\(windowId)",
            attributeFetchSucceeded: true
        )
        let axRef = WindowAdmissionTestSupport.axRef(for: token)
        let evidence = AXWindowDecisionEvidence(facts: facts, sizeConstraints: .unconstrained)
        return Window(
            token: token, axRef: axRef, info: info, decisionEvidence: evidence,
            geometry: .init(isSizeSettable: true, frame: frame), fullscreen: fullscreen
        )
    }

    func beginCreate(_ window: Window, viaCGSEvent: Bool = false) {
        captureCreate(window, viaCGSEvent: viaCGSEvent)
        handler.processCreatedWindow(
            windowId: window.windowId,
            fallbackToken: window.token,
            fallbackAXRef: window.axRef
        )
    }

    func stage(_ window: Window) {
        staged[window.windowId] = window
    }

    func captureCreate(_ window: Window, viaCGSEvent: Bool = false) {
        stage(window)
        if viaCGSEvent {
            let refresh = controller.layoutRefreshController
            refresh.layoutState.activeFullEnumerationCount += 1
            defer { refresh.layoutState.activeFullEnumerationCount -= 1 }
            handler.handleCGSEvent(.created(windowId: window.windowId, spaceId: 0))
        } else {
            handler.captureCreatePlacementContext(windowId: window.windowId, spaceId: 0)
        }
        XCTAssertNotNil(handler.pendingCreatePlacementContext(for: window.token.windowId))
    }

    func admit(_ window: Window, viaCGSEvent: Bool = false) async {
        beginCreate(window, viaCGSEvent: viaCGSEvent)
        await finishCreates()
        XCTAssertNotNil(manager.entry(for: window.token))
    }

    func finishCreates() async {
        let completion = handler.lifecycleQueries.task
        XCTAssertNotNil(completion)
        await completion?.value
        XCTAssertNil(handler.lifecycleQueries.task)
    }

    func prepareLiveAdmission(_ window: Window) throws -> AXEventHandler.PreparedCreate {
        captureCreate(window)
        let outcome = handler.prepareCreateCandidate(
            windowId: window.windowId, windowInfo: window.info, fallbackToken: window.token,
            fallbackAXRef: window.axRef,
            createPlacementContext: handler.pendingCreatePlacementContext(for: window.token.windowId)
        )
        let prepared: AXEventHandler.PreparedCreate? = switch outcome {
        case let .prepared(candidate): candidate
        default: nil
        }
        return try XCTUnwrap(prepared, "Expected a prepared create. Got \(outcome).")
    }

    func finishViaFocus(_ window: Window) {
        let focusedWindow = FocusedWindowFact(axRef: window.axRef, isFullscreen: false, isSystemModalSurface: false)
        let facts = ActivationFacts(
            pid: window.token.pid, source: .workspaceDidActivateApplication, origin: .external,
            observationGeneration: 0, requestedAtSeq: EventIntake.currentSeq(), focusedWindow: focusedWindow
        )
        let attempt = handler.admitFocusedWindowBeforeExternalFocusFallback(
            identity: .init(token: window.token, axRef: window.axRef), facts: facts,
            requestDisposition: .unrelatedNoRequest, appFullscreen: false, verifiesSelectedParent: false
        )
        XCTAssertEqual(attempt, .handled)
        XCTAssertNotNil(manager.entry(for: window.token))
    }

    func finishViaRescan(_ window: Window) {
        stage(window)
        let evidence = window.decisionEvidence
        let candidate = FullRescanWindowCandidate(
            enumeratedWindow: AXEnumeratedWindow(
                axRef: window.axRef, axPid: window.token.pid,
                role: evidence.facts.role, subrole: evidence.facts.subrole,
                admissionGeometry: window.geometry, fullscreenAttribute: window.fullscreen,
                minimizedAttribute: false, decisionEvidence: evidence
            ),
            logicalPID: window.token.pid, windowServerInfo: window.info,
            windowServerOwnerPID: window.token.pid, enumerationRoute: .persistent
        )
        let snapshot = AXManager.FullRescanEnumerationSnapshot(
            windows: [candidate], successfullyEnumeratedPIDs: [candidate.pid], failedPIDs: [],
            authoritativeTargetPIDs: [candidate.pid], exactWindowIds: [candidate.windowId],
            identityAliasesByWindowId: [candidate.windowId: .init(pids: [candidate.pid], axRefs: [candidate.axRef])],
            windowServerInfoByWindowId: [candidate.windowId: window.info]
        )
        var progress = FullRescanProgress(affectedWorkspaceIds: [])
        controller.layoutRefreshController.reconcileFullRescanCandidate(
            candidate,
            context: FullRescanMutationContext(
                controller: controller, enumerationSnapshot: snapshot,
                scope: .all, focusedWorkspaceId: source, screenFrames: [primary.frame, secondary.frame]
            ),
            progress: &progress
        )
        XCTAssertTrue(progress.seenKeys.contains(window.token))
        XCTAssertNotNil(manager.entry(for: window.token))
    }

    func plan(_ workspace: WorkspaceDescriptor.ID? = nil) throws -> WorkspaceLayoutPlan {
        let workspace = workspace ?? source
        let plans = manager.withEngineMutationScope {
            switch manager.activeLayoutKind(for: workspace) {
            case .niri:
                controller.niriLayoutHandler.layoutWithNiriEngine(activeWorkspaces: [workspace])
            case .dwindle:
                controller.dwindleLayoutHandler.layoutWithDwindleEngine(activeWorkspaces: [workspace])
            }
        }
        let plan = try XCTUnwrap(plans.first)
        XCTAssertTrue(manager.isSeqCurrent(plan.sessionPatch.plannedSeq, for: workspace, domains: .layoutCommit))
        _ = manager.applySessionPatch(plan.sessionPatch)
        return plan
    }

    func focus(_ window: Window, in workspace: WorkspaceDescriptor.ID? = nil) throws {
        let workspace = workspace ?? source
        let node = try XCTUnwrap(engine.findNode(for: window.token, in: workspace))
        let column = try XCTUnwrap(engine.column(of: node))
        let columnIndex = try XCTUnwrap(engine.columnIndex(of: column, in: workspace))
        manager.withNiriViewportState(for: workspace) {
            $0.selectedNodeId = node.id
            $0.activeColumnIndex = columnIndex
        }
        _ = manager.confirmManagedFocus(
            window.token, in: workspace, onMonitor: manager.monitorId(for: workspace),
            activateWorkspaceOnMonitor: false
        )
        XCTAssertEqual(manager.nativeManagedFocusToken, window.token)
    }

    func column(_ window: Window, in workspace: WorkspaceDescriptor.ID? = nil) throws -> NiriContainer {
        let node = try XCTUnwrap(engine.findNode(for: window.token, in: workspace ?? source))
        return try XCTUnwrap(engine.column(of: node))
    }

    func assertOwnColumn(
        _ window: Window, displayMode: ColumnDisplay, workspace: WorkspaceDescriptor.ID? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let column = try column(window, in: workspace)
        XCTAssertEqual(column.displayMode, displayMode, file: file, line: line)
        XCTAssertEqual(column.windowNodes.map(\.token), [window.token], file: file, line: line)
    }
}

extension WorkspaceLayoutPlan {
    func frame(for token: WindowToken) throws -> CGRect {
        try XCTUnwrap(diff.frameChanges.first(where: { $0.token == token })?.frame)
    }

    var startsNiriScroll: Bool {
        animationDirectives.contains {
            if case .startNiriScroll(workspaceId) = $0 { return workspaceId == self.workspaceId }
            return false
        }
    }
}
