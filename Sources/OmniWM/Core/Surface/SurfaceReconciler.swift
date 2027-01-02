// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import Foundation

@MainActor
final class SurfaceReconciler {
    typealias TabRailApply = @MainActor (WMController, [TabRailInfo], Bool) -> Void
    typealias NativeFullscreenPlaceholderApply = @MainActor (
        WMController,
        [NativeFullscreenPlaceholderUpdate],
        Bool
    ) -> Void

    weak var controller: WMController?
    private(set) var reconcileScheduled = false
    private(set) var forceOrderingOnNextReconcile = false
    var onPlacesChanged: (@MainActor (_ isAnimationTick: Bool) -> Void)?
    var showsDragSign = false
    var onSceneApplied: (@MainActor () -> Void)?
    private(set) var pendingReconcileScope: ReconcileScope?
    var overlayOrderCheckTask: Task<Void, Never>?
    var pendingOverlaySelection: WindowToken?
    private(set) var pendingStatusBarBadgeRefresh = false
    private var pendingWorkspaceBorderFadeToken: WindowToken?
    private var pendingWorkspaceBorderFadeWorkspaceId: WorkspaceDescriptor.ID?
    var settledBorderBounds: SettledBorderBounds?
    var frameRegistrationsAvailableForTesting: Bool?
    fileprivate let borderApplier: BorderSurfaceApplier
    let inactiveBorders: InactiveBorderSurfaces
    private var inactiveBorderSetting: (revision: UInt64, isOn: Bool)?
    private let parkingEdgeMaskManager = ParkingEdgeMaskManager()
    let scratchpadBackdrops = ScratchpadBackdropManager()
    let settings: SettingsStore
    private let statusBarSettings: StatusBarSettings
    private let applyTabRails: TabRailApply
    private let applyNativeFullscreenPlaceholders: NativeFullscreenPlaceholderApply
    let overlaysBelow: @MainActor (CGWindowID, CGWindowID?, CGWindowID?) -> (ring: Bool, rail: Bool)?
    let nativeFullscreenState = NativeFullscreenSurfaceState()
    private(set) var appliedScene = DesiredSurfaceScene.empty
    var inactiveDimmer: InactiveWindowDimmer

    func cornerSample(for token: WindowToken) -> WindowCornerSample? {
        borderApplier.rememberedCornerSample(for: token)
    }

    func nativeFullscreenDiagnosticsSnapshot() -> FullscreenSurfaceDiagnosticsSnapshot {
        nativeFullscreenState.diagnostics(applied: appliedScene.placeholders, controller: controller)
    }

    init(
        controller: WMController,
        borderApplier: BorderSurfaceApplier = BorderSurfaceApplier(),
        makeInactiveBorderApplier: @escaping InactiveBorderSurfaces.MakeApplier = {
            BorderSurfaceApplier(surfaceID: $0)
        },
        applyTabRails: @escaping TabRailApply = { controller, infos, forceOrdering in
            controller.tabRailManager.updateRails(
                infos, forceOrdering: forceOrdering, style: controller.tabRailStyle
            )
        },
        applyNativeFullscreenPlaceholders: @escaping NativeFullscreenPlaceholderApply = { controller, placeholders,
            forceOrdering in
            controller.nativeFullscreenPlaceholderManager.apply(
                placeholders,
                forceOrdering: forceOrdering
            )
        },
        overlaysBelow: @escaping @MainActor (CGWindowID, CGWindowID?, CGWindowID?) -> (ring: Bool, rail: Bool)? =
            SurfaceReconciler.liveOverlaysBelow,
        inactiveDimmingSystem: InactiveDimmingSystem = .live
    ) {
        self.controller = controller
        self.borderApplier = borderApplier
        settings = controller.settings
        inactiveBorders = InactiveBorderSurfaces(makeApplier: makeInactiveBorderApplier)
        statusBarSettings = controller.settings.statusBar
        self.applyTabRails = applyTabRails
        self.applyNativeFullscreenPlaceholders = applyNativeFullscreenPlaceholders
        self.overlaysBelow = overlaysBelow
        inactiveDimmer = InactiveWindowDimmer(system: inactiveDimmingSystem)
        borderApplier.onWindowLevelResolved = { [weak self] in
            self?.noteBorderChanged()
        }
        borderApplier.onDisplayScaleInvalidated = { [weak self] in
            guard let self else { return }
            invalidateBorderBounds()
            noteBorderChanged()
        }
        borderApplier.onCornerSampleResolved = { [weak self] in
            self?.noteBorderChanged()
        }
        scratchpadBackdrops.onPress = { [weak self] in self?.controller?.dismissScratchpad(on: $0) }
        inactiveBorders.onNeedsReconcile = { [weak self] in
            self?.noteBorderChanged()
        }
        configureParkingEdgeCallbacks(parkingEdgeMaskManager)
    }

    func noteBorderChanged() {
        scheduleReconcile(.borderOnly)
    }

    fileprivate func scheduleReconcile(_ scope: ReconcileScope) {
        let pending = pendingReconcileScope ?? scope
        pendingReconcileScope = pending.coalesced(with: scope)
        guard !reconcileScheduled else { return }
        reconcileScheduled = true
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated {
                self.flushScheduledReconcile()
            }
        }
        CFRunLoopWakeUp(mainRunLoop)
    }

    func noteRestackOccurred() {
        forceOrderingOnNextReconcile = true
        noteBorderChanged()
    }

    func reconcileWorkspacePresentationNow() {
        if pendingReconcileScope == .barsOnly { pendingReconcileScope = .fullScene }
        reconcileNow()
    }

    func reconcileNow() {
        let scope = pendingReconcileScope ?? .fullScene
        let forceOrdering = forceOrderingOnNextReconcile
        let refreshStatusBarBadges = pendingStatusBarBadgeRefresh
        reconcileScheduled = false
        forceOrderingOnNextReconcile = false
        pendingReconcileScope = nil
        pendingStatusBarBadgeRefresh = false
        switch scope {
        case .barsOnly:
            runBarsReconcile()
        case .borderOnly:
            runBorderReconcile(forceOrdering: forceOrdering)
            if refreshStatusBarBadges, let controller, controller.statusBarShowsWorkspaceBadges {
                controller.refreshStatusBar()
            }
        case .bordersAndBars:
            runBorderReconcile(forceOrdering: forceOrdering)
            runBarsReconcile(refreshStatusBarBadges: refreshStatusBarBadges)
        case .fullScene:
            runFullReconcile(forceOrdering: forceOrdering)
        }
        if inactiveDimmer.isDirty { reconcileInactiveDimming() }
        onPlacesChanged?(false)
    }

    func reconcileAnimationTick() {
        onPlacesChanged?(true)
        guard let controller, controller.settings.borders.enabled else { return }
        let world = WorldView(controller: controller)
        let desiredBorder = world.hasStartedServices
            ? SurfaceDerivation.deriveAnimationBorder(world: world, previous: appliedScene.border)
            : nil
        let outcome = borderApplier.apply(
            desiredBorder,
            forceOrdering: false,
            refreshCornerRadii: false
        )
        appliedScene.border = outcome.didApply ? desiredBorder : nil
        let inactiveNeedsRetry = reconcileInactiveBordersForAnimation(world, on: controller)
        if outcome.needsWindowLevelRetry || inactiveNeedsRetry {
            noteBorderChanged()
        }
    }

    func applyAcceptedNativeFullscreenSlots(
        _ slots: [WindowToken: NativeFullscreenSlotProjection],
        workspaceId: WorkspaceDescriptor.ID,
        displayId: CGDirectDisplayID,
        displayContext: NativeFullscreenDisplayContext
    ) {
        guard let controller else { return }
        let update = NativeFullscreenSurfaceProjectionUpdate(
            slots: slots,
            workspaceId: workspaceId,
            displayId: displayId,
            displayContext: displayContext
        )
        guard nativeFullscreenState.accept(update, controller: controller) else { return }

        var needsManagerApply = false
        for index in appliedScene.placeholders.indices {
            let previous = appliedScene.placeholders[index]
            guard previous.workspaceId == workspaceId,
                  let descriptor = nativeFullscreenState.descriptor(for: previous.originalToken)
            else { continue }

            let resolution = nativeFullscreenState.resolvedNativeFullscreenPlaceholder(
                descriptor,
                previous: previous,
                controller: controller
            )
            let next = resolution.update
            guard next != previous else { continue }

            appliedScene.placeholders[index] = next
            NativeFullscreenSurfaceTrace.traceSurfaceAppliedIfSignificant(
                next,
                previous: previous,
                reason: resolution.reason
            )
            if previous.originalToken == next.originalToken,
               previous.currentToken == next.currentToken,
               previous.workspaceId == next.workspaceId,
               previous.selected == next.selected,
               previous.visible == next.visible
            {
                controller.nativeFullscreenPlaceholderManager.moveForAnimation(next)
            } else {
                needsManagerApply = true
            }
        }

        if needsManagerApply {
            controller.nativeFullscreenPlaceholderManager.apply(appliedScene.placeholders)
        }
    }

    private func flushScheduledReconcile() {
        guard reconcileScheduled else { return }
        reconcileNow()
    }
}

extension SurfaceReconciler {
    private func runFullReconcile(forceOrdering: Bool) {
        BorderOpMetricsRecorder.shared.noteFullScenePass()
        guard let controller else { return }
        let world = makeBorderWorldView(controller)
        nativeFullscreenState.prepareForReconcile(
            servicesStarted: world.hasStartedServices,
            workspaceManager: controller.workspaceManager
        )
        var desired = SurfaceDerivation.derive(world: world, retainedBounds: &settledBorderBounds)
        nativeFullscreenState.replaceDescriptors(desired.placeholders)
        desired.placeholders = desired.placeholders.map { descriptor in
            let previous = appliedScene.placeholders.first {
                $0.originalToken == descriptor.originalToken
            }
            let resolution = nativeFullscreenState.resolvedNativeFullscreenPlaceholder(
                descriptor,
                previous: previous,
                controller: controller
            )
            let resolved = resolution.update
            if resolved != previous {
                NativeFullscreenSurfaceTrace.traceSurfaceAppliedIfSignificant(
                    resolved,
                    previous: previous,
                    reason: resolution.reason
                )
            }
            return resolved
        }
        let outcome = applyFull(
            desired,
            on: controller,
            forceOrdering: forceOrdering,
            refreshCornerRadii: shouldRefreshCornerRadii(for: desired.border, controller: controller)
        )
        let inactiveNeedsRetry = reconcileInactiveBorders(world, on: controller, forceOrdering: forceOrdering)
        if outcome.needsWindowLevelRetry || inactiveNeedsRetry {
            noteBorderChanged()
        }
        onSceneApplied?()
    }

    private func reconcileInactiveBorders(
        _ world: WorldView,
        on controller: WMController,
        forceOrdering: Bool
    ) -> Bool {
        guard drawsInactiveBorders(on: controller) else { return false }
        guard showsInactiveBorders(world) else {
            inactiveBorders.removeAll()
            return false
        }
        return inactiveBorders.apply(
            SurfaceDerivation.deriveInactiveBorders(world: world, bounds: &inactiveBorders.bounds),
            isTracked: { world.entry(for: $0) != nil },
            forceOrdering: forceOrdering,
            refreshCornerRadii: { shouldRefreshCornerRadii(for: $0, controller: controller) }
        )
    }

    private func reconcileInactiveBordersForAnimation(_ world: WorldView, on controller: WMController) -> Bool {
        guard drawsInactiveBorders(on: controller), showsInactiveBorders(world) else { return false }
        return inactiveBorders.apply(
            SurfaceDerivation.deriveAnimationInactiveBorders(world: world, previous: inactiveBorders.applied),
            isTracked: { world.entry(for: $0) != nil },
            forceOrdering: false,
            refreshCornerRadii: { _ in false }
        )
    }

    private func showsInactiveBorders(_ world: WorldView) -> Bool {
        world.hasStartedServices && world.borderConfig.enabled
    }

    private func drawsInactiveBorders(on controller: WMController) -> Bool {
        let revision = controller.settings.layoutConfigurationRevision
        if let inactiveBorderSetting, inactiveBorderSetting.revision == revision {
            return inactiveBorderSetting.isOn
        }
        let isOn = controller.settings.borders.inactiveEnabled
        inactiveBorderSetting = (revision, isOn)
        controller.drawsInactiveBorders = isOn
        if !isOn { inactiveBorders.removeAll() }
        return isOn
    }

    private func runBorderReconcile(forceOrdering: Bool, beforePreviewUncover: Bool = false) {
        BorderOpMetricsRecorder.shared.noteBorderOnlyPass()
        guard let controller else { return }
        let world = makeBorderWorldView(controller)
        let desiredBorder = world.hasStartedServices
            ? SurfaceDerivation.deriveBorder(world: world, retainedBounds: &settledBorderBounds)
            : nil
        let outcome = applyReconciledBorder(
            desiredBorder, forceOrdering: forceOrdering,
            refreshCornerRadii: shouldRefreshCornerRadii(for: desiredBorder, controller: controller),
            beforePreviewUncover: beforePreviewUncover
        )
        if forceOrdering {
            applyTabRails(controller, appliedScene.tabRails, true)
            applyNativeFullscreenPlaceholders(controller, appliedScene.placeholders, true)
            if scratchpadBackdrops.isShown {
                scratchpadBackdrops.reorder(animated: controller.motionPolicy.animationsEnabled)
            }
        }
        appliedScene.border = outcome.didApply ? desiredBorder : nil
        let inactiveNeedsRetry = reconcileInactiveBorders(world, on: controller, forceOrdering: forceOrdering)
        if outcome.needsWindowLevelRetry || inactiveNeedsRetry {
            noteBorderChanged()
        }
    }

    private func shouldRefreshCornerRadii(
        for border: DesiredBorderSurface?,
        controller: WMController
    ) -> Bool {
        guard let border,
              let workspaceId = controller.workspaceManager.workspace(for: border.token)
        else { return false }
        return !controller.workspaceManager.animationDriver.hasMotion(in: workspaceId)
            && !controller.axManager.hasPendingFrameWrite(for: border.windowId)
    }

    private func applyFull(
        _ desired: DesiredSurfaceScene,
        on controller: WMController,
        forceOrdering: Bool,
        refreshCornerRadii: Bool
    ) -> BorderSurfaceApplyResult {
        controller.workspaceBarManager.apply(desired.bars)
        controller.workspaceBarManager.applyIslands(desired.islands)
        if controller.scriptLayoutObserver != nil {
            ConfigScriptEventObservers.publishLayoutChange(
                from: appliedScene.niriColumns, to: desired.niriColumns, controller: controller
            )
        }
        controller.publishWorkspaceDataChanges(from: appliedScene, to: desired)
        let borderOutcome = applyReconciledBorder(
            desired.border,
            forceOrdering: forceOrdering,
            refreshCornerRadii: refreshCornerRadii
        )
        if desired.tabRails != appliedScene.tabRails || desired.tabRailStyle != appliedScene
            .tabRailStyle || forceOrdering
        {
            applyTabRails(controller, desired.tabRails, forceOrdering)
        }
        if desired.placeholders != appliedScene.placeholders || forceOrdering {
            applyNativeFullscreenPlaceholders(controller, desired.placeholders, forceOrdering)
        }
        parkingEdgeMaskManager.apply(desired.parkingEdgeMasks)
        reconcileScratchpadBackdrops(on: controller, forceOrdering: forceOrdering)
        if showsDragSign { controller.mouseEventHandler.refreshDragLanding() }
        appliedScene = desired
        controller.publishPointerEdgeTopology()
        if !borderOutcome.didApply {
            appliedScene.border = nil
        }
        return borderOutcome
    }
}

extension SurfaceReconciler {
    func noteWorldChanged() {
        scheduleReconcile(.fullScene)
    }

    func noteBordersAndBarsChanged() {
        scheduleReconcile(.bordersAndBars)
    }

    fileprivate func runBarsReconcile(refreshStatusBarBadges: Bool = false) {
        guard let controller else { return }
        let world = WorldView(controller: controller)
        let bars = world.hasStartedServices ? world.barSurfaces() : []
        controller.workspaceBarManager.apply(bars)
        controller.publishWorkspaceBarDataChanges(
            from: appliedScene.bars, to: bars, refreshStatusBarBadges: refreshStatusBarBadges
        )
        appliedScene.bars = bars
    }
}

extension SurfaceReconciler {
    func fadeFocusBorder(afterSwitchTo workspaceId: WorkspaceDescriptor.ID) {
        guard let controller, controller.settings.workspaces.focusBorderFadeIn,
              controller.motionPolicy.animationsEnabled, controller.settings.borders.enabled
        else { return }
        armWorkspaceBorderFade(afterSwitchTo: workspaceId, on: controller)
    }

    private func armWorkspaceBorderFade(
        afterSwitchTo workspaceId: WorkspaceDescriptor.ID,
        on controller: WMController
    ) {
        guard controller.activeWorkspace()?.id == workspaceId else { return }
        let manager = controller.workspaceManager
        guard let token = manager.pendingFocusedToken ?? manager.borderFocusToken,
              manager.workspace(for: token) == workspaceId
        else { return }
        pendingWorkspaceBorderFadeWorkspaceId = workspaceId
        pendingWorkspaceBorderFadeToken = token
        runBorderReconcile(forceOrdering: false, beforePreviewUncover: true)
    }

    func cancelWorkspaceBorderFade() {
        clearPendingWorkspaceBorderFade()
        borderApplier.cancelWorkspaceFade()
    }

    private func clearPendingWorkspaceBorderFade() {
        pendingWorkspaceBorderFadeToken = nil
        pendingWorkspaceBorderFadeWorkspaceId = nil
    }

    private func applyReconciledBorder(
        _ desired: DesiredBorderSurface?,
        forceOrdering: Bool,
        refreshCornerRadii: Bool,
        beforePreviewUncover: Bool = false
    ) -> BorderSurfaceApplyResult {
        let fadeInDuration = pendingWorkspaceBorderFadeToken == nil
            ? nil : consumeWorkspaceBorderFade(for: desired, beforePreviewUncover: beforePreviewUncover)
        return borderApplier.apply(
            desired,
            forceOrdering: forceOrdering,
            refreshCornerRadii: refreshCornerRadii,
            fadeInDuration: fadeInDuration
        )
    }

    private func consumeWorkspaceBorderFade(
        for desired: DesiredBorderSurface?,
        beforePreviewUncover: Bool
    ) -> TimeInterval? {
        guard let token = pendingWorkspaceBorderFadeToken,
              let workspaceId = pendingWorkspaceBorderFadeWorkspaceId, let controller
        else { return nil }
        let manager = controller.workspaceManager
        let pendingFocus = manager.pendingFocusedToken
        if controller.activeWorkspace()?.id != workspaceId || manager.workspace(for: token) != workspaceId {
            clearPendingWorkspaceBorderFade()
        } else if desired?.token == token, pendingFocus == nil || pendingFocus == token {
            clearPendingWorkspaceBorderFade()
            guard desired?.presentation == nil, beforePreviewUncover || appliedScene.border?.token != token
                || appliedScene.border?.presentation != nil
            else { return nil }
            return controller.settings.workspaces.focusBorderFadeInDuration
        } else if pendingFocus != token {
            clearPendingWorkspaceBorderFade()
        }
        return nil
    }

    func hideNativeBorder(for token: WindowToken) {
        invalidateBorderBounds(for: token.windowId)
        inactiveBorders.hide(token)
        guard let border = appliedScene.border, border.token == token, border.presentation == nil else { return }
        borderApplier.apply(nil, forceOrdering: false)
        appliedScene.border = nil
    }

    func cleanupBorder() {
        invalidateBorderBounds()
        clearPendingWorkspaceBorderFade()
        borderApplier.cleanup()
        inactiveBorders.removeAll()
        appliedScene.border = nil
    }

    func cleanup() {
        overlayOrderCheckTask?.cancel()
        overlayOrderCheckTask = nil
        pendingOverlaySelection = nil
        reconcileScheduled = false
        forceOrderingOnNextReconcile = false
        pendingReconcileScope = nil
        pendingStatusBarBadgeRefresh = false
        restoreInactiveDimming()
        cleanupBorder()
        parkingEdgeMaskManager.removeAll()
        scratchpadBackdrops.removeAll()
        controller?.mouseEventHandler.scratchpadBackdropAreas = []
        nativeFullscreenState.cleanup()
        appliedScene = .empty
        controller?.scriptLayoutObserver?.layoutBaseline = .waitingForServices
    }

    func ringWindowId(orderedAbove target: UInt32) -> UInt32? {
        borderApplier.ringWindowId(orderedAbove: target)
    }

    func restoreRingOrdering(above token: WindowToken) {
        borderApplier.restoreRingOrdering(above: token)
    }

    func noteInvalidation(_ scope: SessionSurfaceInvalidationScope) {
        switch scope {
        case .full:
            noteWorldChanged()
        case .bars:
            scheduleReconcile(.barsOnly)
        case .border:
            noteBorderChanged()
        case .layoutEdge:
            noteLayoutEdgeChanged(refreshBadges: true)
        }
    }

    func noteLayoutEdgeChanged(refreshBadges: Bool) {
        let needsFullScene = !appliedScene.tabRails.isEmpty || controller?.hasNiriColumnSummaryConsumers == true
        if refreshBadges, !needsFullScene, statusBarSettings.workspaceBadgesEnabled {
            pendingStatusBarBadgeRefresh = true
        }
        scheduleReconcile(needsFullScene ? .fullScene : .borderOnly)
    }

    func reapplyParkingEdgeMasks() {
        parkingEdgeMaskManager.apply(appliedScene.parkingEdgeMasks)
    }
}
