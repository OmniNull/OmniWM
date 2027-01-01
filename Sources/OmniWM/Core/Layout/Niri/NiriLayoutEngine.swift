// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

final class NiriLayoutEngine {
    enum NewContainerSizingPolicy {
        case workspaceDefault
        case inheritSource
    }

    static let defaultPresetContainerPrimarySpanValues: [CGFloat] = [1.0 / 3.0, 0.5, 2.0 / 3.0]
    static let defaultPresetContainerPrimarySpans: [PresetSize] = defaultPresetContainerPrimarySpanValues
        .map { .proportion($0) }
    static let defaultPresetWindowSecondarySpanValues: [CGFloat] = [1.0 / 3.0, 0.5, 2.0 / 3.0]
    static let defaultPresetWindowSecondarySpans: [PresetSize] = defaultPresetWindowSecondarySpanValues
        .map { .proportion($0) }
    private static let presetMatchTolerance: CGFloat = 0.001

    var monitors: [Monitor.ID: NiriMonitor] = [:]
    var withheldDisplays: [ExternalDisplayBounds] = []
    var placementContexts: [HiddenPlacementMonitorContext] = []

    var states: [WorkspaceDescriptor.ID: NiriWorkspaceState] = [:]

    var layoutPool = LayoutResult(frames: [:], hiddenHandles: [:])
    var preparedColumnPool: [NiriPreparedLayoutColumn] = []

    private(set) var axisSolveConfigurationRevision: UInt64 = 0

    var excludedTokensByWorkspace: [WorkspaceDescriptor.ID: Set<WindowToken>] = [:]
    var widthPresetRecheckWorkspaces: Set<WorkspaceDescriptor.ID> = [] {
        didSet { hasWidthPresetRechecks = !widthPresetRecheckWorkspaces.isEmpty }
    }

    private(set) var hasWidthPresetRechecks = false

    var visibleContainerCount: Int
    var infiniteLoop: Bool

    var centerFocusedColumn: CenterFocusedColumn = .never

    var alwaysCenterSingleColumn: Bool = false

    var singleWindowFit: SingleWindowFit = .fullScreen

    var edgeOverscroll: NiriEdgeOverscroll = .disabled

    var shrinkToFit = false

    var edgePicturesAvailable = true

    var renderStyle: NiriRenderStyle = .default

    var interactiveResize: InteractiveResize?
    var interactiveMove: InteractiveMove?
    var openingWindows: Set<WindowToken> = []
    var fullSpanViewportRestoreCount = 0
    var initialPlacements: [WindowToken: NiriInitialPlacement] = [:]
    var liveColumnMove: LiveColumnMove?
    var liveStackDrop: LiveColumnMove.StackDrop?

    var stripGlides: [WindowToken: StripGlide] = [:]

    var resizeConfiguration = ResizeConfiguration.default
    var moveConfiguration = MoveConfiguration.default
    var liveHoverDelay = MoveConfiguration.liveHoverDelay
    var liveCentreStackDelay = MoveConfiguration.liveCentreStackDelay

    var windowMovementAnimationConfig: SpringConfig = .niriWindowMovement
    var animationClock: AnimationClock?
    var onFullscreenChange: ((WindowToken, Bool) -> Void)? {
        didSet {
            for state in states.values { state.onFullscreenChange = onFullscreenChange }
        }
    }

    var isMutationSanctioned = true

    func assertSanctionedMutation(_ operation: StaticString = #function) {
        assert(
            isMutationSanctioned,
            "\(operation) mutated the Niri layout tree outside a sanctioned WorldStore scope"
        )
    }

    func cancelInteractions(in workspaceId: WorkspaceDescriptor.ID) {
        if interactiveMove?.workspaceId == workspaceId {
            interactiveMoveCancel()
        }
        if interactiveResize?.workspaceId == workspaceId {
            clearInteractiveResize()
        }
        if let live = liveColumnMove, live.workspaceId == workspaceId {
            restoreWidenedLiveColumn(live.carry?.widenedColumn)
            releaseLiveLandingState(of: live)
            endLiveColumnMove()
        }
        if liveStackDrop?.workspaceId == workspaceId {
            endLiveStackDrop()
        }
    }

    func cancelInteractions(for windowIds: Set<NodeId>, in workspaceId: WorkspaceDescriptor.ID) {
        if let move = interactiveMove,
           move.workspaceId == workspaceId,
           windowIds.contains(move.windowId)
        {
            interactiveMoveCancel()
        }
        if let resize = interactiveResize,
           resize.workspaceId == workspaceId,
           windowIds.contains(resize.windowId)
        {
            clearInteractiveResize()
        }
        if let live = liveColumnMove,
           live.workspaceId == workspaceId,
           windowIds.contains(live.windowId)
        {
            restoreWidenedLiveColumn(live.carry?.widenedColumn)
            releaseLiveLandingState(of: live)
            endLiveColumnMove()
        }
        if let drop = liveStackDrop,
           drop.workspaceId == workspaceId,
           windowIds.contains(drop.windowId)
        {
            endLiveStackDrop()
        }
    }

    var presetContainerPrimarySpans: [PresetSize] = NiriLayoutEngine.defaultPresetContainerPrimarySpans
    var presetWindowSecondarySpans: [PresetSize] = NiriLayoutEngine.defaultPresetWindowSecondarySpans {
        didSet {
            if oldValue != presetWindowSecondarySpans {
                axisSolveConfigurationRevision &+= 1
            }
        }
    }

    var policies = NiriStripPolicies()

    var hasSetEdgePeekCaps = false
    var edgePeeksPossible = false

    var edgePeekShare: CGFloat? {
        didSet { refreshEdgePeeksPossible() }
    }

    var defaultContainerPrimarySpan: CGFloat? = 0.5

    init(visibleContainerCount: Int = 2, infiniteLoop: Bool = false) {
        self.visibleContainerCount = max(1, min(5, visibleContainerCount))
        self.infiniteLoop = infiniteLoop
    }

    func ensureState(for workspaceId: WorkspaceDescriptor.ID) -> NiriWorkspaceState {
        if let existing = states[workspaceId] {
            return existing
        }
        let state = NiriWorkspaceState(workspaceId: workspaceId)
        state.onFullscreenChange = onFullscreenChange
        states[workspaceId] = state
        return state
    }

    func ensureRoot(for workspaceId: WorkspaceDescriptor.ID) -> NiriRoot {
        ensureState(for: workspaceId).root
    }

    func claimEmptyColumnIfWorkspaceEmpty(in root: NiriRoot) -> NiriContainer? {
        guard root.allWindows.isEmpty else { return nil }

        let emptyColumns = root.columns.filter(\.children.isEmpty)
        guard let target = emptyColumns.first else { return nil }

        for column in emptyColumns.dropFirst() {
            column.remove()
        }

        return target
    }

    func removeEmptyColumnsIfWorkspaceEmpty(in root: NiriRoot) {
        guard root.allWindows.isEmpty else { return }

        let emptyColumns = root.columns.filter(\.children.isEmpty)
        for column in emptyColumns {
            column.remove()
        }
    }

    func root(for workspaceId: WorkspaceDescriptor.ID) -> NiriRoot? {
        states[workspaceId]?.root
    }

    func columns(in workspaceId: WorkspaceDescriptor.ID) -> [NiriContainer] {
        root(for: workspaceId)?.columns ?? []
    }

    struct SingleWindowLayoutContext {
        let container: NiriContainer
        let window: NiriWindow
        let fit: SingleWindowFit
    }

    func singleWindowLayoutContext(
        in workspaceId: WorkspaceDescriptor.ID,
        excluding excludedTokens: Set<WindowToken>? = nil
    ) -> SingleWindowLayoutContext? {
        let fit = effectiveSingleWindowFit(in: workspaceId)
        guard fit.mode != .containerPrimarySpan else {
            return nil
        }

        let effectiveExcludedTokens = excludedTokens ?? projectionExclusions(in: workspaceId)
        var occupiedColumn: NiriContainer?
        for column in columns(in: workspaceId)
            where column.windowNodes.contains(where: { !effectiveExcludedTokens.contains($0.token) })
        {
            guard occupiedColumn == nil else { return nil }
            occupiedColumn = column
        }
        guard let column = occupiedColumn, !column.isTabbed else {
            return nil
        }

        var projectedWindow: NiriWindow?
        for candidate in column.windowNodes where !effectiveExcludedTokens.contains(candidate.token) {
            guard projectedWindow == nil else { return nil }
            projectedWindow = candidate
        }
        guard let window = projectedWindow, window.sizingMode == .normal else {
            return nil
        }

        return SingleWindowLayoutContext(
            container: column,
            window: window,
            fit: fit
        )
    }

    func wrapIndex(_ idx: Int, total: Int, in workspaceId: WorkspaceDescriptor.ID) -> Int? {
        guard total > 0 else { return nil }
        if effectiveInfiniteLoop(in: workspaceId) {
            let modulo = total
            return ((idx % modulo) + modulo) % modulo
        } else {
            return (idx >= 0 && idx < total) ? idx : nil
        }
    }

    func findNode(by id: NodeId, in workspaceId: WorkspaceDescriptor.ID) -> NiriNode? {
        root(for: workspaceId)?.findNode(by: id)
    }

    func findNode(for handle: WindowHandle, in workspaceId: WorkspaceDescriptor.ID) -> NiriWindow? {
        findNode(for: handle.token, in: workspaceId)
    }

    func isWindowFullscreen(_ token: WindowToken, in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        states[workspaceId]?.nodesByToken[token]?.isFullscreen ?? false
    }

    func column(of node: NiriNode) -> NiriContainer? {
        var current = node
        while let parent = current.parent {
            if parent is NiriRoot {
                return current as? NiriContainer
            }
            current = parent
        }
        return nil
    }

    func columnIndex(of column: NiriNode, in workspaceId: WorkspaceDescriptor.ID) -> Int? {
        columns(in: workspaceId).firstIndex { $0 === column }
    }

    func activateWindow(_ nodeId: NodeId, in workspaceId: WorkspaceDescriptor.ID) {
        assertSanctionedMutation()
        guard let node = findNode(by: nodeId, in: workspaceId),
              let col = column(of: node),
              let idx = col.windowNodes.firstIndex(where: { $0.id == nodeId })
        else { return }
        col.setActiveTileIdx(idx)
        updateTabbedColumnVisibility(column: col)
    }

    func columnX(at index: Int, columns: [NiriContainer], gaps: CGFloat) -> CGFloat {
        var x: CGFloat = 0
        for i in 0 ..< index where i < columns.count {
            x += columns[i].cachedWidth + gaps
        }
        return x
    }

    func findColumn(containing window: NiriWindow, in workspaceId: WorkspaceDescriptor.ID) -> NiriContainer? {
        guard let col = column(of: window),
              let root = col.parent as? NiriRoot,
              self.root(for: workspaceId)?.id == root.id else { return nil }
        return col
    }

    func updateConfiguration(
        visibleContainerCount: Int? = nil,
        infiniteLoop: Bool? = nil,
        centerFocusedColumn: CenterFocusedColumn? = nil,
        alwaysCenterSingleColumn: Bool? = nil,
        singleWindowFit: SingleWindowFit? = nil,
        edgeOverscroll: NiriEdgeOverscroll? = nil,
        presetContainerPrimarySpans: [PresetSize]? = nil,
        defaultContainerPrimarySpan: CGFloat?? = nil,
        shrinkToFit: Bool? = nil,
        edgePeekShare: CGFloat?? = nil
    ) {
        assertSanctionedMutation()
        if let shrinkToFit {
            self.shrinkToFit = shrinkToFit
        }
        if let edgePeekShare {
            self.edgePeekShare = edgePeekShare
        }
        if let max = visibleContainerCount {
            self.visibleContainerCount = max.clamped(to: 1 ... 5)
        }
        if let loop = infiniteLoop {
            self.infiniteLoop = loop
        }
        if let center = centerFocusedColumn {
            self.centerFocusedColumn = center
        }
        if let centerSingle = alwaysCenterSingleColumn {
            self.alwaysCenterSingleColumn = centerSingle
        }
        if let edgeOverscroll {
            self.edgeOverscroll = edgeOverscroll
        }
        if let singleWindowFit {
            self.singleWindowFit = singleWindowFit
        }
        // Double optional distinguishes "no config change" from "set Auto/nil".
        if let defaultContainerPrimarySpan {
            self.defaultContainerPrimarySpan = defaultContainerPrimarySpan?.clamped(to: 0.05 ... 1.0)
        }

        if let presets = presetContainerPrimarySpans, !presets.isEmpty {
            self.presetContainerPrimarySpans = presets
            resetAllPresetWidthIndices()
        }
    }

    private func resetAllPresetWidthIndices() {
        for state in states.values {
            for child in state.root.children {
                if let column = child as? NiriContainer {
                    column.presetWidthIdx = nil
                }
            }
        }
    }
}

extension NiriLayoutEngine {
    func resolvedContainerResetPrimarySpan(
        in workspaceId: WorkspaceDescriptor.ID
    ) -> (proportion: CGFloat, presetWidthIdx: Int?) {
        resolvedContainerResetPrimarySpan(for: monitorContaining(workspace: workspaceId))
    }

    func resolvedContainerResetPrimarySpan(
        for monitorId: Monitor.ID?
    ) -> (proportion: CGFloat, presetWidthIdx: Int?) {
        let settings = monitorId.map(effectiveSettings(for:)) ?? globalResolvedSettings()
        if settings.defaultContainerPrimarySpan == nil, !settings.fitsVisibleContainerCount,
           case let .proportion(span)? = presetContainerPrimarySpans.first?.kind
        {
            return (span, 0)
        }
        return configuredContainerResetPrimarySpan(settings)
    }

    func configuredContainerResetPrimarySpan(
        in workspaceId: WorkspaceDescriptor.ID
    ) -> (proportion: CGFloat, presetWidthIdx: Int?) {
        configuredContainerResetPrimarySpan(effectiveSettings(in: workspaceId))
    }

    private func configuredContainerResetPrimarySpan(
        _ settings: ResolvedNiriSettings
    ) -> (proportion: CGFloat, presetWidthIdx: Int?) {
        if let defaultSpan = settings.defaultContainerPrimarySpan {
            let span = CGFloat(defaultSpan)
            return (span, matchingPresetIndex(for: span))
        }
        return (1.0 / CGFloat(settings.visibleContainerCount), nil)
    }

    func initialContainerSizingState(for proportion: CGFloat) -> NiriContainerSizingState {
        precondition(proportion.isFinite && (0.05 ... 1.0).contains(proportion))
        return initialContainerSizingState(
            for: proportion,
            presetWidthIndex: matchingPresetIndex(for: proportion)
        )
    }

    private func initialContainerSizingState(
        for proportion: CGFloat,
        presetWidthIndex: Int?
    ) -> NiriContainerSizingState {
        return NiriContainerSizingState(
            width: .proportion(proportion),
            presetWidthIndex: presetWidthIndex,
            isFullWidth: false,
            savedWidth: nil,
            hasManualSingleWindowWidthOverride: false,
            height: .proportion(proportion),
            isFullHeight: false,
            savedHeight: nil,
            hasManualSingleWindowHeightOverride: false
        )
    }

    func containerSizingState(
        for token: WindowToken,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> NiriContainerSizingState? {
        guard let window = states[workspaceId]?.nodesByToken[token],
              let column = window.parent as? NiriContainer
        else {
            return nil
        }
        return containerSizingState(for: column)
    }

    func applyContainerSizingState(_ state: NiriContainerSizingState, to column: NiriContainer) {
        column.width = state.width
        column.presetWidthIdx = state.presetWidthIndex
        column.isFullWidth = state.isFullWidth
        column.savedWidth = state.savedWidth
        column.hasManualSingleWindowWidthOverride = state.hasManualSingleWindowWidthOverride
        column.height = state.height
        column.isFullHeight = state.isFullHeight
        column.savedHeight = state.savedHeight
        column.hasManualSingleWindowHeightOverride = state.hasManualSingleWindowHeightOverride
        column.cachedWidth = 0
        column.cachedHeight = 0
        column.widthAnimation = nil
        column.targetWidth = nil
        column.heightAnimation = nil
        column.targetHeight = nil
    }

    func initializeNewContainerSizing(
        _ column: NiriContainer,
        in workspaceId: WorkspaceDescriptor.ID,
        initialState: NiriContainerSizingState? = nil
    ) {
        if let initialState {
            applyContainerSizingState(initialState, to: column)
            return
        }
        let resolvedWidth = resolvedContainerResetPrimarySpan(in: workspaceId)
        applyContainerSizingState(
            initialContainerSizingState(
                for: resolvedWidth.proportion,
                presetWidthIndex: resolvedWidth.presetWidthIdx
            ),
            to: column
        )
    }

    func copyContainerSizingState(from sourceColumn: NiriContainer, to targetColumn: NiriContainer) {
        applyContainerSizingState(containerSizingState(for: sourceColumn), to: targetColumn)
    }

    func containerSizingState(for column: NiriContainer) -> NiriContainerSizingState {
        NiriContainerSizingState(
            width: column.width,
            presetWidthIndex: column.presetWidthIdx,
            isFullWidth: column.isFullWidth,
            savedWidth: column.savedWidth,
            hasManualSingleWindowWidthOverride: column.hasManualSingleWindowWidthOverride,
            height: column.height,
            isFullHeight: column.isFullHeight,
            savedHeight: column.savedHeight,
            hasManualSingleWindowHeightOverride: column.hasManualSingleWindowHeightOverride
        )
    }

    private func matchingPresetIndex(for width: CGFloat) -> Int? {
        presetContainerPrimarySpans.firstIndex { preset in
            guard case let .proportion(presetWidth) = preset.kind else { return false }
            return abs(presetWidth - width) <= Self.presetMatchTolerance
        }
    }
}
