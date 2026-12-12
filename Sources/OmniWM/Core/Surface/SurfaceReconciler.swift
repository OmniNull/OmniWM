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
    private(set) var pendingReconcileScope: ReconcileScope?
    private(set) var borderOrderCheckTask: Task<Void, Never>?
    private(set) var pendingStatusBarBadgeRefresh = false
    private var pendingWorkspaceBorderFadeToken: WindowToken?
    private var pendingWorkspaceBorderFadeWorkspaceId: WorkspaceDescriptor.ID?
    var settledBorderBounds: SettledBorderBounds?
    var frameRegistrationsAvailableForTesting: Bool?
    fileprivate let borderApplier: BorderSurfaceApplier
    private let parkingEdgeMaskManager = ParkingEdgeMaskManager()
    private let statusBarSettings: StatusBarSettings
    private let applyTabRails: TabRailApply
    private let applyNativeFullscreenPlaceholders: NativeFullscreenPlaceholderApply
    private let isWindowBelow: @MainActor (CGWindowID, CGWindowID) -> Bool
    let nativeFullscreenState = NativeFullscreenSurfaceState()
    private(set) var appliedScene = DesiredSurfaceScene.empty
    var inactiveDimmer: InactiveWindowDimmer

    func nativeFullscreenDiagnosticsSnapshot() -> FullscreenSurfaceDiagnosticsSnapshot {
        nativeFullscreenState.diagnostics(applied: appliedScene.placeholders, controller: controller)
    }

    init(
        controller: WMController,
        borderApplier: BorderSurfaceApplier = BorderSurfaceApplier(),
        applyTabRails: @escaping TabRailApply = { controller, infos, forceOrdering in
            controller.tabRailManager.updateRails(
                infos, forceOrdering: forceOrdering, style: controller.tabRailStyle
            )
        },
        applyNativeFullscreenPlaceholders: @escaping NativeFullscreenPlaceholderApply = {
            controller,
            placeholders,
            forceOrdering in
            controller.nativeFullscreenPlaceholderManager.apply(
                placeholders,
                forceOrdering: forceOrdering
            )
        },
        isWindowBelow: @escaping @MainActor (CGWindowID, CGWindowID) -> Bool = { window, target in
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenBelowWindow, target) as? [[String: Any]]
            return windows?.contains { $0[kCGWindowNumber as String] as? CGWindowID == window } == true
        },
        inactiveDimmingSystem: InactiveDimmingSystem = .live
    ) {
        self.controller = controller
        self.borderApplier = borderApplier
        statusBarSettings = controller.settings.statusBar
        self.applyTabRails = applyTabRails
        self.applyNativeFullscreenPlaceholders = applyNativeFullscreenPlaceholders
        self.isWindowBelow = isWindowBelow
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
    }

    func reconcileAnimationTick() {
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
        if outcome.needsWindowLevelRetry {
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

    func applyAcceptedTabRailGeometry(
        _ commands: [TabRailGeometryCommand],
        workspaceId: WorkspaceDescriptor.ID,
        displayId: CGDirectDisplayID
    ) {
        guard !commands.isEmpty,
              let controller,
              controller.hasStartedServices,
              let monitor = controller.workspaceManager.monitor(for: workspaceId),
              monitor.displayId == displayId,
              controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id == workspaceId
        else {
            return
        }
        controller.tabRailManager.applyAnimationGeometry(commands, in: workspaceId)
    }

    private func flushScheduledReconcile() {
        guard reconcileScheduled else { return }
        reconcileNow()
    }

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
        if outcome.needsWindowLevelRetry {
            noteBorderChanged()
        }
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
        }
        appliedScene.border = outcome.didApply ? desiredBorder : nil
        if outcome.needsWindowLevelRetry {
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
        guard let border = appliedScene.border, border.token == token, border.presentation == nil else { return }
        borderApplier.apply(nil, forceOrdering: false)
        appliedScene.border = nil
    }

    func cleanupBorder() {
        invalidateBorderBounds()
        borderOrderCheckTask?.cancel()
        borderOrderCheckTask = nil
        clearPendingWorkspaceBorderFade()
        borderApplier.cleanup()
        appliedScene.border = nil
    }

    func cleanup() {
        reconcileScheduled = false
        forceOrderingOnNextReconcile = false
        pendingReconcileScope = nil
        pendingStatusBarBadgeRefresh = false
        restoreInactiveDimming()
        cleanupBorder()
        parkingEdgeMaskManager.removeAll()
        nativeFullscreenState.cleanup()
        appliedScene = .empty
        controller?.scriptLayoutObserver?.layoutBaseline = .waitingForServices
    }

    func ringWindowId(orderedAbove target: UInt32) -> UInt32? {
        borderApplier.ringWindowId(orderedAbove: target)
    }

    func recheckBorderOrderingAfterMouseUp(at location: CGPoint) {
        guard let border = appliedScene.border, border.frame.contains(location),
              controller?.workspaceManager.nativeManagedFocusToken == border.token,
              let target = CGWindowID(exactly: border.token.windowId),
              let ring = ringWindowId(orderedAbove: target)
        else { return }

        borderOrderCheckTask?.cancel()
        borderOrderCheckTask = Task { [weak self] in
            defer {
                if !Task.isCancelled { self?.borderOrderCheckTask = nil }
            }
            // The app can raise its focused window after the mouse-up event without sending an order notification.
            for delay in [Duration.milliseconds(100), .milliseconds(400)] {
                try? await Task.sleep(for: delay)
                guard let self, !Task.isCancelled,
                      let controller, controller.isEnabled, !controller.isLockScreenActive,
                      controller.workspaceManager.nativeManagedFocusToken == border.token,
                      appliedScene.border?.token == border.token,
                      ringWindowId(orderedAbove: target) == ring
                else { return }
                if isWindowBelow(ring, target) { noteRestackOccurred() }
            }
        }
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
