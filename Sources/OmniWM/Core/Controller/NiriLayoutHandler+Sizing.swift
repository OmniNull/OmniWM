// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension NiriLayoutHandler {
    func toggleFullscreen() {
        performWindowSizing(on: .focused, focusesWindowAfterLayout: true) { engine, windowNode, context, state in
            engine.toggleFullscreen(windowNode, motion: context.motion, state: &state)
            if windowNode.sizingMode == .normal {
                engine.recoverSettledCoverage(context: context, state: &state)
            }
            return .fullscreenToggled(token: windowNode.token)
        }
    }

    func cycleSize(forward: Bool) {
        performWindowSizing(on: .focused) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            cycleColumnPreset(column, forward: forward, centred: true, engine: engine, context: context, state: &state)
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func cycleContainerPrimarySpan(forward: Bool, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            cycleColumnPreset(column, forward: forward, centred: false, engine: engine, context: context, state: &state)
            return .containerPrimarySpanChanged
        }
    }

    @discardableResult
    func cycleWindowPrimarySpan(forward: Bool, target: WindowTarget = .focused) -> Bool {
        performWindowSizing(on: target) { engine, windowNode, context, state in
            if let column = engine.findColumn(containing: windowNode, in: context.workspaceId) {
                cycleColumnPreset(
                    column, forward: forward, centred: false, engine: engine, context: context, state: &state
                )
            }
            return .windowSizeChanged(token: windowNode.token)
        }
    }

    private func cycleColumnPreset(
        _ column: NiriContainer,
        forward: Bool,
        centred: Bool,
        engine: NiriLayoutEngine,
        context: NiriInteractionContext,
        state: inout ViewportState
    ) {
        fittingVisibleColumns(around: column, engine: engine, context: context, state: &state) { state in
            let recheck = { (width: CGFloat) in
                self.recheckLearnedWidthForPreset(width, column: column, engine: engine, context: context)
            }
            if centred {
                engine.cycleColumnSpanAroundCentre(
                    column, forwards: forward, context: context, state: &state, willApplyWidthPreset: recheck
                )
            } else {
                engine.toggleContainerPrimarySpan(
                    column, forwards: forward, context: context, state: &state, willApplyWidthPreset: recheck
                )
            }
        }
    }

    private func recheckLearnedWidthForPreset(
        _ width: CGFloat,
        column: NiriContainer,
        engine: NiriLayoutEngine,
        context: NiriInteractionContext
    ) {
        guard let controller, isShownOnADisplay(context.workspaceId),
              column.liveSlotSpan == nil,
              let monitor = controller.workspaceManager.monitor(for: context.workspaceId)
        else { return }

        let manager = controller.workspaceManager
        let contentWidth = width - engine.tabContentInset(for: column)
        let bounds = (
            workArea: controller.insetWorkingFrame(for: monitor).size,
            cappedAxes: monitor.neighborAxes(among: manager.monitors)
        )
        for window in engine.projectedWindows(in: column, workspaceId: context.workspaceId)
            where !window.isHiddenInTabbedMode && window.sizingMode == .normal && window
            .deferredMinimumOrientation == nil
        {
            let token = window.token
            guard let entry = manager.entry(for: token), entry.axRef != nil,
                  entry.layoutReason == .standard, entry.hiddenState == nil,
                  !manager.isWindowSuppressedByMacOS(entry),
                  var evidence = manager.observedSizeEvidence(for: token),
                  contentWidth + FrameTolerance.frameWrite < min(
                      evidence.minSize.width,
                      window.constraints.minSize.width
                  )
            else { continue }
            let constraints = controller.layoutRefreshController.cachedLayoutConstraints(
                for: token, bounds: bounds, includesObservedMinimumWidth: false
            )
            guard !constraints.isFixed,
                  constraints.minSize.width + FrameTolerance.frameWrite < window.constraints.minSize.width
            else { continue }

            evidence.minSize.width = 1
            guard manager.setObservedSizeEvidence(evidence, for: token) else { continue }
            engine.updateWindowConstraints(
                for: token, constraints: constraints, packingHints: evidence.hints, in: context.workspaceId,
                motion: context.motion
            )
            controller.axManager.invalidateAppliedFrame(for: token.windowId)
        }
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
            engine.toggleContainerFullPrimarySpan(column, context: context, state: &state, restoresViewport: !scrolling)
            return .containerPrimarySpanChanged
        }
    }

    func expandContainerToAvailablePrimarySpan() {
        performWindowSizing(on: .focused) { engine, windowNode, context, state in
            guard let column = engine.findColumn(containing: windowNode, in: context.workspaceId) else { return nil }
            engine.expandContainerToAvailablePrimarySpan(column, context: context, state: &state)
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

    func centerColumn() {
        withNiriWorkspaceContext { engine, wsId, motion, state, _, workingFrame, gaps, orientation in
            guard engine.centerColumn(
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
                engine.setContainerPrimarySpan(column, change: change, context: context, state: &state)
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
                engine.setWindowPrimarySpan(windowNode, change: change, context: context, state: &state)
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
                state: &state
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
                    state: &state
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
