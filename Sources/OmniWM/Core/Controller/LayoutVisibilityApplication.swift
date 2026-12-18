// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct LayoutVisibilityApplication {
    private let plan: WorkspaceLayoutPlan
    private let monitor: Monitor
    private let controller: WMController
    private let refreshController: LayoutRefreshController
    private let diff: WorkspaceLayoutDiff

    private var resolvedEntries: [WindowToken: WindowState] = [:]
    private var hiddenEntries: [(entry: WindowState, side: HideSide)] = []
    private var hiddenTokens: Set<WindowToken> = []
    private var shownEntries: [(entry: WindowState, hiddenState: HiddenState?)] = []
    private var restoreEntries: [(entry: WindowState, hiddenState: HiddenState)] = []
    private var restoreTokens: Set<WindowToken> = []
    private var frameChangeByToken: [WindowToken: CGRect] = [:]
    private var pendingRevealTransactionIdsByToken: [WindowToken: UInt64] = [:]
    private var blockedRevealTokens: Set<WindowToken> = []

    private var deferredVisibleAXTokens: Set<WindowToken> = []
    private var frameUpdates: [AXFrameApplicationTarget] = []
    private var terminalRecoveryFrameUpdates: [AXFrameApplicationTarget] = []
    private var revealFrameUpdates: [(target: AXFrameApplicationTarget, transactionId: UInt64)] = []
    private var deferredRevealFrameUpdates: [DeferredRevealFrameUpdate] = []
    private struct DeferredRevealFrameUpdate {
        let pid: pid_t
        let windowId: Int
        let frame: CGRect
        let token: WindowToken
    }

    init(
        plan: WorkspaceLayoutPlan,
        monitor: Monitor,
        controller: WMController,
        refreshController: LayoutRefreshController
    ) {
        self.plan = plan
        diff = plan.diff
        self.monitor = monitor
        self.controller = controller
        self.refreshController = refreshController
    }

    mutating func execute() {
        prepareVisibility()
        prepareRestores()
        beginReveals()
        guard let incoming = incomingColumnWindowIds() else {
            applyHiddenEntries()
            applyVisibleEntries()
            return
        }
        refreshController.applyLayoutTransientHides(
            hiddenEntries, monitor: monitor, isAnimationTick: false, preserveWorkspaceInactive: false,
            afterFrameWritesOf: incoming
        ) {
            applyVisibleEntries()
        }
    }

    private mutating func applyVisibleEntries() {
        restoreHiddenEntries()
        clearShownHiddenStates()
        unsuppressVisibleWindows()
        prepareFrames()
        applyFrames()
    }

    private func incomingColumnWindowIds() -> Set<Int>? {
        guard !hiddenEntries.isEmpty, plan.isActiveWorkspace,
              !plan.isAnimationTick, !plan.isSlideInFlight, !plan.isInteractiveResize, !plan.isInteractiveMove,
              diff.parksFullWidthNeighbors || !restoreEntries.isEmpty || !controller.axManager.deferredParkRequests
                  .isEmpty,
              controller.isNiriStrip(plan.workspaceId) else { return nil }
        var incoming = controller.axManager.deferredParkDependencies(for: hiddenTokens)
        if diff.parksFullWidthNeighbors {
            for (token, frame) in frameChangeByToken
                where !hiddenTokens.contains(token) && frame.intersects(plan.monitor.workingFrame)
            {
                incoming.insert(token.windowId)
            }
        }
        for (entry, hidden) in restoreEntries
            where hidden.offscreenSide != nil && entry.axRef != nil && frameChangeByToken[entry.token] != nil
        {
            incoming.insert(entry.windowId)
        }
        return incoming.isEmpty ? nil : incoming
    }

    private func applyHiddenEntries() {
        guard plan.isAnimationTick, plan.monitor.orientation == .vertical || diff.showsSharedEdgePreviews else {
            refreshController.applyLayoutTransientHides(
                hiddenEntries, monitor: monitor, isAnimationTick: plan.isAnimationTick,
                preserveWorkspaceInactive: !plan.isActiveWorkspace,
                trustsKnownFrames: plan.isSlideInFlight
            )
            return
        }
        var nativeParkEntries: [(entry: WindowState, side: HideSide)] = []
        var deferredParkEntries: [(entry: WindowState, side: HideSide)] = []
        for hidden in hiddenEntries {
            if diff.showsSharedEdgePreviews || hidden.side == AxisHideEdge.minimum.encodedHideSide,
               diff.edgeHiddenFrames[hidden.entry.token] != nil
               || controller.axManager.pendingParkFrameRequest(for: hidden.entry.windowId)?.pid == hidden.entry.pid
            {
                nativeParkEntries.append(hidden)
            } else {
                deferredParkEntries.append(hidden)
            }
        }
        refreshController.applyLayoutTransientHides(
            deferredParkEntries, monitor: monitor, isAnimationTick: true,
            preserveWorkspaceInactive: !plan.isActiveWorkspace
        )
        refreshController.applyLayoutTransientHides(
            nativeParkEntries, monitor: monitor, isAnimationTick: true,
            preserveWorkspaceInactive: !plan.isActiveWorkspace, requiresNativePark: true
        )
    }

    private mutating func prepareVisibility() {
        for change in diff.frameChanges {
            frameChangeByToken[change.token] = change.applicationFrame
        }

        for change in diff.visibilityChanges {
            switch change {
            case let .show(token):
                guard let entry = resolveEntry(for: token) else { continue }
                guard entry.layoutReason != .nativeFullscreen else { continue }
                shownEntries.append((entry, controller.workspaceManager.hiddenState(for: token)))
            case let .hide(token, side):
                hiddenTokens.insert(token)
                guard let entry = resolveEntry(for: token) else { continue }
                guard entry.layoutReason != .nativeFullscreen else { continue }
                hiddenEntries.append((entry, side))
            }
        }

        for change in diff.deferredHides {
            hiddenTokens.insert(change.token)
        }
    }

    private mutating func prepareRestores() {
        for restoreChange in diff.restoreChanges where !hiddenTokens.contains(restoreChange.token) {
            guard restoreTokens.insert(restoreChange.token).inserted,
                  let entry = resolveEntry(for: restoreChange.token)
            else {
                continue
            }
            guard entry.layoutReason != .nativeFullscreen else { continue }
            restoreEntries.append((entry, restoreChange.hiddenState))
        }

        for (entry, hiddenState) in shownEntries
            where !hiddenTokens.contains(entry.token) && !isDeferredReveal(entry.token)
        {
            guard let hiddenState, restoreTokens.insert(entry.token).inserted else { continue }
            restoreEntries.append((entry, hiddenState))
        }
    }

    private mutating func beginReveals() {
        for (entry, hiddenState) in restoreEntries {
            beginReveal(entry, hiddenState: hiddenState)
        }
        for (entry, hiddenState) in shownEntries where !restoreTokens.contains(entry.token) {
            guard let hiddenState else { continue }
            beginReveal(entry, hiddenState: hiddenState)
        }
    }

    private mutating func beginReveal(_ entry: WindowState, hiddenState: HiddenState) {
        guard refreshController.shouldUsePendingRevealTransaction(
            for: entry,
            hiddenState: hiddenState
        ) else {
            return
        }
        if let targetFrame = frameChangeByToken[entry.token] {
            if let transactionId = refreshController.beginPendingRevealTransaction(
                for: entry,
                hiddenState: hiddenState,
                targetFrame: targetFrame,
                monitor: monitor
            ) {
                pendingRevealTransactionIdsByToken[entry.token] = transactionId
            } else {
                blockedRevealTokens.insert(entry.token)
            }
        } else if refreshController.hasPendingRevealTransaction(for: entry.windowId) {
            blockedRevealTokens.insert(entry.token)
        }
    }

    private mutating func restoreHiddenEntries() {
        if !restoreEntries.isEmpty {
            var frameBackedLayoutTransientTokens: Set<WindowToken> = []
            frameBackedLayoutTransientTokens.reserveCapacity(restoreEntries.count)
            let restorePlans: [LayoutRefreshController.WindowPositionPlan] = restoreEntries
                .compactMap { entry, hiddenState in
                    guard !blockedRevealTokens.contains(entry.token),
                          pendingRevealTransactionIdsByToken[entry.token] == nil
                    else { return nil }
                    if let plannedFrame = LayoutDiffExecutor.frameBackedLayoutTransientRestoreFrame(
                        hiddenState: hiddenState,
                        frameChange: frameChangeByToken[entry.token]
                    ) {
                        frameBackedLayoutTransientTokens.insert(entry.token)
                        return LayoutRefreshController.WindowPositionPlan(
                            entry: entry,
                            frame: plannedFrame
                        )
                    }
                    return refreshController.makeRestorePositionPlan(
                        for: entry,
                        monitor: monitor,
                        hiddenState: hiddenState
                    )
                }
            deferredVisibleAXTokens = refreshController.applyPositionPlans(
                restorePlans,
                deferringVisibleAXFor: frameBackedLayoutTransientTokens
            )

            for (entry, _) in restoreEntries
                where pendingRevealTransactionIdsByToken[entry.token] == nil
                && !blockedRevealTokens.contains(entry.token)
            {
                controller.workspaceManager.setHiddenState(nil, for: entry.token)
            }
        }
    }

    private func clearShownHiddenStates() {
        if !shownEntries.isEmpty {
            for (entry, _) in shownEntries
                where !restoreTokens.contains(entry.token)
                && pendingRevealTransactionIdsByToken[entry.token] == nil
                && !blockedRevealTokens.contains(entry.token)
                && !isDeferredReveal(entry.token)
            {
                controller.workspaceManager.setHiddenState(nil, for: entry.token)
            }
        }
    }

    private func unsuppressVisibleWindows() {
        if !restoreEntries.isEmpty || !shownEntries.isEmpty {
            var visibleJobs: [(pid: pid_t, windowId: Int)] = []
            visibleJobs.reserveCapacity(restoreEntries.count + shownEntries.count)
            var seenTokens: Set<WindowToken> = []

            for (entry, _) in restoreEntries
                where !blockedRevealTokens.contains(entry.token)
                && seenTokens.insert(entry.token).inserted
            {
                if entry.axRef != nil { visibleJobs.append((entry.pid, entry.windowId)) }
            }

            for (entry, _) in shownEntries
                where !blockedRevealTokens.contains(entry.token)
                && seenTokens.insert(entry.token).inserted
            {
                if entry.axRef != nil { visibleJobs.append((entry.pid, entry.windowId)) }
            }

            if !visibleJobs.isEmpty {
                controller.axManager.unsuppressFrameWrites(visibleJobs)
            }
        }
    }

    private mutating func resolveEntry(for token: WindowToken) -> WindowState? {
        if let cached = resolvedEntries[token] {
            return cached
        }
        guard let entry = controller.workspaceManager.entry(for: token) else {
            return nil
        }
        resolvedEntries[token] = entry
        return entry
    }

    private func isDeferredReveal(_ token: WindowToken) -> Bool {
        diff.deferredHides.contains { $0.revealToken == token }
    }
}

extension LayoutVisibilityApplication {
    private mutating func prepareFrames() {
        frameUpdates.reserveCapacity(diff.frameChanges.count)
        revealFrameUpdates.reserveCapacity(pendingRevealTransactionIdsByToken.count)
        deferredRevealFrameUpdates.reserveCapacity(diff.deferredHides.count)

        for change in diff.frameChanges {
            guard !hiddenTokens.contains(change.token),
                  let entry = resolveEntry(for: change.token),
                  !blockedRevealTokens.contains(change.token)
            else {
                continue
            }
            guard entry.layoutReason != .nativeFullscreen else { continue }
            guard let axRef = entry.axRef else {
                applyHostedFrame(change, entry: entry)
                continue
            }
            if deferredVisibleAXTokens.contains(change.token) {
                controller.axManager.markWindowActive(entry.windowId)
                controller.axManager.forceApplyNextFrame(for: entry.windowId)
            }
            if pendingRevealTransactionIdsByToken[change.token] != nil {
                controller.axManager.forceApplyNextFrame(for: entry.windowId)
            }
            if let transactionId = pendingRevealTransactionIdsByToken[change.token] {
                revealFrameUpdates.append((
                    target: AXFrameApplicationTarget(
                        pid: entry.pid, window: axRef, frame: change.applicationFrame,
                        widthPresetGeneration: change.widthPresetGeneration
                    ),
                    transactionId: transactionId
                ))
            } else {
                if isDeferredReveal(change.token) {
                    controller.axManager.forceApplyNextFrame(for: entry.windowId)
                    deferredRevealFrameUpdates.append(
                        DeferredRevealFrameUpdate(
                            pid: entry.pid,
                            windowId: entry.windowId,
                            frame: change.applicationFrame,
                            token: change.token
                        )
                    )
                    continue
                }
                prepareOrdinaryFrame(change, entry: entry)
            }
        }
    }

    private func applyHostedFrame(_ change: LayoutFrameChange, entry: WindowState) {
        guard controller.shellAppWindowManager.setFrame(
            change.applicationFrame,
            for: entry.token,
            components: change.components
        )
        else { return }
        controller.shellAppWindowManager.setHidden(false, for: entry.token)
        guard isDeferredReveal(entry.token) else { return }
        let hides = diff.deferredHides.filter { $0.revealToken == entry.token }.compactMap { hide in
            controller.workspaceManager.entry(for: hide.token).map { ($0, hide.side) }
        }
        refreshController.applyLayoutTransientHides(
            hides, monitor: monitor, isAnimationTick: plan.isAnimationTick,
            preserveWorkspaceInactive: !plan.isActiveWorkspace
        )
    }

    private mutating func prepareOrdinaryFrame(_ change: LayoutFrameChange, entry: WindowState) {
        guard let axRef = entry.axRef else { return }
        let forceNativeFullscreenRestoreApply = refreshController
            .consumeNativeFullscreenRestoredFrameApply(for: change.token)
        if change.forceApply || forceNativeFullscreenRestoreApply {
            controller.axManager.forceApplyNextFrame(for: entry.windowId)
        }
        let frameUpdate = AXFrameApplicationTarget(
            pid: entry.pid,
            window: axRef,
            frame: change.applicationFrame,
            components: change.components,
            restoresNativeFullscreen: forceNativeFullscreenRestoreApply,
            allowsPostConfirmationReversion: change.allowsPostConfirmationReversion,
            widthPresetGeneration: change.widthPresetGeneration
        )
        if change.allowsTerminalRecovery {
            terminalRecoveryFrameUpdates.append(frameUpdate)
        } else {
            frameUpdates.append(frameUpdate)
        }
    }

    private func applyFrames() {
        LayoutDiffExecutor.applyFrameUpdates(
            frameUpdates,
            isAnimationTick: plan.isAnimationTick,
            isInteractiveResize: plan.isInteractiveResize,
            displayId: monitor.displayId,
            workspaceId: plan.workspaceId,
            refreshController: refreshController,
            controller: controller
        )
        refreshController.applyWorkspaceMonitorRelocationFrameUpdates(
            terminalRecoveryFrameUpdates,
            workspaceId: plan.workspaceId,
            monitorId: monitor.id,
            controller: controller
        )

        applyDeferredRevealFrames()
        applyRevealFrames()
    }

    private func applyRevealFrames() {
        if !revealFrameUpdates.isEmpty {
            var revealTransactionIdsByWindowId: [Int: UInt64] = [:]
            revealTransactionIdsByWindowId.reserveCapacity(revealFrameUpdates.count)
            for update in revealFrameUpdates {
                refreshController.refreshPendingRevealTransactionPlannedSeq(
                    forWindowId: update.target.windowId,
                    transactionId: update.transactionId
                )
                revealTransactionIdsByWindowId[update.target.windowId] = update.transactionId
            }
            controller.axManager.applyFramesParallel(
                revealFrameUpdates.map(\.target),
                terminalObserver: { [weak refreshController, revealTransactionIdsByWindowId] result in
                    guard let refreshController,
                          let transactionId = revealTransactionIdsByWindowId[result.windowId]
                          ?? refreshController.pendingRevealTransactionId(forWindowId: result.windowId)
                    else {
                        return
                    }
                    refreshController.completePendingRevealTransaction(
                        with: result,
                        transactionId: transactionId
                    )
                },
                animationDisplay: plan.isInteractiveResize ? nil : refreshController.frameAnimationDisplay(
                    on: monitor.displayId, in: plan.workspaceId, isAnimationTick: plan.isAnimationTick
                )
            )
        }
    }

    private func applyDeferredRevealFrames() {
        guard !deferredRevealFrameUpdates.isEmpty else { return }
        for update in deferredRevealFrameUpdates {
            guard let entry = controller.workspaceManager.entry(for: update.token),
                  let axRef = entry.axRef,
                  let transactionId = refreshController.dwindleHandler.groupReveals.beginPendingGroupRevealTransaction(
                      for: entry,
                      targetFrame: update.frame,
                      monitor: monitor,
                      hides: diff.deferredHides.filter { $0.revealToken == update.token },
                      preserveWorkspaceInactive: !plan.isActiveWorkspace
                  )
            else {
                continue
            }
            controller.axManager.applyFramesParallel(
                [.init(pid: entry.pid, window: axRef, frame: update.frame)],
                terminalObserver: { [weak refreshController] result in
                    refreshController?.dwindleHandler.groupReveals.completePendingGroupRevealTransaction(
                        with: result,
                        transactionId: transactionId
                    )
                }
            )
        }
    }
}
