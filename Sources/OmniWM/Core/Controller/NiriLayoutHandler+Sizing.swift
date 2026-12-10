// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension NiriLayoutHandler {
    func toggleFullscreen() {
        let toggled = performWindowSizing(
            on: .focused,
            focusesWindowAfterLayout: true
        ) { engine, windowNode, context, state in
            let restoredViewport = engine.toggleFullscreen(windowNode, context: context, state: &state)
            if windowNode.sizingMode == .normal, !restoredViewport {
                engine.recoverSettledCoverage(
                    context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .fullscreenToggled(token: windowNode.token)
        }
        if toggled {
            controller?.publishManagedFullscreenChange()
        }
    }

    func cycleSize(forward: Bool) {
        performWindowSizing(on: .focused) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            fittingVisibleColumns(around: column, engine: engine, context: context, state: &state) { state in
                engine.cycleColumnSpanAroundCentre(
                    column, forwards: forward, context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func cycleContainerPrimarySpan(forward: Bool, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            fittingVisibleColumns(around: column, engine: engine, context: context, state: &state) { state in
                engine.toggleContainerPrimarySpan(
                    column, forwards: forward, context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func cycleWindowPrimarySpan(forward: Bool, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            fittingVisibleColumns(
                around: engine.findColumn(containing: windowNode, in: context.workspaceId),
                engine: engine,
                context: context,
                state: &state
            ) { state in
                engine.toggleWindowPrimarySpan(
                    windowNode, forwards: forward, context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    private enum WidthPresetFrameUpdate {
        case attempt(width: CGFloat, column: NiriContainer, generation: WidthPresetGeneration)
        case awaitingWrite
    }

    private struct WidthPresetProjection {
        let windows: [NiriWindow]
        let contentInset: CGFloat
        let monitor: Monitor
        let snapshot: LayoutMonitorSnapshot
    }

    func applyWidthPresetRechecks(
        to changes: inout [LayoutFrameChange],
        context: NiriLayoutDiffContext
    ) {
        guard context.engine.widthPresetRecheckWorkspaces.contains(context.workspaceId) else { return }
        let rechecks = widthPresetFrameUpdates(context: context)
        guard !rechecks.isEmpty else { return }
        changes.removeAll { change in
            if case .awaitingWrite = rechecks[change.token] { return true }
            return false
        }
        for index in changes.indices {
            let change = changes[index]
            guard change.components == .all,
                  case let .attempt(width, column, generation) = rechecks[change.token],
                  width + FrameTolerance.frameWrite < change.frame.width
            else { continue }
            var frame = change.frame
            if column.centreCycle != nil {
                column.centreCycle?.widthRecheckMidpoint = frame.midX - context.engine.tabContentInset(for: column) / 2
                frame.origin.x += (frame.width - width) / 2
            }
            frame.size.width = width
            column.widthPresetRecheck?.plannedWindows.insert(change.token)
            changes[index] = LayoutFrameChange(
                token: change.token, frame: frame, forceApply: true, widthPresetGeneration: generation
            )
        }
    }

    private func widthPresetFrameUpdates(
        context: NiriLayoutDiffContext
    ) -> [WindowToken: WidthPresetFrameUpdate] {
        guard let controller, let monitor = controller.workspaceManager.monitor(for: context.workspaceId),
              context.engine.interactiveMove?.workspaceId != context.workspaceId,
              context.engine.interactiveResize?.workspaceId != context.workspaceId
        else { return [:] }

        var updates: [WindowToken: WidthPresetFrameUpdate] = [:]
        var hasRecheck = false
        for column in context.engine.columns(in: context.workspaceId) {
            guard let recheck = column.widthPresetRecheck else { continue }
            guard recheck.workspaceId == context.workspaceId, column.liveSlotSpan == nil,
                  context.canRestoreHiddenWorkspaceWindows
            else {
                column.widthPresetRecheck = nil
                continue
            }
            let windows = context.engine.projectedWindows(in: column, workspaceId: context.workspaceId)
            var hasPendingWrite = false
            for window in windows where recheck.plannedWindows.contains(window.token)
                && window.sizingMode == .normal && !window.isHiddenInTabbedMode
                && controller.axManager.isAwaitingWidthRecheck(window.token.windowId, generation: recheck.generation)
            {
                updates[window.token] = .awaitingWrite
                hasPendingWrite = true
            }
            if let settled = context.settledContext {
                let hasAttempt = settled.monitor.orientation == .horizontal && planWidthPresetRecheck(
                    column, recheck: recheck,
                    projection: WidthPresetProjection(
                        windows: windows, contentInset: context.engine.tabContentInset(for: column),
                        monitor: monitor, snapshot: settled.monitor
                    ),
                    controller: controller, updates: &updates
                )
                if !hasPendingWrite, !hasAttempt {
                    column.widthPresetRecheck = nil
                    column.centreCycle?.widthRecheckMidpoint = nil
                    continue
                }
            }
            hasRecheck = true
        }
        if !hasRecheck {
            context.engine.widthPresetRecheckWorkspaces.remove(context.workspaceId)
        }
        return updates
    }

    private func planWidthPresetRecheck(
        _ column: NiriContainer,
        recheck: borrowing NiriContainer.WidthPresetRecheck,
        projection: borrowing WidthPresetProjection,
        controller: WMController,
        updates: inout [WindowToken: WidthPresetFrameUpdate]
    ) -> Bool {
        let snapshot = projection.snapshot
        let gap = controller.innerGap(for: projection.monitor, scale: snapshot.scale)
        let working = controller.niriWorkingFrame(
            snapshot.workingFrame, roomGapLimits: snapshot.roomGapLimits, gap: gap
        )
        let proposed = column.width.rawPixels(availableSpan: working.width, gaps: gap) - projection.contentInset
        let bounds = (
            workArea: snapshot.workingFrame.size,
            cappedAxes: projection.monitor.neighborAxes(among: controller.workspaceManager.monitors)
        )
        var minimumWidth: CGFloat = 1
        var maximumWidth: CGFloat = .infinity
        var learnedWidths: [WindowToken: CGFloat] = [:]
        for window in projection.windows where window.deferredMinimumOrientation != .horizontal {
            let recheckConstraints = widthPresetRecheckConstraints(
                for: window, proposedWidth: proposed, bounds: bounds, controller: controller
            )
            let constraints = recheckConstraints ?? window.constraints
            minimumWidth = max(minimumWidth, constraints.minSize.width)
            if constraints.hasMaxWidth {
                maximumWidth = min(maximumWidth, constraints.maxSize.width)
            }
            if recheckConstraints != nil { learnedWidths[window.token] = window.constraints.minSize.width }
        }
        let width = max(minimumWidth, min(proposed, maximumWidth))
        var hasAttempt = false
        for (token, minimum) in learnedWidths where !recheck.plannedWindows.contains(token)
            && width + FrameTolerance.frameWrite < minimum
        {
            updates[token] = .attempt(width: width, column: column, generation: recheck.generation)
            hasAttempt = true
        }
        return hasAttempt
    }

    private func widthPresetRecheckConstraints(
        for window: NiriWindow,
        proposedWidth: CGFloat,
        bounds: (workArea: CGSize, cappedAxes: MonitorNeighborAxes),
        controller: WMController
    ) -> WindowSizeConstraints? {
        let manager = controller.workspaceManager
        let token = window.token
        guard window.sizingMode == .normal, !window.isHiddenInTabbedMode,
              window.deferredMinimumOrientation == nil,
              let entry = manager.entry(for: token), entry.axRef != nil,
              entry.layoutReason == .standard, entry.hiddenState == nil,
              !manager.isWindowSuppressedByMacOS(entry),
              let learned = manager.observedSizeEvidence(for: token)?.minSize.width,
              proposedWidth + FrameTolerance.frameWrite < min(learned, window.constraints.minSize.width)
        else { return nil }
        let constraints = controller.layoutRefreshController.cachedLayoutConstraints(
            for: token, bounds: bounds, includesObservedMinimumWidth: false
        )
        return constraints.isFixed ? nil : constraints
    }

    private func fittingVisibleColumns(
        around column: @autoclosure () -> NiriContainer?,
        engine: NiriLayoutEngine,
        context: NiriInteractionContext,
        state: inout ViewportState,
        _ resize: (inout ViewportState) -> Void
    ) {
        guard engine.shrinkToFit, let column = column() else { return resize(&state) }
        var onScreen = engine.onScreenProjectedColumns(
            in: context.workspaceId, state: state, geometry: context.sizingGeometry
        )
        resize(&state)
        guard !onScreen.isEmpty else { return }
        Self.keepVisibleContainersRun(
            in: &onScreen,
            around: column,
            visibleCount: engine.effectiveVisibleContainerCount(in: context.workspaceId)
        )
        engine.shrinkVisibleColumnsToFit(around: column, onScreen: onScreen, context: context, state: &state)
    }

    private nonisolated static func keepVisibleContainersRun(
        in onScreen: inout [NiriProjectedColumn],
        around column: NiriContainer,
        visibleCount: Int
    ) {
        guard onScreen.count > visibleCount, visibleCount > 0 else { return }
        var index = 0
        while index < onScreen.count, onScreen[index].column !== column {
            index += 1
        }
        guard index < onScreen.count else { return }
        let start = min(max(0, index - visibleCount + 1), onScreen.count - visibleCount)
        onScreen.removeSubrange((start + visibleCount)...)
        onScreen.removeSubrange(..<start)
    }

    @discardableResult
    func cycleWindowSecondarySpan(forward: Bool, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, _ in
            engine.toggleWindowSecondarySpan(
                windowNode,
                forwards: forward,
                in: context.workspaceId,
                geometry: NiriSizingGeometry(
                    workingFrame: context.workingFrame,
                    gaps: context.gaps,
                    orientation: context.orientation
                )
            )
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    @discardableResult
    func toggleContainerFullPrimarySpan(target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            let scrolling = controller?.workspaceManager.animationDriver.hasGesture(in: context.workspaceId) == true
            engine.toggleContainerFullPrimarySpan(
                column, context: context, state: &state, restoresViewport: !scrolling,
                readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
            )
            return .containerPrimarySpanChanged
        }
    }

    func expandContainerToAvailablePrimarySpan() {
        performWindowSizing(on: .focused) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            engine.expandContainerToAvailablePrimarySpan(
                column, context: context, state: &state,
                readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
            )
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func resetWindowSecondarySpan(target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, _ in
            engine.resetWindowSecondarySpan(windowNode, in: context.workspaceId, orientation: context.orientation)
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    @discardableResult
    func alignColumn(_ alignment: ColumnAlignment) -> Bool {
        guard let controller, let engine = controller.niriEngine, let workspaceId = controller.activeWorkspace()?.id,
              let monitor = controller.workspaceManager.monitor(for: workspaceId)
        else { return false }
        let geometry = controller.niriInteractionGeometry(for: monitor)
        let context = NiriInteractionContext(
            workspaceId: workspaceId, motion: controller.motionPolicy.snapshot(),
            workingFrame: geometry.workingFrame, gaps: geometry.innerGap,
            orientation: resolvedOrientation(for: workspaceId, monitor: monitor, engine: engine)
        )
        return controller.workspaceManager.withNiriViewportState(
            for: workspaceId, committingIf: { $0 },
            { state in
                _ = engine.reconcileProjectedSelection(state: &state, in: workspaceId)
                guard engine.alignColumn(alignment, context: context, state: &state) else { return false }

                requestLayoutCommandRelayout(in: workspaceId)
                startScrollAnimationIfNeeded(for: workspaceId, state: state, engine: engine)
                return true
            }
        )
    }

    func centerVisibleColumns() {
        withNiriWorkspaceContext { engine, wsId, motion, state, _, workingFrame, gaps, orientation in
            guard engine.centerVisibleColumns(
                context: .init(
                    workspaceId: wsId,
                    motion: motion,
                    workingFrame: workingFrame,
                    gaps: gaps,
                    orientation: orientation
                ),
                state: &state
            ) else { return }

            requestLayoutCommandRelayout(in: wsId)
            startScrollAnimationIfNeeded(for: wsId, state: state, engine: engine)
        }
    }

    @discardableResult
    func setContainerPrimarySpan(_ change: NiriSizeChange, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            fittingVisibleColumns(around: column, engine: engine, context: context, state: &state) { state in
                engine.setContainerPrimarySpan(
                    column, change: change, context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func setWindowPrimarySpan(_ change: NiriSizeChange, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            fittingVisibleColumns(
                around: engine.findColumn(containing: windowNode, in: context.workspaceId),
                engine: engine,
                context: context,
                state: &state
            ) { state in
                engine.setWindowPrimarySpan(
                    windowNode, change: change, context: context, state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: context.workspaceId)
                )
            }
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    @discardableResult
    func setWindowSecondarySpan(_ change: NiriSizeChange, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, _ in
            engine.setWindowSecondarySpan(
                windowNode,
                change: change,
                in: context.workspaceId,
                geometry: NiriSizingGeometry(
                    workingFrame: context.workingFrame,
                    gaps: context.gaps,
                    orientation: context.orientation
                )
            )
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    func balanceSizes() {
        withNiriWorkspaceContext { engine, wsId, motion, state, _, workingFrame, gaps, orientation in
            guard engine.balanceSizes(
                in: wsId,
                motion: motion,
                workingFrame: workingFrame,
                gaps: gaps,
                orientation: orientation
            ) else { return }
            engine.recoverSettledCoverage(
                context: .init(
                    workspaceId: wsId,
                    motion: motion,
                    workingFrame: workingFrame,
                    gaps: gaps,
                    orientation: orientation
                ),
                state: &state,
                readySharedEdgeTokens: readySharedEdgeTokens(in: wsId)
            )
            engine.requestAutoFit(in: wsId)
            recordLayoutOperation(.sizesBalanced, in: wsId)
            requestLayoutCommandRelayout(in: wsId)
            startScrollAnimationIfNeeded(for: wsId, state: state, engine: engine)
        }
    }

    func balanceSizesAllWorkspaces(on monitorId: Monitor.ID? = nil, onlyAutomaticSpans: Bool = false) {
        guard let controller, let engine = controller.niriEngine,
              !controller.settings.niri.keepSizesOnSettingsChange
        else { return }
        var changed: Set<WorkspaceDescriptor.ID> = []
        for descriptor in controller.workspaceManager.workspaces {
            guard controller.settings.workspaces.layoutType(for: descriptor.name) != .dwindle else { continue }
            if let monitorId, controller.workspaceManager.monitorId(for: descriptor.id) != monitorId { continue }
            if onlyAutomaticSpans,
               engine.effectiveSettings(in: descriptor.id).defaultContainerPrimarySpan != nil { continue }
            withNiriWorkspaceContext(for: descriptor.id) {
                engine, wsId, motion, state, _, workingFrame, gaps, orientation in
                guard engine.balanceSizes(
                    in: wsId,
                    motion: motion,
                    workingFrame: workingFrame,
                    gaps: gaps,
                    orientation: orientation
                ) else { return }
                engine.recoverSettledCoverage(
                    context: .init(
                        workspaceId: wsId,
                        motion: motion,
                        workingFrame: workingFrame,
                        gaps: gaps,
                        orientation: orientation
                    ),
                    state: &state,
                    readySharedEdgeTokens: readySharedEdgeTokens(in: wsId)
                )
                changed.insert(wsId)
                recordLayoutOperation(.sizesBalanced, in: wsId)
                startScrollAnimationIfNeeded(for: wsId, state: state, engine: engine)
            }
        }
        if !changed.isEmpty {
            controller.layoutRefreshController.requestLayoutCommandRelayout(affectedWorkspaceIds: changed)
        }
    }

    @discardableResult
    func performWindowSizing(
        on target: WindowTarget,
        focusesWindowAfterLayout: Bool = false,
        _ operation: (NiriLayoutEngine, NiriWindow, NiriInteractionContext, inout ViewportState) -> LayoutOperation?
    ) -> Bool {
        var sized: (workspaceId: WorkspaceDescriptor.ID, token: WindowToken)?
        withNiriWindowContext(target) { engine, windowNode, context, state in
            guard let layoutOperation = operation(engine, windowNode, context, &state) else { return }
            let workspaceId = context.workspaceId
            recordLayoutOperation(layoutOperation, in: workspaceId)
            startScrollAnimationIfNeeded(for: workspaceId, state: state, engine: engine)
            sized = (workspaceId, windowNode.token)
        }
        guard let sized else { return false }
        requestLayoutCommandRelayout(
            in: sized.workspaceId,
            postLayout: focusesWindowAfterLayout
                ? controller?.focusWindowAfterLayout(sized.token, in: sized.workspaceId)
                : nil
        )
        return true
    }
}
