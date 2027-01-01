// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ScriptARCCounters

@MainActor
package func runScriptARCPlacementAdmissions(in directory: URL, baseline: Bool) async throws {
    _ = NSApplication.shared
    script_arc_install()
    print("route native-control phase R L obj heap wS wU wO oR oL oRV oAV cR cL uR uL bR bL VM")
    try await measurePlacementAdmissions(in: directory, baseline: baseline)
}

@MainActor
func measurePlacementAdmissions(in directory: URL, baseline: Bool = false) async throws {
    let start = ContinuousClock.now
    let warmups: [PlacementAdmissionAudit.Route] = baseline ? [.absent, .nativeTab] : [.absent, .nativeTab, .below]
    for route in warmups {
        let location = directory.appendingPathComponent("placement-warm-" + route.rawValue)
        let warm = try PlacementAdmissionAudit(in: location, route: route)
        defer { warm.close() }
        try await warm.measure(report: false)
    }
    for route in PlacementAdmissionAudit.Route.allCases where !baseline || route.isNative {
        let fixture = try PlacementAdmissionAudit(in: directory.appendingPathComponent(route.name), route: route)
        defer { fixture.close() }
        try await fixture.measure(report: true)
    }
    print("placement-audit duration=\(start.duration(to: .now))")
}

@MainActor
final class PlacementAdmissionAudit {
    enum Route: String, CaseIterable {
        case absent
        case unmatched
        case below
        case tab
        case redirect
        case nativeTab = "native-tab"

        var name: String {
            "placement-admission/" + rawValue
        }

        var isNative: Bool {
            self == .absent || self == .nativeTab
        }

        var addsTab: Bool {
            self == .tab || self == .nativeTab
        }

        var control: String {
            self == .tab ? Route.nativeTab.name : Route.absent.name
        }
    }

    private final class Counts {
        var queries = 0
        var evaluations = 0
        var subscriptions = 0
    }

    private struct Capacities {
        let nodes: Int
        let index: Int
        let tiles: Int
    }

    private static let baseColumns = 2
    private static let bundleId = "com.example.omniwm.placement-audit"
    private static let absentBundle = "com.example.omniwm.other-app"
    private static let pid: pid_t = 1_800_000_000
    private static let diagnosticURL = URL(fileURLWithPath: "/script-arc-audit/placement/init.luau")
    private let route: Route
    let fixture: ScriptARCFixture
    let source: WorkspaceDescriptor.ID
    private let target: WorkspaceDescriptor.ID
    let token: WindowToken
    private let engine: NiriLayoutEngine
    let axRef: AXWindowRef
    private let expectedFrames: [WindowToken: CGRect]
    private let counts = Counts()

    var controller: WMController {
        fixture.controller
    }

    var manager: WorkspaceManager {
        controller.workspaceManager
    }

    var handler: AXEventHandler {
        controller.axEventHandler
    }

    private var refresh: LayoutRefreshController {
        controller.layoutRefreshController
    }

    var windowId: UInt32 {
        UInt32(token.windowId)
    }

    init(in directory: URL, route: Route, deferRuntimeSaves: Bool = false) throws {
        self.route = route
        let fixture = try ScriptARCFixture(
            directory: directory, diagnosticFileURL: Self.diagnosticURL, nativeRowsPerWorkspace: Self.baseColumns,
            deferRuntimeSaves: deferRuntimeSaves
        )
        self.fixture = fixture
        let controller = fixture.controller
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        guard let source = manager.workspace(for: fixture.token),
              let destination = manager.workspaceId(for: "2", createIfMissing: false),
              let first = manager.monitor(for: source)
        else { throw ScriptARCError("Missing placement audit workspaces") }
        self.source = source
        target = route == .redirect ? destination : source
        let token = WindowToken(pid: Self.pid, windowId: Int(Self.pid) + 1)
        self.token = token

        refresh.layoutState.isRefreshSuspendedForLockScreen = true
        controller.settings.niri.opensNewWindowsAtAppWidth = false
        controller.settings.niri.keepExistingWindowWidth = false
        controller.settings.niri.shrinkToFit = false
        controller.settings.niri.defaultContainerPrimarySpan = 1 / Double(Self.baseColumns + 2)
        controller.settings.borders.enabled = false
        controller.settings.island.enabled = false
        controller.motionPolicy.animationsEnabled = false
        let frame = first.frame.offsetBy(dx: first.frame.width, dy: 0)
        let second = Monitor(
            id: .init(displayId: first.displayId + 1), displayId: first.displayId + 1, frame: frame,
            visibleFrame: frame, hasNotch: false, name: "Placement output", displayUUID: "placement-2", isMain: false
        )
        Self.installOutputs(
            first: first,
            second: second,
            source: source,
            destination: destination,
            controller: controller
        )
        controller.niriLayoutHandler.enableNiriLayout()
        guard let engine = controller.niriEngine else { throw ScriptARCError("Missing placement audit engine") }
        self.engine = engine
        expectedFrames = Self.seedLayouts(
            controller: controller, engine: engine, workspaces: [source, destination], anchor: fixture.token,
            tabbed: route.addsTab
        )
        axRef = AXWindowRef(element: AXUIElementCreateApplication(token.pid), windowId: token.windowId)
        installProviders(in: first.visibleFrame)
        _ = refresh.diffExecutor
        refresh.layoutState.hasCompletedInitialRefresh = true
    }

    private var declaration: String {
        switch route {
        case .absent,
             .nativeTab:
            ""
        case .unmatched:
            """
            omniwm.placement({ match = { bundleId = "\(Self.absentBundle)" }, workspace = "2" })
            omniwm.placement({ match = { display = "Other audit display" }, workspace = "2" })
            omniwm.placement({ match = { workspace = "Other audit workspace" }, workspace = "2" })
            """
        case .redirect:
            "omniwm.placement({match={bundleId=\"\(Self.bundleId)\"},workspace=\"2\"})"
        case .below,
             .tab:
            """
            omniwm.placement({
                niri={
                    otherwise={kind="own-column",tabbed=true},
                    atColumnCount={count=\(Self.baseColumns + (route == .below ? 1 : 0)),action={kind="focused-tab"}},
                },
            })
            """
        }
    }

    func measure(report: Bool) async throws {
        let queue = try await fixture.acceptTitleScript("""
        omniwm.command("Audit admission", function() end)
        \(declaration)
        """)
        await queue.waitForAuditPark()
        refresh.layoutState.pendingRefresh = nil
        refresh.beginPerformanceCapture()
        defer { _ = refresh.endPerformanceCapture() }
        script_arc_placement_begin()
        defer { script_arc_placement_end() }
        await admit(report: report)
        precondition(manager.workspace(for: token) == target)
        precondition(queue.isParked && !queue.hasPendingWork)
        guard let request = refresh.layoutState.pendingRefresh,
              request.affectedWorkspaceIds == [target], request.reason == .axWindowCreated
        else { throw ScriptARCError("Placement needs the queued ordinary layout request") }
        precondition(refresh.performanceCounters?.refreshesEnqueued == 1)
        precondition(refresh.layoutState.activeRefreshTask == nil && refresh.layoutState.pendingDebounceTask == nil)
        precondition(handler.admissionRetryStateByWindowId[windowId] == nil)
        precondition(counts.queries == 1 && counts.evaluations == 1 && counts.subscriptions > 0)
        manager.setCachedConstraints(.unconstrained, for: token)
        if route == .nativeTab { restoreNativeTab() }
        try layOutAndSubmit(report: report, scope: request.affectedWorkspaceIds)
        if report {
            script_arc_placement_report(route.name)
            print(
                "placement-work/\(route.name) lifecycle=1 queries=\(counts.queries) evaluations=\(counts.evaluations)"
                    + " subscriptions=\(counts.subscriptions) relayouts=1"
            )
        }
    }

    private func admit(report: Bool) async {
        if report { script_arc_begin() }
        handler.handleCGSEvent(.created(windowId: windowId, spaceId: 0))
        if report {
            script_arc_end()
            reportPhase("event")
        }
        precondition(handler.lifecycleQueries.pending.count == 1)
        let event = handler.lifecycleQueries.pending[0]
        guard case .created(var create) = event.kind, let task = handler.lifecycleQueries.task else {
            preconditionFailure("Missing pending placement create")
        }
        create.fallbackToken = token
        create.fallbackAXRef = axRef
        handler.lifecycleQueries.pending[0] = .init(
            sequence: event.sequence, windowId: event.windowId, kind: .created(create),
            destructionIdentity: event.destructionIdentity
        )
        if report {
            script_arc_begin()
            script_arc_end()
            script_arc_follow_main_task(unsafeBitCast(task, to: UnsafeRawPointer.self))
        }
        await task.value
        if report {
            withExtendedLifetime(task) { script_arc_finish() }
            reportPhase("admit")
        }
    }

    private func restoreNativeTab() {
        let anchor = fixture.token
        var placements = engine.persistedPlacements(in: source)
        let placement = placements[anchor]!
        let activeTileIndex = placement.tileIndex + 1
        let column = PersistedNiriColumnState(
            displayMode: .tabbed, activeTileIndex: activeTileIndex, width: placement.column.width,
            presetWidthIndex: placement.column.presetWidthIndex, isFullWidth: placement.column.isFullWidth,
            savedWidth: placement.column.savedWidth,
            hasManualSingleWindowWidthOverride: placement.column.hasManualSingleWindowWidthOverride
        )
        placements[anchor] = PersistedNiriPlacement(
            columnIndex: placement.columnIndex, tileIndex: placement.tileIndex, column: column, window: placement.window
        )
        placements[token] = PersistedNiriPlacement(
            columnIndex: placement.columnIndex, tileIndex: activeTileIndex, column: column, window: placement.window
        )
        manager.setNiriRestorePlacements(placements)
    }

    private func layOutAndSubmit(report: Bool, scope: Set<WorkspaceDescriptor.ID>) throws {
        let prior = capacities()
        let anchorColumn = engine.findNode(for: fixture.token, in: target)?.parent?.id
        guard let monitor = manager.monitor(for: target) else {
            throw ScriptARCError("Missing placement audit target monitor")
        }
        let scale = refresh.backingScale(for: monitor)
        _ = controller.layoutFrames(for: monitor, scale: scale)
        _ = controller.innerGap(for: monitor, scale: scale)
        if report { script_arc_begin() }
        let effect = refresh.buildRelayoutEffectPlan(
            useScrollAnimationPath: false, recoverFocus: false, affectedWorkspaceIds: scope
        )
        if report {
            script_arc_end()
            reportPhase("plan")
        }
        guard effect.workspacePlans.count == 1, let plan = effect.workspacePlans.first,
              plan.workspaceId == target,
              let window = engine.findNode(for: token, in: target), let column = engine.column(of: window)
        else { throw ScriptARCError("Placement audit needs the first Niri plan") }
        let arriving = validatePlan(plan, column: column, anchorColumn: anchorColumn)
        manager.schedulePersistedWindowRestoreCatalogSave()
        script_arc_placement_submit(true)
        if report { script_arc_begin() }
        let accepted = refresh.executeLayoutPlanReturningAcceptedSeq(plan, suppressWindowActivation: true)
        if report { script_arc_end() }
        script_arc_placement_submit(false)
        if report { reportPhase("submit") }
        precondition(accepted != nil)
        precondition(controller.axManager.pendingFrameWrite(for: token.windowId) == arriving)
        if report {
            let after = capacities()
            print(
                "placement-topology/\(route.name) nodes=\(after.nodes - prior.nodes)"
                    + " index=\(prior.index):\(after.index) tiles=\(prior.tiles):\(after.tiles)"
            )
        }
    }

    private func validatePlan(
        _ plan: WorkspaceLayoutPlan, column: NiriContainer, anchorColumn: NodeId?
    ) -> CGRect {
        precondition(engine.columns(in: target).count == Self.baseColumns + (route.addsTab ? 0 : 1))
        precondition(column.isTabbed == (route.addsTab || route == .below))
        if route.addsTab {
            if route == .tab { precondition(column.id == anchorColumn) }
            precondition(column.windowNodes.map(\.token) == [fixture.token, token])
            precondition(column.activeWindow?.token == token)
            precondition(!plan.animationDirectives.contains {
                if case .startNiriScroll = $0 { return true }
                return false
            })
        }
        let arriving = plan.diff.frameChanges.first { $0.token == token }!.frame
        if route.addsTab {
            let neighbor = fixture.otherWindow
            precondition(plan.diff.frameChanges.first { $0.token == neighbor }?.frame == expectedFrames[neighbor])
        }
        return arriving
    }

    private func capacities() -> Capacities {
        let state = engine.states[target]!
        let tiles = state.nodesByToken[fixture.token]?.parent?.children.capacity ?? 0
        return Capacities(nodes: state.nodesByToken.count, index: state.nodesByToken.capacity, tiles: tiles)
    }

    private func reportPhase(_ phase: String) {
        script_arc_report(route.name + "/" + phase, route.control + "/" + phase, 0)
    }

    func close() {
        fixture.script.stop()
        refresh.resetState()
        controller.surfaceReconciler.cleanup()
        handler.cleanup()
        controller.axManager.cleanup()
    }
}

@MainActor
extension PlacementAdmissionAudit {
    private static func installOutputs(
        first: Monitor, second: Monitor, source: WorkspaceDescriptor.ID, destination: WorkspaceDescriptor.ID,
        controller: WMController
    ) {
        let manager = controller.workspaceManager
        manager.applyMonitorConfigurationChange([first, second])
        controller.settings.workspaces.configurations = [("1", first), ("2", second)].map { name, monitor in
            WorkspaceConfiguration(
                name: name, monitorAssignment: .specificDisplay(OutputId(from: monitor)), layoutType: .niri
            )
        }
        manager.applySettings()
        _ = manager.setActiveWorkspace(destination, on: second.id, updateInteractionMonitor: false)
        _ = manager.setActiveWorkspace(source, on: first.id)
        _ = manager.setInteractionMonitor(first.id)
        precondition(manager.monitor(for: source)?.id == first.id)
        precondition(manager.monitor(for: destination)?.id == second.id)
        controller.layoutRefreshController.layoutState.backingScaleByDisplay = [first.displayId: 2, second.displayId: 2]
    }

    private static func seedLayouts(
        controller: WMController, engine: NiriLayoutEngine, workspaces: Set<WorkspaceDescriptor.ID>,
        anchor: WindowToken, tabbed: Bool
    ) -> [WindowToken: CGRect] {
        let manager = controller.workspaceManager
        let refresh = controller.layoutRefreshController
        for workspace in workspaces {
            let tokens = manager.entries(in: workspace).map(\.token)
            precondition(tokens.count == baseColumns)
            for token in tokens {
                _ = manager.setWindowMode(.tiling, for: token)
                manager.setCachedConstraints(.unconstrained, for: token)
            }
            manager.withEngineMutationScope(in: workspace) {
                _ = engine.syncWindows(tokens, in: workspace, selectedNodeId: nil)
                if tabbed, let node = engine.findNode(for: anchor, in: workspace),
                   let column = engine.column(of: node)
                {
                    column.displayMode = .tabbed
                }
            }
            if let node = engine.findNode(for: anchor, in: workspace) {
                manager.withNiriViewportState(for: workspace) {
                    $0.selectedNodeId = node.id
                    $0.activeColumnIndex = engine.columnIndex(of: engine.column(of: node)!, in: workspace)!
                }
            }
        }
        let plan = refresh.buildRelayoutEffectPlan(
            useScrollAnimationPath: false, recoverFocus: false, affectedWorkspaceIds: workspaces
        )
        precondition(plan.workspacePlans.count == workspaces.count)
        return Dictionary(uniqueKeysWithValues: plan.workspacePlans.flatMap { workspace in
            _ = manager.applySessionPatch(workspace.sessionPatch)
            return workspace.diff.frameChanges.map { change in
                controller.axManager.confirmFrameWrite(for: change.token.windowId, frame: change.frame)
                return (change.token, change.frame)
            }
        })
    }

    private func installProviders(in frame: CGRect) {
        let token = self.token
        let windowId = windowId
        let manager = manager
        let counts = counts
        let frames = expectedFrames
        let info = WindowServerInfo(
            id: windowId, pid: token.pid, level: CGWindowLevelForKey(.normalWindow), frame: .zero, isOrderedIn: true
        )
        let ax = AXWindowFacts(
            role: kAXWindowRole as String, subrole: kAXStandardWindowSubrole as String,
            title: "Placement audit", hasCloseButton: true, hasFullscreenButton: true,
            fullscreenButtonEnabled: true, hasZoomButton: true, hasMinimizeButton: true,
            appPolicy: .regular, bundleId: Self.bundleId, attributeFetchSucceeded: true
        )
        let facts = WindowRuleFacts(
            appName: "Placement audit", ax: ax, sizeConstraints: .unconstrained, windowServer: info
        )
        let evaluation = WMController.WindowDecisionEvaluation(
            token: token, facts: facts,
            decision: controller.windowRuleEngine.decision(for: facts, token: token, appFullscreen: false),
            appFullscreen: false, manualOverride: nil,
            admissionGeometry: WindowAdmissionGeometryEvidence(
                isSizeSettable: true, frame: frame.insetBy(dx: frame.width / 4, dy: frame.height / 4)
            )
        )
        _ = controller.appInfoCache.info(for: token.pid) { _ in
            .init(name: nil, bundleId: Self.bundleId, icon: nil, activationPolicy: .regular)
        }
        handler.lifecycleQueries.query = { id in
            precondition(id == windowId)
            counts.queries += 1
            script_arc_placement_suspend()
            manager.schedulePersistedWindowRestoreCatalogSave()
            script_arc_placement_external_end()
            return info
        }
        handler.windowInfoProvider = { _ in preconditionFailure("Unexpected WindowServer lookup in placement audit") }
        handler.windowSubscriptionProvider = { _ in
            counts.subscriptions += 1
            return true
        }
        controller.windowDispositionEvaluationForTests = { observed in
            precondition(observed == token)
            counts.evaluations += 1
            return evaluation
        }
        controller.axManager.managedWindowBindingRetryDelayProvider = { _ in nil }
        refresh.windowBoundsProvider = { _ in preconditionFailure("Unexpected frame-bounds fetch in placement audit") }
        refresh.fastFrameProvider = { observed, _ in frames[observed] }
    }
}
