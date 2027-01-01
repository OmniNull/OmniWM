// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class OverviewController {
    private(set) weak var wmController: WMController?
    let motionPolicy: MotionPolicy
    let environment: OverviewEnvironment

    private(set) var state: OverviewState = .closed {
        didSet { if state.isOpen != oldValue.isOpen { onVisibilityChanged?() } }
    }

    var onVisibilityChanged: (() -> Void)?
    var onPresentationChanged: (() -> Void)?
    private var hasPresented = false {
        didSet { if hasPresented != oldValue { onPresentationChanged?() } }
    }

    private let overviewSnapshot: OverviewSnapshot
    let drag: OverviewDragSession
    let move: OverviewMoveSession
    let mutationSession: OverviewMutationSession
    let structuralActions: OverviewStructuralActions
    let projection: OverviewViewportProjection
    var selectedWindowHandle: WindowHandle? {
        projection.selectedWindowHandle
    }

    var activeInteractionMonitorId: Monitor.ID? {
        projection.activeInteractionMonitorId
    }

    private var presentation: OverviewPresentation

    private let thumbnailCapture: OverviewThumbnailCapture
    let windowSession: OverviewWindowSession
    private(set) var animator: OverviewAnimator?

    let focusSession: OverviewFocusSession
    private let inputSession: OverviewInputSession
    let input: OverviewInputHandler

    var canPerformStructuralHotkey: Bool {
        !mutationSession.isTransferring
    }

    var onPrepareActivation: ((WindowHandle, WorkspaceDescriptor.ID) -> Void)?
    var onActivateWindow: ((WindowHandle, WorkspaceDescriptor.ID) -> Void)?
    var onActivateWorkspace: ((WorkspaceDescriptor.ID) -> Bool)?
    var onCloseWindow: ((WindowHandle) -> Bool)?
    var isOpen: Bool {
        state.isOpen
    }

    init(
        wmController: WMController,
        motionPolicy: MotionPolicy,
        environment: OverviewEnvironment = .init(),
        ownedWindowRegistry: OwnedWindowRegistry = .shared,
        previewCapture: OverviewThumbnailCapture? = nil,
        animationInstaller: OverviewAnimator.AnimationInstaller? = nil,
        animationMediaTimeProvider: @escaping OverviewAnimator.MediaTimeProvider = CACurrentMediaTime
    ) {
        presentation = OverviewPresentation(
            settings: wmController.settings,
            isDark: wmController.borderUsesDarkAppearance
        )
        let windowFacts = OverviewWindowFacts(wmController: wmController, environment: environment)
        structuralActions = OverviewStructuralActions(wmController: wmController, windowFacts: windowFacts)
        overviewSnapshot = OverviewSnapshot(wmController: wmController, facts: windowFacts)
        projection = OverviewViewportProjection(
            wmController: wmController,
            snapshot: overviewSnapshot
        )
        focusSession = OverviewFocusSession(
            wmController: wmController,
            environment: environment,
            projection: projection,
            snapshot: overviewSnapshot
        )
        mutationSession = OverviewMutationSession(
            wmController: wmController,
            projection: projection,
            windowFacts: windowFacts,
            structuralActions: structuralActions
        )
        windowSession = OverviewWindowSession(
            projection: projection,
            ownedWindowRegistry: ownedWindowRegistry,
            motionPolicy: motionPolicy
        )
        drag = OverviewDragSession(
            projection: projection,
            snapshot: overviewSnapshot,
            windowSession: windowSession,
            structuralActions: structuralActions,
            mutationSession: mutationSession
        )
        move = OverviewMoveSession(projection: projection, windowSession: windowSession)
        thumbnailCapture = previewCapture ?? OverviewThumbnailCapture()
        input = OverviewInputHandler(
            projection: projection,
            windowSession: windowSession,
            snapshot: overviewSnapshot
        )
        self.wmController = wmController
        self.motionPolicy = motionPolicy
        self.environment = environment
        inputSession = OverviewInputSession(environment: environment, wmController: wmController)
        connectSession(animationInstaller: animationInstaller, animationMediaTimeProvider: animationMediaTimeProvider)
    }

    private func connectSession(
        animationInstaller: OverviewAnimator.AnimationInstaller?,
        animationMediaTimeProvider: @escaping OverviewAnimator.MediaTimeProvider
    ) {
        drag.connect(overview: self)
        move.connect(overview: self)
        focusSession.connect(overview: self)
        mutationSession.connect(overview: self)
        animator = OverviewAnimator(
            controller: self,
            animationInstaller: animationInstaller,
            mediaTimeProvider: animationMediaTimeProvider
        )
        input.connect(controller: self)
        windowSession.onLayoutsUpdated = { [weak self] in
            self?.updatePreviewVisibility()
        }
        windowSession.previewForHandle = { [weak thumbnailCapture] handle in
            thumbnailCapture?.preview(for: handle)
        }
        thumbnailCapture.onPreview = { [weak windowSession] handle, frame in
            windowSession?.updatePreview(frame, for: handle)
        }
        thumbnailCapture.onCaptureStarted = { [weak self] in self?.environment.onThumbnailCaptureStarted() }
    }

    isolated deinit {
        endOwnedSession()
        cleanup()
    }
}

extension OverviewController {
    func performStructuralHotkey(_ command: HotkeyCommand, selectedHandle: WindowHandle) -> StructuralMutationOutcome? {
        structuralActions.performStructuralHotkey(command, selectedHandle: selectedHandle)
    }

    @discardableResult
    func executeStructuralHotkey(
        _ command: HotkeyCommand,
        selectedHandle: WindowHandle
    ) -> StructuralMutationOutcome? {
        guard !mutationSession.isTransferring else { return .unchanged }
        let outcome = performStructuralHotkey(command, selectedHandle: selectedHandle)
        if let outcome, case let .changed(mutation) = outcome {
            mutationSession.completeStructuralMutation(mutation)
        }
        return outcome
    }

    func open() {
        guard beginOpening() else { return }
        activateForInteraction()
        if motionPolicy.animationsEnabled {
            animator?.startOpenAnimation(displayIds: windowSession.displayIds)
        }
    }

    func beginOpening() -> Bool {
        guard case .closed = state, wmController != nil else { return false }

        focusSession.advancePostCloseHandoffGeneration()
        focusSession.pendingPostCloseHandoffValidity = nil

        prepareOpenState()
        windowSession.createWindows(
            controller: self,
            monitors: wmController?.workspaceManager.monitors ?? [],
            palette: presentation.renderPalette
        )
        beginOwnedSession()

        if motionPolicy.animationsEnabled {
            state = .opening
        } else {
            state = .open
            animator?.settle(at: 1)
        }

        updateWindowDisplays()
        windowSession.showWindows()
        finishOpeningIfNeeded()
        return true
    }

    func resumeOpening() {
        focusSession.advancePostCloseHandoffGeneration()
        focusSession.pendingDismissReason = .cancel
        focusSession.pendingFocusTargetWindow = nil
        focusSession.pendingPostCloseHandoffValidity = nil
        state = motionPolicy.animationsEnabled ? .opening : .open
        projection.settleRestFrames(targetWindow: nil)
        updateWindowDisplays()
    }

    func prepareOpenState() {
        guard let wmController else { return }

        projection.activeInteractionMonitorId = wmController.monitorForInteraction()?.id
        presentation = OverviewPresentation(
            settings: wmController.settings,
            isDark: wmController.borderUsesDarkAppearance
        )
        projection.openingZoom = presentation.configuredZoom
        overviewSnapshot.build()

        let manager = wmController.workspaceManager
        let focusedToken = manager.selectedManagedToken.map { token in
            manager.entry(for: token)?.target.hostedMetadata?.role.isSheet == true
                ? manager.hostedFamilyRoot(for: token) ?? token : token
        }
        if let focusedHandle = focusedToken.flatMap({ manager.handle(for: $0) }),
           overviewSnapshot.windows[focusedHandle] != nil
        {
            projection.selectedWindowHandle = focusedHandle
        }

        projection.rebuildProjectedLayouts()
        projection.centerSelections()
    }

    func updateSettings() {
        guard let wmController else { return }

        let (zoomChanged, appearanceChanged) = presentation.update(
            settings: wmController.settings,
            isDark: wmController.borderUsesDarkAppearance
        )
        projection.openingZoom = presentation.configuredZoom
        guard state.isOpen, zoomChanged || appearanceChanged else { return }
        if zoomChanged {
            for monitorId in Array(projection.layoutsByMonitor.keys) {
                projection.setZoom(presentation.configuredZoom, on: monitorId)
            }
        }
        if appearanceChanged { windowSession.updatePalette(presentation.renderPalette) }
        updateWindowDisplays()
    }

    func dismiss(
        reason: OverviewDismissReason = .cancel,
        targetWindow: WindowHandle? = nil,
        animated: Bool
    ) {
        switch state {
        case .closed:
            return
        case .closing:
            if reason == .externalDeactivation {
                focusSession.pendingDismissReason = .externalDeactivation
                focusSession.pendingFocusTargetWindow = nil
                focusSession.pendingPostCloseHandoffValidity = nil
            }
            return
        case .opening,
             .open:
            break
        }

        if hasActiveDragSession {
            drag.cancelDrag()
        }
        move.end()

        mutationSession.releaseViewportPreservation()
        let resolvedTargetWindow = reason == .selection ? targetWindow : nil
        if let resolvedTargetWindow {
            prepareActivation(resolvedTargetWindow)
        }
        focusSession.pendingDismissReason = reason
        focusSession.pendingFocusTargetWindow = resolvedTargetWindow
        focusSession.pendingPostCloseHandoffValidity = focusSession.currentPostCloseHandoffValidity()

        projection.settleRestFrames(targetWindow: resolvedTargetWindow)
        state = .closing(targetWindow: resolvedTargetWindow)
        updateWindowDisplays()

        if animated && motionPolicy.animationsEnabled {
            animator?.startCloseAnimation(
                targetWindow: resolvedTargetWindow,
                displayIds: windowSession.displayIds
            )
        } else {
            completeCloseTransition(targetWindow: resolvedTargetWindow)
        }
    }

    func refreshCachedOverviewProjection(
        affectedWorkspaceIds: Set<WorkspaceDescriptor.ID>,
        selectedHandle: WindowHandle? = nil,
        settledNiriFrames: Bool = false,
        revealingSelection: Bool = true,
        preservingViewport: Bool = false,
        update: OverviewLayoutUpdate = .preserve
    ) {
        guard state.isOpen, let wmController else { return }
        environment.onCachedProjectionRefreshed(affectedWorkspaceIds)
        let workspaceManager = wmController.workspaceManager
        let selected = selectedHandle ?? projection.selectedWindowHandle
        let preservesViewport = preservingViewport && selected.map {
            overviewSnapshot.windows[$0]?.workspaceId == workspaceManager.workspace(for: $0.id)
        } == true
        let anchors = preservesViewport ? [:] : projection.captureSelectedViewportAnchors()

        overviewSnapshot.refresh(affectedWorkspaceIds: affectedWorkspaceIds, settledNiriFrames: settledNiriFrames)

        if let selectedHandle,
           overviewSnapshot.windows[selectedHandle] != nil,
           workspaceManager.entry(for: selectedHandle) != nil
        {
            projection.selectedWindowHandle = selectedHandle
        }
        projection.rebuildProjectedLayouts(
            preservingSelectedAnchors: anchors,
            revealingSelection: revealingSelection && !preservesViewport,
            keepingLines: drag.isActive || move.isActive
        )
        drag.refreshPlacements()
        move.refresh()
        windowSession.updateWindowDisplays(state: state, update: update)
    }

    private func updateWindowDisplays() {
        windowSession.updateWindowDisplays(state: state)
    }

    private func updatePreviewVisibility() {
        let represented = Set(overviewSnapshot.windows.keys)
        switch state {
        case .closed:
            return
        case .closing:
            thumbnailCapture.reconcile(represented: represented, visible: [])
            return
        case .opening,
             .open:
            break
        }
        guard let wmController, !windowSession.displayIds.isEmpty else {
            thumbnailCapture.reconcile(represented: represented, visible: [])
            return
        }
        let projections: [OverviewPreviewProjection] = wmController.workspaceManager.monitors.compactMap { monitor in
            guard let layout = projection.layoutsByMonitor[monitor.id] else { return nil }
            return OverviewPreviewProjection(
                layout: layout,
                viewportFrame: OverviewLayoutCalculator.viewportFrame(for: monitor.frame),
                backingScaleFactor: windowSession.contentsScale(on: monitor.displayId) ?? 1
            )
        }
        var requests = OverviewThumbnailSizing.captureRequests(projections: projections)
        if let request = windowSession.dragPreviewRequest, represented.contains(request.handle) {
            requests.append(request)
        }
        thumbnailCapture.reconcile(represented: represented, visible: requests, prioritizing: selectedWindowHandle)
    }

    func onAnimationComplete(state: OverviewState) {
        self.state = state
        updateWindowDisplays()
        finishOpeningIfNeeded()
    }

    private func finishOpeningIfNeeded() {
        guard case .open = state, !hasPresented else { return }
        hasPresented = true
        offerPictures()
    }

    func completeCloseTransition(targetWindow: WindowHandle?) {
        guard state.isOpen else { return }
        focusSession.completeCloseTransition(targetWindow: targetWindow) {
            animator?.settle(at: 0)
            state = .closed
            hasPresented = false
            cleanup()
            endOwnedSession()
            updateWindowDisplays()
        }
        wmController?.layoutRefreshController.collectUnusedWorkspacesIfIdle()
    }

    func handleManagedWindowRemoved(_ entry: WindowState) {
        guard state.isOpen else { return }
        guard let removedHandle = overviewSnapshot.windows.first(where: { $0.value.token == entry.token })?.key else {
            return
        }
        if drag.draggedHandle === removedHandle { drag.cancelDrag() }
        thumbnailCapture.remove(handle: removedHandle)
        let visibleOrder = projection.canonicalLayout()?.allWindows
            .filter(\.matchesSearch)
            .map(\.handle) ?? []
        guard overviewSnapshot.remove(removedHandle) != nil else { return }

        var nextSelection = projection.selectedWindowHandle
        if projection.selectedWindowHandle == removedHandle {
            nextSelection = OverviewNavigation.selectionAfterRemoving(
                removedHandle,
                from: visibleOrder,
                availableHandles: Set(overviewSnapshot.windows.keys)
            )
            projection.selectedWindowHandle = nextSelection
        }
        if focusSession.pendingFocusTargetWindow == removedHandle {
            focusSession.pendingFocusTargetWindow = nextSelection
        }

        refreshCachedOverviewProjection(
            affectedWorkspaceIds: [entry.workspaceId],
            selectedHandle: nextSelection
        )
    }

    func beginOwnedSession() {
        focusSession.capturePreviousFrontmostApplication()
        inputSession.start(
            inputHandler: input,
            onResignActive: { [weak self] in self?.handleApplicationDidResignActive() },
            onDisplayChange: { [weak self] in self?.completeCloseTransition(targetWindow: nil) }
        )
        focusSession.pendingDismissReason = .cancel
        focusSession.pendingFocusTargetWindow = nil
        focusSession.pendingPostCloseHandoffValidity = nil
    }

    func activateForInteraction() {
        environment.activateOmniWM()
        guard let window = windowSession.primaryOverviewWindow() else { return }
        inputSession.claimKeyboard()
        window.show(asKeyWindow: true)
    }

    func refreshOverviewShortcutsIfActive() {
        inputSession.refreshShortcutsIfActive()
    }

    func handleApplicationDidResignActive() {
        guard state.isOpen else { return }
        inputSession.releaseKeyboard()
        dismiss(reason: .externalDeactivation, animated: true)
    }

    private func cleanup() {
        thumbnailCapture.clear()
        input.reset()
        projection.moving = nil
        projection.searchQuery = ""
        projection.selectedWindowHandle = nil
        projection.activeInteractionMonitorId = nil
        overviewSnapshot.reset()
        projection.resetLayouts()
        drag.reset()
        mutationSession.reset()
        windowSession.closeWindows()
    }

    private func endOwnedSession() {
        inputSession.stop()
        focusSession.previousFrontmostApplicationPID = nil
        focusSession.pendingDismissReason = .cancel
        focusSession.pendingFocusTargetWindow = nil
        focusSession.pendingPostCloseHandoffValidity = nil
    }

    var hasActiveDragSession: Bool {
        drag.isActive
    }
}
