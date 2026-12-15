// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension LayoutRefreshController {
    struct HideTarget {
        let entry: WindowState
        let monitor: Monitor
        let side: HideSide
    }

    private enum HideOperationResolution {
        case movable(WindowPositionPlan, hiddenState: HiddenState)
        case alreadyHidden(WindowPositionPlan, hiddenState: HiddenState)
        case unavailable
    }

    private func resolveHideOperation(
        for entry: WindowState,
        monitor: Monitor,
        side: HideSide,
        reason: HideReason,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]? = nil,
        animationTick: Bool = false,
        trustsKnownFrames: Bool = false,
        preserveWorkspaceInactive: Bool = true,
        observedFrame: CGRect? = nil,
        observingParkBounds: ParkBoundsObservation? = nil
    ) -> HideOperationResolution {
        guard let controller else { return .unavailable }
        let preferredFrame = observedFrame
            ?? (animationTick ? controller.axManager.lastAppliedFrame(for: entry.windowId) : nil)
            ?? (trustsKnownFrames ? controller.axManager.knownFrame(for: entry.windowId) : nil)
        let liveFrame = preferredFrame == nil ? fastFrame(for: entry.token, axRef: entry.axRef) : nil
        var resolvedFrame = preferredFrame ?? liveFrame
            ?? controller.axManager.lastAppliedFrame(for: entry.windowId)
        if resolvedFrame == nil, !animationTick, let axRef = entry.axRef {
            resolvedFrame = try? AXWindowService.frame(axRef)
        }
        guard var frame = resolvedFrame else { return .unavailable }
        if animationTick, let liveOrigin = controller.axManager.skyLightLivePosition(for: entry.windowId) {
            frame.origin = liveOrigin
        }
        let hiddenState = updatedHiddenState(
            for: entry,
            frame: frame,
            monitor: monitor,
            policy: .init(side: side, reason: reason, preserveWorkspaceInactive: preserveWorkspaceInactive)
        )

        guard let origin = liveFrameHideOrigin(
            for: frame,
            monitor: monitor,
            side: side,
            reason: reason,
            hiddenPlacementMonitors: hiddenPlacementMonitors
        ) else {
            return .unavailable
        }

        let moveEpsilon: CGFloat = 0.01
        if abs(frame.origin.x - origin.x) < moveEpsilon,
           abs(frame.origin.y - origin.y) < moveEpsilon
        {
            if let observingParkBounds, let liveFrame, liveFrame.origin == origin {
                noteSettledParkBounds(
                    liveFrame,
                    for: entry,
                    observing: observingParkBounds,
                    controller: controller
                )
            }
            return .alreadyHidden(
                WindowPositionPlan(entry: entry, frame: CGRect(origin: origin, size: frame.size)),
                hiddenState: hiddenState
            )
        }
        return .movable(
            WindowPositionPlan(entry: entry, frame: CGRect(origin: origin, size: frame.size)),
            hiddenState: hiddenState
        )
    }

    private func updatedHiddenState(
        for entry: WindowState,
        frame: CGRect,
        monitor: Monitor,
        policy: HiddenStatePolicy
    ) -> HiddenState {
        guard let controller else {
            return HiddenState(
                proportionalPosition: .zero,
                referenceMonitorId: nil,
                reason: hiddenWindowReason(
                    for: policy,
                    existingState: nil
                )
            )
        }

        let existingState = controller.workspaceManager.hiddenState(for: entry.token)
        let proportionalPosition: CGPoint
        let referenceMonitorId: Monitor.ID?

        if let existingState {
            proportionalPosition = existingState.proportionalPosition
            referenceMonitorId = existingState.referenceMonitorId
        } else {
            let center = frame.center
            let referenceMonitor = center.monitorApproximation(in: controller.workspaceManager.monitors) ?? monitor
            proportionalPosition = self.proportionalPosition(topLeft: frame.topLeftCorner, in: referenceMonitor.frame)
            referenceMonitorId = referenceMonitor.id
        }

        return HiddenState(
            proportionalPosition: proportionalPosition,
            referenceMonitorId: referenceMonitorId,
            reason: hiddenWindowReason(
                for: policy,
                existingState: existingState
            )
        )
    }

    private func hiddenWindowReason(
        for policy: HiddenStatePolicy,
        existingState: HiddenState?
    ) -> HiddenReason {
        if existingState?.isScratchpad == true, policy.reason != .scratchpad {
            return .scratchpad
        }

        if policy.preserveWorkspaceInactive,
           existingState?.workspaceInactive == true,
           policy.reason == .layoutTransient
        {
            return .workspaceInactive
        }

        switch policy.reason {
        case .workspaceInactive:
            return .workspaceInactive
        case .layoutTransient:
            return .layoutTransient(policy.side)
        case .scratchpad:
            return .scratchpad
        }
    }

    @discardableResult
    func hideWindow(
        _ entry: WindowState,
        monitor: Monitor,
        side: HideSide,
        reason: HideReason,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]? = nil,
        observedFrame: CGRect? = nil
    ) -> Bool {
        guard let controller else { return false }
        if entry.target.hostedMetadata != nil {
            return hideHostedWindow(
                entry,
                monitor: monitor,
                side: side,
                reason: reason,
                preserveWorkspaceInactive: true
            )
        }
        let frameEntry = (pid: entry.pid, windowId: entry.windowId)
        switch resolveHideOperation(
            for: entry,
            monitor: monitor,
            side: side,
            reason: reason,
            hiddenPlacementMonitors: hiddenPlacementMonitors,
            observedFrame: observedFrame
        ) {
        case let .movable(plan, hiddenState):
            controller.workspaceManager.setHiddenState(hiddenState, for: entry.token)
            controller.axManager.cancelPendingFrameJobs([frameEntry], reason: "hide")
            controller.axManager.suppressFrameWrites([frameEntry])
            applyParkPositionPlans([plan], movablePlans: [plan], animationTick: false)
            return true
        case let .alreadyHidden(plan, hiddenState):
            controller.workspaceManager.setHiddenState(hiddenState, for: entry.token)
            controller.axManager.cancelPendingFrameJobs([frameEntry], reason: "hide")
            controller.axManager.suppressFrameWrites([frameEntry])
            applyParkPositionPlans([plan], movablePlans: [], animationTick: false)
            return true
        case .unavailable:
            controller.axManager.cancelPendingFrameJobs([frameEntry], reason: "hide-unavailable")
            controller.axManager.suppressFrameWrites([frameEntry])
            return false
        }
    }

    func applyLayoutTransientHides(
        _ hiddenEntries: [(entry: WindowState, side: HideSide)],
        monitor: Monitor,
        isAnimationTick: Bool,
        preserveWorkspaceInactive: Bool,
        afterFrameWritesOf awaitedWindowIds: Set<Int> = [],
        requiresNativePark: Bool = false,
        trustsKnownFrames: Bool = false,
        beforeParking: () -> Void = {}
    ) {
        guard !hiddenEntries.isEmpty, let controller else { return beforeParking() }
        applyHides(
            hiddenEntries.map { HideTarget(entry: $0.entry, monitor: monitor, side: $0.side) },
            reason: .layoutTransient,
            hiddenPlacementMonitors: controller.workspaceManager.monitors.map(HiddenPlacementMonitorContext.init),
            isAnimationTick: isAnimationTick,
            preserveWorkspaceInactive: preserveWorkspaceInactive,
            afterFrameWritesOf: awaitedWindowIds,
            requiresNativePark: requiresNativePark,
            trustsKnownFrames: trustsKnownFrames,
            beforeParking: beforeParking
        )
    }

    func applyHides(
        _ targets: [HideTarget],
        reason: HideReason,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext],
        isAnimationTick: Bool = false,
        preserveWorkspaceInactive: Bool = true,
        afterFrameWritesOf awaitedWindowIds: Set<Int> = [],
        requiresNativePark: Bool = false,
        trustsKnownFrames: Bool = false,
        beforeParking: () -> Void = {}
    ) {
        guard !targets.isEmpty, let controller else { return beforeParking() }
        let observationEpoch = isAnimationTick ? nil : primeHideFrames(
            for: targets, mayObserve: reason == .workspaceInactive, trustsKnownFrames: trustsKnownFrames,
            controller: controller
        )
        var hiddenJobs: [(pid: pid_t, windowId: Int)] = []
        hiddenJobs.reserveCapacity(targets.count)
        var parkPlans: [WindowPositionPlan] = []
        parkPlans.reserveCapacity(targets.count)
        var movableParkPlans: [WindowPositionPlan] = []
        movableParkPlans.reserveCapacity(targets.count)

        for target in targets {
            let entry = target.entry
            if routeHostedHide(target, reason: reason, preserveInactive: preserveWorkspaceInactive) { continue }
            let observation = parkBoundsObservation(for: target, epoch: observationEpoch, controller: controller)
            switch resolveHideOperation(
                for: entry,
                monitor: target.monitor,
                side: target.side,
                reason: reason,
                hiddenPlacementMonitors: hiddenPlacementMonitors,
                animationTick: isAnimationTick,
                trustsKnownFrames: trustsKnownFrames,
                preserveWorkspaceInactive: preserveWorkspaceInactive,
                observedFrame: reusableParkFrame(for: entry.token, matching: observation, controller: controller),
                observingParkBounds: observation
            ) {
            case let .movable(movePlan, hiddenState):
                controller.workspaceManager.setHiddenState(hiddenState, for: entry.token)
                hiddenJobs.append((entry.pid, entry.windowId))
                parkPlans.append(movePlan)
                movableParkPlans.append(movePlan)
            case let .alreadyHidden(plan, hiddenState):
                controller.workspaceManager.setHiddenState(hiddenState, for: entry.token)
                hiddenJobs.append((entry.pid, entry.windowId))
                parkPlans.append(plan)
            case .unavailable:
                hiddenJobs.append((entry.pid, entry.windowId))
            }
        }

        let positionOnly = isAnimationTick && !requiresNativePark
        let retainSizes = positionOnly && reason == .layoutTransient && !preserveWorkspaceInactive
        suppressHiddenJobs(hiddenJobs, using: controller.axManager, preservingSizesFor: retainSizes ? parkPlans : [])
        beforeParking()
        guard !parkPlans.isEmpty else { return }
        applyParkPositionPlans(
            parkPlans, movablePlans: movableParkPlans,
            animationTick: positionOnly, afterFrameWritesOf: awaitedWindowIds
        )
    }

    private func suppressHiddenJobs(
        _ jobs: [(pid: pid_t, windowId: Int)], using manager: AXManager, preservingSizesFor plans: [WindowPositionPlan]
    ) {
        guard !jobs.isEmpty else { return }
        var preservedSizes: Set<Int> = []
        for plan in plans where manager.canRetainSizeWhileParking(plan.entry.token, matching: plan.frame) {
            preservedSizes.insert(plan.entry.windowId)
        }
        manager.cancelPendingFrameJobs(jobs, reason: "hide-batch")
        manager.suppressFrameWrites(jobs, preservingVerifiedSizes: preservedSizes)
    }

    private func noteSettledParkBounds(
        _ frame: CGRect,
        for entry: borrowing WindowState,
        observing observation: ParkBoundsObservation,
        controller: borrowing WMController
    ) {
        guard let windowId = UInt32(exactly: entry.windowId),
              controller.axEventHandler.hasSuccessfulWindowSubscription(windowId),
              !Self.hasOutstandingFrameWrite(for: entry.token, axManager: controller.axManager)
        else { return }
        controller.axManager.parkLedger.noteObservedParkBounds(frame, entry: entry, observation: observation)
    }

    private func primeHideFrames(
        for targets: borrowing [HideTarget],
        mayObserve: Bool,
        trustsKnownFrames: Bool,
        controller: borrowing WMController
    ) -> ParkBoundsObservationEpoch? {
        let epoch = parkObservationEpoch(
            controller: controller, eligible: mayObserve && !trustsKnownFrames
        )
        primeFrames(for: targets) { target in
            if trustsKnownFrames { return controller.axManager.hasKnownFrame(for: target.entry.windowId) }
            guard let observation = parkBoundsObservation(for: target, epoch: epoch, controller: controller) else {
                return false
            }
            return reusableParkFrame(for: target.entry.token, matching: observation, controller: controller) != nil
        }
        return epoch
    }

    @inline(__always)
    private func reusableParkFrame(
        for token: WindowToken,
        matching observation: ParkBoundsObservation?,
        controller: borrowing WMController
    ) -> CGRect? {
        guard let observation else { return nil }
        let axManager = controller.axManager
        guard let frame = axManager.parkLedger.observedParkBounds(
                  for: token.windowId,
                  matching: observation
              ),
              !Self.hasOutstandingFrameWrite(for: token, axManager: axManager)
        else { return nil }
        return frame
    }

    @inline(__always)
    private static func hasOutstandingFrameWrite(for token: WindowToken, axManager: borrowing AXManager) -> Bool {
        axManager.hasLedgerFrameWrite(for: token.windowId) || hasOutstandingMailboxFrameWrite(for: token)
    }

    @inline(never)
    private static func hasOutstandingMailboxFrameWrite(for token: WindowToken) -> Bool {
        AppAXContextRegistry.hasOutstandingFrameWrite(for: token)
    }

    private func parkObservationEpoch(
        controller: borrowing WMController,
        eligible: Bool
    ) -> ParkBoundsObservationEpoch? {
        guard eligible,
              parkFrameRegistrationsAvailableForTesting ?? CGSEventObserver.shared.hasParkObservationRegistrations,
              !SkyLight.shared.isTransactionScopeActive,
              !controller.eventIntake.isDeliveringEvents,
              !controller.eventIntake.hasPendingEvents
        else { return nil }
        let handler = controller.axEventHandler
        guard let revision = handler.currentWindowSubscriptionRevision else { return nil }
        return ParkBoundsObservationEpoch(
            subscriptionRevision: revision,
            geometryRevision: handler.frameObservations.parkedWindowGeometryRevision
        )
    }

    private func parkBoundsObservation(
        for target: borrowing HideTarget,
        epoch: ParkBoundsObservationEpoch?,
        controller: borrowing WMController
    ) -> ParkBoundsObservation? {
        guard let epoch,
              target.entry.hiddenState?.workspaceInactive == true,
              target.entry.layoutReason == .standard,
              case .external = target.entry.target,
              !hasPendingRevealTransaction(for: target.entry.windowId),
              !controller.workspaceManager.isWindowSuppressedByMacOS(target.entry)
        else { return nil }
        return ParkBoundsObservation(
            admission: target.entry.admission,
            monitorId: target.monitor.id,
            side: target.side,
            epoch: epoch,
            appVisibilityGeneration: controller.workspaceManager.appVisibilityGeneration(for: target.entry.pid)
        )
    }

    private func routeHostedHide(
        _ target: HideTarget, reason: HideReason, preserveInactive: Bool
    ) -> Bool {
        guard target.entry.target.hostedMetadata != nil else { return false }
        _ = hideHostedWindow(
            target.entry,
            monitor: target.monitor,
            side: target.side,
            reason: reason,
            preserveWorkspaceInactive: preserveInactive
        )
        return true
    }

    private func hideHostedWindow(
        _ entry: WindowState, monitor: Monitor, side: HideSide, reason: HideReason,
        preserveWorkspaceInactive: Bool
    ) -> Bool {
        guard let controller, let frame = controller.shellAppWindowManager.frame(for: entry.token) else { return false }
        let state = updatedHiddenState(
            for: entry, frame: frame, monitor: monitor,
            policy: .init(side: side, reason: reason, preserveWorkspaceInactive: preserveWorkspaceInactive)
        )
        controller.workspaceManager.setHiddenState(state, for: entry.token)
        return controller.shellAppWindowManager.setHidden(true, for: entry.token)
    }

    func liveFrameHideOrigin(
        for frame: CGRect,
        monitor: Monitor,
        side: HideSide,
        reason: HideReason,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]? = nil
    ) -> CGPoint? {
        guard let controller else { return nil }
        let orthogonalOrigin: CGFloat
        let requestedEdge: AxisHideEdge
        switch reason {
        case .workspaceInactive,
             .scratchpad:
            orthogonalOrigin = frame.origin.y
            requestedEdge = AxisHideEdge(encodedHideSide: side)
        case .layoutTransient:
            switch controller.settings.monitors.effectiveOrientation(for: monitor) {
            case .horizontal:
                orthogonalOrigin = frame.origin.y
                requestedEdge = AxisHideEdge(encodedHideSide: side)
            case .vertical:
                orthogonalOrigin = min(
                    monitor.visibleFrame.midY - frame.height / 2,
                    monitor.visibleFrame.maxY - frame.height
                ).roundedToPhysicalPixel(scale: monitor.backingScale)
                requestedEdge = .minimum
            }
        }
        return HiddenWindowPlacementResolver(
            monitor: HiddenPlacementMonitorContext(monitor),
            monitors: hiddenPlacementMonitors
                ?? controller.workspaceManager.monitors.map(HiddenPlacementMonitorContext.init)
        ).placement(
            for: frame.size,
            requestedEdge: requestedEdge,
            orthogonalOrigin: orthogonalOrigin,
            baseReveal: Self.hiddenWindowEdgeRevealEpsilon,
            orientation: .horizontal
        ).origin
    }
}

extension LayoutRefreshController {
    private struct HiddenStatePolicy {
        let side: HideSide
        let reason: HideReason
        let preserveWorkspaceInactive: Bool
    }
}
