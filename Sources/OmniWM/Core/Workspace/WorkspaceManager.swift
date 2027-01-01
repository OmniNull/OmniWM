// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

@MainActor
final class WorkspaceManager {
    private(set) var monitors: [Monitor] = Monitor.current() {
        didSet { rebuildMonitorIndexes() }
    }

    private(set) var monitorRevision: UInt64 = 0
    private(set) var hiddenPlacementMonitors: [HiddenPlacementMonitorContext] = []
    private var _monitorsById: [Monitor.ID: Monitor] = [:]
    let workspaceCatalog = WorkspaceCatalog()
    let settings: SettingsStore
    var scriptWorkspaceCreationObserver: ConfigScriptEventObservers?
    var scriptWorkspaceRemovalObserver: ConfigScriptEventObservers?
    var scriptWorkspaceMoveObserver: ConfigScriptEventObservers?
    var scriptTopologyObserver: ConfigScriptEventObservers?

    private(set) var disconnectedWorkspaceAssignments: [MonitorRestoreKey: WorkspaceDescriptor.ID] = [:]

    private(set) var gaps: Double = 8
    private let world = WorldStore()
    let animationDriver = AnimationDriver()
    var nativeFullscreenRecordsByOriginalToken: [WindowToken: NativeFullscreenRecord] = [:]
    var nativeFullscreenOriginalTokenByCurrentToken: [WindowToken: WindowToken] = [:]
    var nativeFullscreenTransitionGenerationCounter = 0
    var nativeFullscreenTransitionTimeoutTasks: [WindowToken: Task<Void, Never>] = [:]
    var pendingRuntimeMonitorOverrideClearWorkspaceIds: Set<WorkspaceDescriptor.ID> = []
    var isDrainingPendingRuntimeMonitorOverrideClears = false
    var quietArrivalTokens: Set<WindowToken> = []
    private(set) lazy var persistedRestoreCatalogStore = PersistedRestoreCatalogStore(
        bootCatalog: settings.loadPersistedWindowRestoreCatalog(),
        buildSnapshot: { [unowned self] in self.persistedWindowRestoreCatalogBuildSnapshot() },
        save: { [unowned self] in self.settings.savePersistedWindowRestoreCatalog($0) }
    )
    var persistedRestoreBundleIdProvider: ((pid_t) -> String?)?

    private(set) lazy var projections = WorkspaceProjectionCache(manager: self)
    var onGapsChanged: (() -> Void)?
    var onNativeFocusOwnerChanged: ((NativeFocusOwner) -> Void)?
    var onSessionStateChanged: ((SessionSurfaceInvalidationScope) -> Void)?
    var onRuntimeInvalidation:
        ((WorkspaceDescriptor.ID?, InvalidationDomain, SessionSurfaceInvalidationScope) -> Void)?
    var borderBoundsObservation = BorderBoundsObservation()
    var scriptWindowOpenObserver: ConfigScriptEventObservers?
    var scriptWindowCloseObserver: ConfigScriptEventObservers?
    var scriptGeometryObserver: ConfigScriptEventObservers?
    var scriptWindowMinimizeObserver: ConfigScriptEventObservers? {
        get { world.scriptWindowMinimizeObserver }
        set { world.scriptWindowMinimizeObserver = newValue }
    }

    var scriptWindowFullscreenObserver: ConfigScriptEventObservers?

    var scriptWindowModeObserver: ConfigScriptEventObservers? {
        get { world.scriptWindowModeObserver }
        set { world.installWindowModeObserver(newValue) }
    }

    func publishWindowState(_ kind: ConfigScriptEventKind, token: WindowToken, value: ConfigScriptNativeEvent.Edge) {
        func publish(_ observer: ConfigScriptEventObservers) {
            observer.windowStateChanged(kind, token: token, value: value, in: self)
        }
        let client = kind == .windowFullscreen
            ? ConfigScriptEventObservers.borrowRegistration(&scriptWindowFullscreenObserver, publish)
            : world.borrowWindowStateObserver(kind, publish)
        if let client { publish(client) }
    }

    func withWindowMoveObserver(_ publish: (ConfigScriptEventObservers) -> Void) {
        world.withWindowMoveObserver(publish)
    }

    func settleScriptWindowState(_ observer: ConfigScriptEventObservers) {
        world.settleScriptWindowState(observer)
    }

    var scriptWindowMoveObserver: ConfigScriptEventObservers? {
        get { world.scriptWindowMoveObserver }
        set { world.installWindowMoveObserver(newValue) }
    }

    var onWindowPresenceObserved: ((WindowHandle) -> Void)?
    var onWindowRemoved: ((WindowState) -> Void)?
    var onRuleShortcutFactsChanged: ((WindowToken) -> Void)?
    var onHostedFamilyWorkspaceChanged: ((WindowToken, WorkspaceDescriptor.ID) -> Void)?
    var onDeferredWorkspaceMonitorMove: ((WorkspaceMonitorMoveOutcome) -> Void)?
    var onAnimationMotionsWillBeRemoved: ((Set<WorkspaceDescriptor.ID>) -> Void)?
    init(settings: SettingsStore) {
        self.settings = settings
        if monitors.isEmpty { monitors = [Monitor.fallback()] }
        rebuildMonitorIndexes()
        world.installActiveLayoutResolver { [unowned self] workspaceId in
            self.activeLayoutKind(for: workspaceId)
        }
        applySettings()
        reconcileInteractionMonitorState(notify: false)
        configureWorkspaceNumberHotkeys()
    }

    func removeWorkspaceRuntimeState(for ids: [WorkspaceDescriptor.ID]) {
        world.removeInvalidationMarks(for: ids)
        removeAnimationMotions(for: ids)
    }

    func captureLiveNiriPlacements(containing tokens: [WindowToken], in workspaceId: WorkspaceDescriptor.ID) {
        _ = world.captureLiveNiriPlacements(containing: tokens, in: workspaceId, monitors: monitors)
    }

    func readConfigWindow<Result>(_ token: WindowToken, _ read: (borrowing WindowState) -> Result) -> Result? {
        world.readConfigWindow(token, read)
    }

    func configWindow(for token: WindowToken, withoutMetadata: Bool = false) -> ConfigScriptWindowIdentity? {
        world.configWindow(for: token, withoutMetadata: withoutMetadata)
    }

    var windowQueries: WindowModel.ReadView {
        world.windows
    }

    func scratchpadIndex(for token: WindowToken) -> ScratchpadIndex? {
        world.scratchpadIndex(for: token)
    }

    var scratchpadState: ScratchpadState {
        world.scratchpads
    }

    var focusSessionSnapshot: FocusSessionSnapshot {
        world.focus
    }

    var focusSession: FocusSessionSnapshot {
        _read { yield world.focus }
    }

    var recordedViewportStates: [WorkspaceDescriptor.ID: ViewportState] {
        world.viewports
    }

    func configVisibleMonitorID(for workspace: WorkspaceDescriptor.ID) -> Monitor.ID? {
        world.configVisibleMonitorID(for: workspace)
    }

    var monitorSessionSnapshots: [Monitor.ID: MonitorSession] {
        world.monitorSessions
    }

    func reconcileTraceDump(limit: Int? = nil) -> String {
        ReconcileDebugDump.trace(world.traceRecords(), limit: limit)
    }

    func invariantViolationCountsDump() -> String {
        world.invariantViolationCountsDump()
    }

    var scopeValidationRequested: Bool {
        get { world.scopeValidationRequested }
        set { world.scopeValidationRequested = newValue }
    }

    var validatesEveryScope: Bool {
        world.validatesEveryScope
    }

    var worldSeq: UInt64 {
        world.seq
    }

    var hiddenAppPIDs: Set<pid_t> {
        world.hiddenAppPIDs
    }

    func isAppHidden(pid: pid_t) -> Bool {
        world.isAppHidden(pid: pid)
    }

    func appVisibilityGeneration(for pid: pid_t) -> UInt64 {
        world.appVisibilityGeneration(for: pid)
    }

    func isSeqEpochCurrent(_ plannedSeq: UInt64, domains: InvalidationDomain) -> Bool {
        world.isSeqEpochCurrent(plannedSeq, domains: domains)
    }

    func isSeqCurrent(_ plannedSeq: UInt64, for id: WorkspaceDescriptor.ID, domains: InvalidationDomain) -> Bool {
        workspaceCatalog.descriptor(for: id) != nil && world.isSeqCurrent(plannedSeq, for: id, domains: domains)
    }

    func workspaceInvalidationMarks(_ id: WorkspaceDescriptor.ID) -> InvalidationMarks {
        world.invalidationMarks(for: id)
    }
}

extension WorkspaceManager {
    func applyPlannedFocusAndViewport(_ plan: ActionPlan) {
        if let focusSession = plan.focusSession { world.applyFocusSession(focusSession) }
        if let viewport = plan.viewport { world.applyViewportPlan(viewport) }
    }

    func applyPlannedWindowState(_ plan: ActionPlan, to token: WindowToken) -> RestoreIntent? {
        world.applyWindowStateAndRefreshRestoreIntent(plan, to: token, monitors: monitors)
    }

    func applyRestoreInteractionMonitors(_ plan: RestoreRefreshPlan) {
        world.updateFocus {
            $0.interactionMonitorId = plan.interactionMonitorId
            $0.previousInteractionMonitorId = plan.previousInteractionMonitorId
        }
    }

    func applyTopologyInteractionState(_ transition: TopologyTransitionPlan, context: MonitorResolutionContext) {
        disconnectedWorkspaceAssignments = transition.disconnectedVisibleWorkspaceCache
        world.updateFocus {
            $0.interactionMonitorId = transition.interactionMonitorId
            $0.previousInteractionMonitorId = transition.previousInteractionMonitorId
            if let pendingWorkspaceId = $0.pendingManagedFocus.workspaceId,
               let pendingMonitorId = effectiveMonitor(for: pendingWorkspaceId, context: context)?.id
            {
                $0.pendingManagedFocus.monitorId = pendingMonitorId
            }
        }
    }

    @discardableResult
    func commitWorldEvent(
        _ event: WMEvent,
        monitors: [Monitor],
        preMutate: () -> Void = {},
        resolvePlan: (ActionPlan, WindowToken?, ReconcileSnapshot) -> ActionPlan
    ) -> ReconcileTxn {
        world.commit(
            event,
            monitors: monitors,
            snapshot: { self.reconcileReductionSnapshot() },
            completeSnapshot: { self.populateReconcileLayouts(&$0) },
            preMutate: preMutate,
            resolvePlan: resolvePlan
        )
    }

    func commitWorldScope(
        in workspaceId: WorkspaceDescriptor.ID?,
        label: String,
        source: WMEventSource,
        _ body: () -> Void
    ) {
        world.commitScope(in: workspaceId, label: label, source: source, snapshot: { self.reconcileSnapshot() }, body)
    }

    func refreshRestoreIntentsForAllEntries() {
        world.refreshRestoreIntents(monitors: monitors)
    }

    func replaceMonitorsForTopologyTransition(with newMonitors: [Monitor]) {
        let previousMonitors = monitors
        monitors = newMonitors.isEmpty ? [Monitor.fallback()] : newMonitors
        world.carryStoredFloatingFrames(from: previousMonitors, to: monitors)

        let currentMonitorIds = Set(monitors.map(\.id))
        let expectedVisibleMonitorIds = expectedVisibleMonitorIds()
        commitMonitorSessions(monitorSessionSnapshots.filter {
            currentMonitorIds.contains($0.key) && expectedVisibleMonitorIds.contains($0.key)
        })
        invalidateWorkspaceProjectionCaches()
    }

    func refreshWindowMonitorReferencesForAllEntries() {
        let context = monitorResolutionContext()
        world.refreshWindowMonitorReferences { workspaceId in
            self.monitorId(for: workspaceId, context: context)
        }
    }

    @discardableResult
    func applyPersistedHydrationMutation(
        _ hydration: PersistedHydrationMutation,
        to token: WindowToken
    ) -> Bool {
        guard let entry = windowQueries.entry(for: token) else {
            return false
        }

        if entry.workspaceId != hydration.workspaceId {
            world.updateWorkspace(for: token, workspace: hydration.workspaceId, monitors: monitors)
        }

        let focusChanged = applyWindowModeMutationWithoutReconcile(
            hydration.targetMode,
            for: token,
            workspaceId: hydration.workspaceId
        )

        if let entry = windowQueries.entry(for: token) {
            var restoreIntent = StateReducer.restoreIntent(for: entry, monitors: monitors)
            restoreIntent.apply(hydration)
            world.setRestoreIntent(restoreIntent, for: token)
        }

        if let floatingFrame = hydration.floatingFrame {
            let referenceMonitor = hydration.monitorId.flatMap(monitor(byId:))
            let referenceVisibleFrame = referenceMonitor?.visibleFrame ?? floatingFrame
            let normalizedOrigin = normalizedFloatingOrigin(for: floatingFrame, in: referenceVisibleFrame)
            world.setFloatingState(
                .init(
                    lastFrame: floatingFrame,
                    normalizedOrigin: normalizedOrigin,
                    referenceMonitorId: referenceMonitor?.id,
                    restoreToFloating: true
                ),
                for: token
            )
        }

        persistedRestoreCatalogStore.noteHydrated(token, by: hydration)
        if focusChanged {
            notifySessionStateChanged()
        }
        return true
    }

    @discardableResult
    private func applyWindowModeMutationWithoutReconcile(
        _ mode: TrackedWindowMode,
        for token: WindowToken,
        workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        guard let entry = entry(for: token) else { return false }
        let oldMode = entry.mode
        guard oldMode != mode else { return false }

        world.setMode(mode, for: token, monitors: monitors)
        let previousWorkspaceId = focusInvalidationWorkspaceId(for: focusSessionSnapshot)
        guard world.updateFocus({
            $0.reconcileRememberedFocus(afterModeChangeOf: token, in: workspaceId, to: mode)
        }) else {
            return false
        }
        noteFocusInvalidation(
            previousWorkspaceId: previousWorkspaceId,
            currentWorkspaceId: focusInvalidationWorkspaceId(for: focusSessionSnapshot)
        )
        return true
    }

    func configCatalogMonitor(byId id: Monitor.ID) -> ConfigScriptCatalogMonitor? {
        guard let index = _monitorsById.index(forKey: id) else { return nil }
        return ConfigScriptCatalogMonitor(stored: &_monitorsById.values[index])
    }

    func monitor(byId id: Monitor.ID) -> Monitor? {
        _monitorsById[id]
    }

    func hasMonitor(_ id: Monitor.ID) -> Bool {
        _monitorsById.index(forKey: id) != nil
    }

    private func rebuildMonitorIndexes() {
        monitorRevision &+= 1
        projections.invalidateMonitorProjections()
        hiddenPlacementMonitors = monitors.map(HiddenPlacementMonitorContext.init)
        _monitorsById = Dictionary(uniqueKeysWithValues: monitors.lazy.map { ($0.id, $0) })
        invalidateWorkspaceProjectionCaches()
    }

    func setGaps(to size: Double) {
        let clamped = max(0, min(64, size))
        guard clamped != gaps else { return }
        gaps = clamped
        invalidateNiriCachedPrimarySpans()
        noteInvalidation(workspaceId: nil, domains: [.workspace, .layout])
        onGapsChanged?()
    }

    func setCachedConstraints(_ constraints: WindowSizeConstraints, for token: WindowToken) {
        world.setCachedConstraints(constraints.normalized(), for: token)
    }

    @discardableResult
    func setObservedSizeEvidence(_ evidence: ObservedSizeEvidence, for token: WindowToken) -> Bool {
        world.setObservedSizeEvidence(evidence, for: token)
    }

    func applyWorkspaceMonitorRelocation(
        _ move: WorkspaceMonitorRelocation, sessions: [Monitor.ID: MonitorSession],
        transferInteraction: Bool
    ) {
        world.applyWorkspaceMonitorMove(
            move,
            monitorSessions: sessions,
            transferInteraction: transferInteraction,
            monitors: monitors
        )
        world.niriEngine?.moveWorkspace(move.workspaceId, to: move.targetMonitor.id, monitor: move.targetMonitor)
    }

    func applyNiriGather(_ plan: NiriGatherPlan, assignments: StateReducer.GatherAssignmentPlan) {
        world.applyNiriGather(plan, assignments: assignments, monitors: monitors)
    }

    func applyNiriBatch(_ plan: borrowing NiriBatchPlan) {
        world.applyNiriBatch(plan, monitors: monitors)
    }

    var niriEngine: NiriLayoutEngine? {
        get { world.niriEngine }
        set {
            scriptWindowFullscreenObserver?.replaceNiri(world.niriEngine, with: newValue)
            let captured: Bool
            if let current = world.niriEngine, current !== newValue {
                captured = withEngineMutationScope(label: "niri_engine_replaced", source: .workspaceManager) {
                    world.installNiriEngine(newValue, monitors: monitors)
                }
            } else {
                captured = world.installNiriEngine(newValue, monitors: monitors)
            }
            if captured {
                schedulePersistedWindowRestoreCatalogSave()
            }
        }
    }

    @discardableResult
    func captureDetachedNiriPlacement(
        for token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        let captured = world.captureDetachedNiriPlacement(
            for: token,
            in: workspaceId,
            monitors: monitors
        )
        if captured {
            schedulePersistedWindowRestoreCatalogSave()
        }
        return captured
    }

    var dwindleEngine: DwindleLayoutEngine? {
        get { world.dwindleEngine }
        set {
            scriptWindowFullscreenObserver?.replaceDwindle(world.dwindleEngine, with: newValue)
            world.installDwindleEngine(newValue)
        }
    }

    func layoutTopology(for workspaceId: WorkspaceDescriptor.ID) -> LayoutTopology {
        world.layoutTopology(for: workspaceId)
    }

    func applyViewportInBatch(_ state: ViewportState, for workspaceId: WorkspaceDescriptor.ID) {
        let previous = recordedViewportStates[workspaceId]
        var committed = state
        committed.clearOffsetTransition()
        if previous != committed {
            world.applyViewportPlan(.set(workspaceId: workspaceId, state: committed))
        }
        noteViewportInvalidationIfNeeded(
            for: workspaceId,
            previousViewport: previous,
            pendingOffsetAnimation: state.hasPendingOffsetAnimation
        )
        animationDriver.reconcileViewportCommit(
            workspaceId: workspaceId,
            previous: previous,
            next: recordedViewportStates[workspaceId] ?? committed,
            transition: state.offsetTransition
        )
    }

    var spaceTopology: SpaceTopology {
        _read { yield world.spaceTopology }
    }

    func noteInvalidation(
        workspaceId: WorkspaceDescriptor.ID?,
        domains: InvalidationDomain,
        surfaceScope: SessionSurfaceInvalidationScope = .full
    ) {
        world.noteInvalidation(workspaceId: workspaceId, domains: domains)
        onRuntimeInvalidation?(workspaceId, domains, surfaceScope)
    }

    func noteInvalidation(
        workspaceIds: Set<WorkspaceDescriptor.ID>,
        domains: InvalidationDomain,
        surfaceScope: SessionSurfaceInvalidationScope = .full
    ) {
        world.noteInvalidation(workspaceIds: workspaceIds, domains: domains)
        for workspaceId in workspaceIds {
            onRuntimeInvalidation?(workspaceId, domains, surfaceScope)
        }
    }
}
