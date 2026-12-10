// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import QuartzCore

class NiriContainer: NiriNode {
    struct WidthPresetRecheck {
        let workspaceId: WorkspaceDescriptor.ID
        let generation = WidthPresetGeneration.next()
        var plannedWindows: Set<WindowToken> = []
    }

    var displayMode: ColumnDisplay = .normal {
        didSet { if oldValue != displayMode { widthPresetRecheck = nil } }
    }

    private(set) var activeTileIdx: Int = 0 {
        didSet { if isTabbed, oldValue != activeTileIdx { widthPresetRecheck = nil } }
    }

    var width: ProportionalSize = .default {
        didSet { if oldValue != width { widthPresetRecheck = nil } }
    }

    var cachedWidth: CGFloat = 0

    var presetWidthIdx: Int? {
        didSet { if oldValue != presetWidthIdx { widthPresetRecheck = nil } }
    }

    var isFullWidth: Bool = false {
        didSet { if isFullWidth { widthPresetRecheck = nil } }
    }

    final var widthPresetRecheck: WidthPresetRecheck?

    var savedWidth: ProportionalSize?

    var hasManualSingleWindowWidthOverride: Bool = false
    var isLiveDropSpace = false
    struct LiveSlotSpan: Equatable {
        let span: CGFloat
        let orientation: Monitor.Orientation
    }

    var liveSlotSpan: LiveSlotSpan?
    var isLiveHomeSpot = false
    var growsTowardLeadingEdge = false
    var centreCycle: ColumnCentreCycle?
    var spanBeforeFull: ColumnSpanBeforeFull?
    var edgePeekCap: CGFloat?
    var stripEndPeekRoom: StripEndPeekRoom?

    var height: ProportionalSize = .default

    var cachedHeight: CGFloat = 0

    var isFullHeight: Bool = false

    var savedHeight: ProportionalSize?

    var hasManualSingleWindowHeightOverride: Bool = false

    var moveAnimation: MoveAnimation?
    private var moveAnimationOrientation: Monitor.Orientation?

    var widthAnimation: SpringAnimation?
    var isParked = false
    var targetWidth: CGFloat?
    var heightAnimation: SpringAnimation?
    var targetHeight: CGFloat?
    var fittedWidth: CGFloat?
    var fittedHeight: CGFloat?
    var edgeHiddenFrame: CGRect?

    var settledWidth: CGFloat {
        targetWidth ?? cachedWidth
    }

    var settledHeight: CGFloat {
        targetHeight ?? cachedHeight
    }

    private var _cachedWindowNodes: [NiriWindow]?

    private(set) var axisSolveRevision: UInt64 = 0
    final var axisSolveMemo: NiriAxisSolveMemo?

    override init() {
        super.init()
    }

    override func invalidateChildrenCache() {
        axisSolveRevision &+= 1
        _cachedWindowNodes = nil
        widthPresetRecheck = nil
        super.invalidateChildrenCache()
    }

    override func invalidateAxisSolveInputs() {
        axisSolveRevision &+= 1
    }

    func resolvedPrimarySpan(
        _ spec: ProportionalSize,
        orientation: Monitor.Orientation,
        availableSpace: CGFloat,
        gaps: CGFloat,
        contentInset: CGFloat = 0,
        applyingPackingHints: Bool = true
    ) -> CGFloat {
        if isLiveHomeSpot, orientation == .horizontal, case let .fixed(size) = spec {
            return size
        }
        let bounds = orientation == .horizontal ? widthBounds(contentInset: contentInset) : heightBounds()
        var result = spec.rawPixels(availableSpan: availableSpace, gaps: gaps)
        let effectiveMaxConstraint = bounds.max.map { max($0, bounds.min) }
        let packedWindows = applyingPackingHints ? windowNodes : []
        func packedWithinMaximum(_ span: CGFloat) -> CGFloat {
            let packed = Self.packedPrimarySpan(
                span,
                windows: packedWindows,
                orientation: orientation,
                limit: availableSpace - gaps * 2,
                contentInset: contentInset
            )
            guard let effectiveMaxConstraint, packed > effectiveMaxConstraint else { return packed }
            return effectiveMaxConstraint
        }
        if result < bounds.min { result = bounds.min }
        result = packedWithinMaximum(result)
        if let edgePeekCap {
            let stripEndCap = stripEndPeekRoom?.cappedSpan(result) ?? edgePeekCap
            let capped = max(min(edgePeekCap, stripEndCap), bounds.min)
            if capped < result {
                result = min(result, packedWithinMaximum(capped))
            }
        }
        return result
    }

    static func packedPrimarySpan(
        _ span: CGFloat,
        windows: borrowing [NiriWindow],
        orientation: Monitor.Orientation,
        limit: CGFloat,
        contentInset: CGFloat
    ) -> CGFloat {
        packedPrimarySpan(
            span,
            windows: windows.span,
            orientation: orientation,
            limit: limit,
            contentInset: contentInset
        )
    }

    static func packedPrimarySpan(
        _ span: CGFloat,
        windows: borrowing Span<NiriWindow>,
        orientation: Monitor.Orientation,
        limit: CGFloat,
        contentInset: CGFloat
    ) -> CGFloat {
        var packed = span
        for index in windows.indices {
            guard let hint = windows[index].packingHints.primary(for: orientation) else { continue }
            packed = max(packed, hint.packed(span - contentInset, limit: limit - contentInset) + contentInset)
        }
        return packed
    }

    func invalidateCachedPrimarySpans() {
        if targetWidth == nil {
            cachedWidth = 0
        }
        if targetHeight == nil {
            cachedHeight = 0
        }
    }

    func widthBounds(contentInset: CGFloat = 0) -> (min: CGFloat, max: CGFloat?) {
        var minWidth: CGFloat = 1
        var maxWidth: CGFloat?
        guard !isLiveHomeSpot else { return (minWidth + contentInset, nil) }

        for window in windowNodes {
            let constraints = window.constraints.normalized()
            if window.deferredMinimumOrientation != .horizontal {
                minWidth = max(minWidth, constraints.minSize.width)
            }
            if constraints.hasMaxWidth {
                let candidateMax = constraints.maxSize.width
                maxWidth = min(maxWidth ?? candidateMax, candidateMax)
            }
        }

        return (
            minWidth + contentInset,
            maxWidth.map { max($0, minWidth) + contentInset }
        )
    }

    func heightBounds() -> (min: CGFloat, max: CGFloat?) {
        var minHeight: CGFloat = 1
        var maxHeight: CGFloat?
        guard !isLiveHomeSpot else { return (minHeight, nil) }

        for window in windowNodes {
            let constraints = window.constraints.normalized()
            if window.deferredMinimumOrientation != .vertical {
                minHeight = max(minHeight, constraints.minSize.height)
            }
            if constraints.hasMaxHeight {
                let candidateMax = constraints.maxSize.height
                maxHeight = min(maxHeight ?? candidateMax, candidateMax)
            }
        }

        return (minHeight, maxHeight.map { max($0, minHeight) })
    }

    func clampedToWidthBounds(_ width: CGFloat, contentInset: CGFloat = 0) -> CGFloat {
        let bounds = widthBounds(contentInset: contentInset)
        let clamped = max(width, bounds.min)
        guard let maxWidth = bounds.max else { return clamped }
        return min(clamped, maxWidth)
    }

    func clampedToHeightBounds(_ height: CGFloat) -> CGFloat {
        let bounds = heightBounds()
        let clamped = max(height, bounds.min)
        guard let maxHeight = bounds.max else { return clamped }
        return min(clamped, maxHeight)
    }

    func resolveAndCacheWidth(
        workingAreaWidth: CGFloat,
        gaps: CGFloat,
        contentInset: CGFloat = 0
    ) {
        if let liveSlotSpan, liveSlotSpan.orientation == .horizontal {
            cachedWidth = liveSlotSpan.span
            return
        }
        cachedWidth = resolvedWidthPixels(
            isFullWidth ? .proportion(1) : width,
            availableSpan: workingAreaWidth,
            gaps: gaps,
            contentInset: contentInset
        )
    }

    func resolveAndCacheHeight(workingAreaHeight: CGFloat, gaps: CGFloat) {
        if let liveSlotSpan, liveSlotSpan.orientation == .vertical {
            cachedHeight = liveSlotSpan.span
            return
        }
        cachedHeight = resolvedHeightPixels(
            isFullHeight ? .proportion(1) : height,
            availableSpan: workingAreaHeight,
            gaps: gaps
        )
    }

    override var size: CGFloat {
        get { width.value }
        set {
            width = .proportion(newValue)
        }
    }

    var windowNodes: [NiriWindow] {
        if let cached = _cachedWindowNodes { return cached }
        let result = children.compactMap { $0 as? NiriWindow }
        _cachedWindowNodes = result
        return result
    }

    var isTabbed: Bool {
        displayMode == .tabbed
    }

    var activeWindow: NiriWindow? {
        let windows = windowNodes
        guard !windows.isEmpty else { return nil }
        let idx = activeTileIdx.clamped(to: 0 ... (windows.count - 1))
        return windows[idx]
    }

    func clampActiveTileIdx() {
        let count = windowNodes.count
        if count == 0 {
            activeTileIdx = 0
        } else {
            activeTileIdx = activeTileIdx.clamped(to: 0 ... (count - 1))
        }
    }

    func setActiveTileIdx(_ idx: Int) {
        let count = windowNodes.count
        if count == 0 {
            activeTileIdx = 0
        } else {
            activeTileIdx = idx.clamped(to: 0 ... (count - 1))
        }
    }

    func adjustActiveTileIdxForRemoval(of node: NiriNode) {
        let windows = windowNodes
        guard let idx = windows.firstIndex(where: { $0 === node }) else { return }
        if idx == activeTileIdx {
            if windows.count > 1, idx >= windows.count - 1 {
                activeTileIdx = max(0, idx - 1)
            }
        } else if idx < activeTileIdx {
            activeTileIdx = max(0, activeTileIdx - 1)
        }
    }
}

extension NiriContainer {
    func shownWindow(excluding excludedTokens: Set<WindowToken>) -> NiriWindow? {
        if let active = activeWindow, !excludedTokens.contains(active.token) {
            return active
        }
        return windowNodes.first { !excludedTokens.contains($0.token) }
    }

    var traceWindowIds: String {
        windowNodes.map { String($0.token.windowId) }.joined(separator: "+")
    }
}

extension NiriContainer {
    func animateMoveFrom(
        displacement: CGPoint,
        clock: AnimationClock?,
        config: SpringConfig = .default,
        displayRefreshRate: Double = 60.0,
        animated: Bool
    ) {
        guard animated else {
            moveAnimation = nil
            moveAnimationOrientation = nil
            return
        }

        let orientation: Monitor.Orientation
        let displacementValue: CGFloat
        if displacement.x != 0 {
            orientation = .horizontal
            displacementValue = displacement.x
        } else if displacement.y != 0 {
            orientation = .vertical
            displacementValue = displacement.y
        } else {
            moveAnimation = nil
            moveAnimationOrientation = nil
            return
        }

        let now = clock?.now() ?? CACurrentMediaTime()
        let currentOffset = renderOffset(at: now)
        let currentValue = switch orientation {
        case .horizontal: currentOffset.x
        case .vertical: currentOffset.y
        }
        let currentVelocity = moveAnimationOrientation == orientation
            ? moveAnimation?.currentVelocity(at: now) ?? 0
            : 0
        let animation = SpringAnimation(
            from: 1,
            to: 0,
            initialVelocity: currentVelocity,
            startTime: now,
            config: config,
            displayRefreshRate: displayRefreshRate
        )
        moveAnimation = MoveAnimation(
            animation: animation,
            fromOffset: displacementValue + currentValue
        )
        moveAnimationOrientation = orientation
    }

    func renderOffset(at time: TimeInterval = CACurrentMediaTime()) -> CGPoint {
        guard let animation = moveAnimation,
              let orientation = moveAnimationOrientation
        else {
            return .zero
        }
        let value = animation.currentOffset(at: time)
        return switch orientation {
        case .horizontal: CGPoint(x: value, y: 0)
        case .vertical: CGPoint(x: 0, y: value)
        }
    }

    func tickMoveAnimation(at time: TimeInterval) -> Bool {
        guard let anim = moveAnimation else { return false }
        if anim.isComplete(at: time) {
            moveAnimation = nil
            moveAnimationOrientation = nil
            return false
        }
        return true
    }

    var hasMoveAnimationRunning: Bool {
        moveAnimation != nil
    }

    @discardableResult
    func offsetMoveAnimCurrent(
        _ offset: CGFloat,
        orientation: Monitor.Orientation
    ) -> Bool {
        guard let anim = moveAnimation,
              moveAnimationOrientation == orientation
        else {
            return false
        }
        let now = CACurrentMediaTime()
        let value = anim.animation.value(at: now)
        if value > 0.001 {
            moveAnimation = MoveAnimation(
                animation: anim.animation,
                fromOffset: anim.fromOffset + offset / CGFloat(value)
            )
        }
        return true
    }

    func stopAnimations() {
        moveAnimation = nil
        moveAnimationOrientation = nil
        if let targetWidth {
            cachedWidth = targetWidth
        }
        widthAnimation = nil
        targetWidth = nil
        if let targetHeight {
            cachedHeight = targetHeight
        }
        heightAnimation = nil
        targetHeight = nil
    }
}

extension NiriContainer {
    struct KeyboardTileSlot {
        let position: CGFloat
        let span: CGFloat
        let nodeId: NodeId
    }

    @inline(__always)
    final func cachedSecondarySlot(
        for token: WindowToken,
        at start: CGFloat,
        configurationRevision: UInt64,
        axis: NiriAxisLayout
    ) -> KeyboardTileSlot? {
        let key = NiriAxisSolveKey(
            containerRevision: axisSolveRevision, configurationRevision: configurationRevision, axis: axis
        )
        func slot(in windows: borrowing [NiriWindow], outputs: borrowing [NiriAxisSolver.Output]) -> KeyboardTileSlot? {
            let windows = windows.span
            let spans = outputs.span
            guard windows.count == spans.count else { return nil }

            var position = start
            for index in windows.indices {
                let span = spans[index].value
                if windows[index].token == token {
                    guard windows[index].sizingMode == .normal, !windows[index].hasAnyAnimationRunning
                    else { return nil }
                    return KeyboardTileSlot(position: position, span: span, nodeId: windows[index].id)
                }
                position += span + key.gap
            }
            return nil
        }
        func project(_ windows: borrowing [NiriWindow]?, memo: borrowing NiriAxisSolveMemo?) -> KeyboardTileSlot? {
            switch windows {
            case let .some(windows):
                switch memo {
                case let .some(memo) where memo.key == key: slot(in: windows, outputs: memo.outputs)
                default: nil
                }
            case .none: nil
            }
        }
        return project(_cachedWindowNodes, memo: axisSolveMemo)
    }
}
