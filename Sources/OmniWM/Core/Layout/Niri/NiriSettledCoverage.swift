// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum NiriMonitorPlaneGeometry {
    static func sharedHorizontalEdge(of source: CGRect, with other: CGRect) -> AxisHideEdge? {
        guard min(source.maxY, other.maxY) > max(source.minY, other.minY) else { return nil }
        if source.minX == other.maxX { return .minimum }
        if source.maxX == other.minX { return .maximum }
        return nil
    }

    static func sharedHorizontalOverflowEdge(
        _ frame: CGRect, source: HiddenPlacementMonitorContext, monitors: [HiddenPlacementMonitorContext]
    ) -> AxisHideEdge? {
        guard !source.frame.contains(frame), !frame.intersection(source.frame).isEmpty else { return nil }
        for monitor in monitors where monitor.id != source.id && !frame.intersection(monitor.frame).isEmpty {
            if let edge = sharedHorizontalEdge(of: source.frame, with: monitor.frame) { return edge }
        }
        return nil
    }

    static func clampedFrame(
        _ frame: CGRect,
        screenClampRect: CGRect,
        orientation: Monitor.Orientation
    ) -> CGRect {
        var clampedFrame = frame
        switch orientation {
        case .horizontal:
            let minX = (screenClampRect.minX - clampedFrame.width + 1).rounded(.up)
            let maxX = (screenClampRect.maxX - 1).rounded(.down)
            if maxX >= minX {
                clampedFrame.origin.x = min(max(clampedFrame.origin.x, minX), maxX)
            }
        case .vertical:
            let minY = (screenClampRect.minY + 1).rounded(.up) - clampedFrame.height
            let maxY = (screenClampRect.maxY + clampedFrame.height - 1).rounded(.down) - clampedFrame.height
            if maxY >= minY {
                clampedFrame.origin.y = min(max(clampedFrame.origin.y, minY), maxY)
            }
        }
        return clampedFrame
    }

    static func overflowEdgeIntersectingNeighboringMonitor(
        _ renderedRect: CGRect,
        viewportFrame: CGRect,
        orientation: Monitor.Orientation,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext?,
        hiddenPlacementMonitors: [HiddenPlacementMonitorContext]
    ) -> AxisHideEdge? {
        guard let rect = hiddenPlacementMonitor.map({
            crossAxisClipped(renderedRect, to: $0.frame, orientation: orientation)
        }) ?? renderedRect
        else { return nil }
        let (minimumOverflow, maximumOverflow) = overflowRects(
            of: rect,
            beyond: viewportFrame,
            orientation: orientation
        )

        if let minimumOverflow {
            for otherMonitor in hiddenPlacementMonitors where !ownsViewport(
                otherMonitor,
                hiddenPlacementMonitor: hiddenPlacementMonitor,
                viewportFrame: viewportFrame
            ) {
                if minimumOverflow.intersects(otherMonitor.frame) {
                    return .minimum
                }
            }
        }

        if let maximumOverflow {
            for otherMonitor in hiddenPlacementMonitors where !ownsViewport(
                otherMonitor,
                hiddenPlacementMonitor: hiddenPlacementMonitor,
                viewportFrame: viewportFrame
            ) {
                if maximumOverflow.intersects(otherMonitor.frame) {
                    return .maximum
                }
            }
        }

        return nil
    }

    private static func overflowRects(
        of renderedRect: CGRect,
        beyond viewportFrame: CGRect,
        orientation: Monitor.Orientation
    ) -> (minimum: CGRect?, maximum: CGRect?) {
        let minimumOverflow: CGRect?
        let maximumOverflow: CGRect?
        switch orientation {
        case .horizontal:
            let minimumMaxX = min(renderedRect.maxX, viewportFrame.minX)
            minimumOverflow = minimumMaxX > renderedRect.minX
                ? CGRect(
                    x: renderedRect.minX,
                    y: renderedRect.minY,
                    width: minimumMaxX - renderedRect.minX,
                    height: renderedRect.height
                )
                : nil
            let maximumMinX = max(renderedRect.minX, viewportFrame.maxX)
            maximumOverflow = renderedRect.maxX > maximumMinX
                ? CGRect(
                    x: maximumMinX,
                    y: renderedRect.minY,
                    width: renderedRect.maxX - maximumMinX,
                    height: renderedRect.height
                )
                : nil
        case .vertical:
            let minimumMaxY = min(renderedRect.maxY, viewportFrame.minY)
            minimumOverflow = minimumMaxY > renderedRect.minY
                ? CGRect(
                    x: renderedRect.minX,
                    y: renderedRect.minY,
                    width: renderedRect.width,
                    height: minimumMaxY - renderedRect.minY
                )
                : nil
            let maximumMinY = max(renderedRect.minY, viewportFrame.maxY)
            maximumOverflow = renderedRect.maxY > maximumMinY
                ? CGRect(
                    x: renderedRect.minX,
                    y: maximumMinY,
                    width: renderedRect.width,
                    height: renderedRect.maxY - maximumMinY
                )
                : nil
        }

        return (minimumOverflow, maximumOverflow)
    }

    private static func ownsViewport(
        _ candidateMonitor: HiddenPlacementMonitorContext,
        hiddenPlacementMonitor: HiddenPlacementMonitorContext?,
        viewportFrame: CGRect
    ) -> Bool {
        if let hiddenPlacementMonitor {
            return candidateMonitor.id == hiddenPlacementMonitor.id
        }

        return candidateMonitor.frame.intersects(viewportFrame)
            || candidateMonitor.visibleFrame.intersects(viewportFrame)
    }
}

struct NiriSettledCoverageEvaluator {
    struct Input {
        let containerSpans: [CGFloat]
        let selectedIndex: Int
        let activeIndex: Int
        let semanticOffset: CGFloat
        let gap: CGFloat
        let workingFrame: CGRect
        let sourceMonitor: HiddenPlacementMonitorContext
        let monitors: [HiddenPlacementMonitorContext]
        let orientation: Monitor.Orientation
        let scale: CGFloat
        var edgePicturesAvailable = true
        var readySharedEdgeColumns: Set<Int> = []

        fileprivate func renderedContainerRect(
            position: CGFloat,
            span: CGFloat,
            viewPosition: CGFloat
        ) -> CGRect {
            let scale = max(1, self.scale)
            let rect: CGRect = switch orientation {
            case .horizontal:
                CGRect(
                    x: workingFrame.minX + position,
                    y: workingFrame.minY,
                    width: span,
                    height: workingFrame.height
                )
            case .vertical:
                CGRect(
                    x: workingFrame.minX,
                    y: workingFrame.minY + position,
                    width: workingFrame.width,
                    height: span
                )
            }
            let canonicalRect = rect.roundedToPhysicalPixels(scale: scale)
            let renderedRect: CGRect = switch orientation {
            case .horizontal:
                canonicalRect.offsetBy(dx: -viewPosition, dy: 0)
            case .vertical:
                canonicalRect.offsetBy(dx: 0, dy: -viewPosition)
            }
            return renderedRect.roundedToPhysicalPixels(scale: scale)
        }

        fileprivate func visibleContainerRect(
            _ renderedRect: CGRect,
            within revealFrame: CGRect,
            isActive: Bool,
            hasSharedEdgePicture: Bool = false
        ) -> CGRect? {
            if orientation == .horizontal, hasSharedEdgePicture,
               NiriMonitorPlaneGeometry.sharedHorizontalOverflowEdge(
                   renderedRect, source: sourceMonitor, monitors: monitors
               ) != nil
            {
                let visible = renderedRect.intersection(sourceMonitor.frame).intersection(workingFrame)
                return visible.isEmpty ? nil : visible
            }
            if orientation == .vertical, !edgePicturesAvailable, !isActive,
               renderedRect.maxY > sourceMonitor.frame.maxY,
               monitors.contains(where: { $0.id != sourceMonitor.id })
            {
                return nil
            }
            if NiriSettledCoverageEvaluator.primaryIntersects(
                renderedRect,
                revealFrame,
                orientation: orientation
            ), NiriMonitorPlaneGeometry.overflowEdgeIntersectingNeighboringMonitor(
                renderedRect,
                viewportFrame: workingFrame,
                orientation: orientation,
                hiddenPlacementMonitor: sourceMonitor,
                hiddenPlacementMonitors: monitors
            ) == nil {
                let clampedRect = NiriMonitorPlaneGeometry.clampedFrame(
                    renderedRect,
                    screenClampRect: sourceMonitor.frame,
                    orientation: orientation
                )
                if NiriMonitorPlaneGeometry.overflowEdgeIntersectingNeighboringMonitor(
                    clampedRect,
                    viewportFrame: workingFrame,
                    orientation: orientation,
                    hiddenPlacementMonitor: sourceMonitor,
                    hiddenPlacementMonitors: monitors
                ) == nil {
                    let visibleRect = clampedRect.intersection(workingFrame)
                    if !visibleRect.isNull {
                        return visibleRect
                    }
                }
            }
            return nil
        }
    }

    private struct Score {
        let selectedVisibility: CGFloat
        let coverage: CGFloat
        let movement: CGFloat
        let rank: Int
    }

    static func bestOffset(for input: Input) -> CGFloat {
        guard input.containerSpans.indices.contains(input.selectedIndex),
              input.containerSpans.indices.contains(input.activeIndex)
        else {
            return input.semanticOffset
        }

        let scale = max(1, input.scale)
        let pixel = 1 / scale
        let selectedPosition = containerPosition(
            at: input.selectedIndex,
            spans: input.containerSpans,
            gap: input.gap
        )
        let activePosition = containerPosition(
            at: input.activeIndex,
            spans: input.containerSpans,
            gap: input.gap
        )
        let selectedSpan = input.containerSpans[input.selectedIndex]
        let viewportSpan = primarySpan(of: input.workingFrame, orientation: input.orientation)
        let padding = ((viewportSpan - selectedSpan) / 2).clamped(to: 0 ... input.gap)
        let leadingOffset = (
            selectedPosition - activePosition - padding
        ).roundedToPhysicalPixel(scale: scale)
        let trailingOffset = (
            selectedPosition - activePosition - (viewportSpan - padding - selectedSpan)
        ).roundedToPhysicalPixel(scale: scale)
        var bestOffset = input.semanticOffset
        var bestScore = score(offset: input.semanticOffset, rank: 0, input: input)

        let leadingScore = score(offset: leadingOffset, rank: 1, input: input)
        if isBetter(leadingScore, than: bestScore, pixel: pixel) {
            bestOffset = leadingOffset
            bestScore = leadingScore
        }

        let trailingScore = score(offset: trailingOffset, rank: 2, input: input)
        if isBetter(trailingScore, than: bestScore, pixel: pixel) {
            bestOffset = trailingOffset
        }

        return bestOffset
    }

    private static func score(
        offset: CGFloat,
        rank: Int,
        input: Input
    ) -> Score {
        let activePosition = containerPosition(
            at: input.activeIndex,
            spans: input.containerSpans,
            gap: input.gap
        )
        let viewPosition = activePosition + offset
        let revealFrame: CGRect = switch input.orientation {
        case .horizontal:
            input.workingFrame.insetBy(dx: -input.workingFrame.width * 0.25, dy: 0)
        case .vertical:
            input.workingFrame.insetBy(dx: 0, dy: -input.workingFrame.height * 0.25)
        }
        var position: CGFloat = 0
        var coverage: CGFloat = 0
        var coveredEnd = primaryOrigin(of: input.workingFrame, orientation: input.orientation)
        var selectedVisibility: CGFloat = 0

        for index in input.containerSpans.indices {
            let span = input.containerSpans[index]
            let renderedRect = input.renderedContainerRect(
                position: position,
                span: span,
                viewPosition: viewPosition
            )

            if let visibleRect = input.visibleContainerRect(
                renderedRect, within: revealFrame, isActive: index == input.activeIndex,
                hasSharedEdgePicture: input.readySharedEdgeColumns.contains(index)
            ) {
                let start = primaryOrigin(of: visibleRect, orientation: input.orientation)
                let end = primaryMaximum(of: visibleRect, orientation: input.orientation)
                let uncoveredStart = max(start, coveredEnd)
                if end > uncoveredStart {
                    coverage += end - uncoveredStart
                    coveredEnd = end
                }
                if index == input.selectedIndex {
                    selectedVisibility = max(0, end - start)
                }
            }

            position += span + input.gap
        }

        return Score(
            selectedVisibility: selectedVisibility,
            coverage: coverage,
            movement: rank == 0 ? 0 : abs(offset - input.semanticOffset),
            rank: rank
        )
    }

    private static func isBetter(_ candidate: Score, than current: Score, pixel: CGFloat) -> Bool {
        if candidate.selectedVisibility > current.selectedVisibility + pixel {
            return true
        }
        if current.selectedVisibility > candidate.selectedVisibility + pixel {
            return false
        }
        if candidate.coverage > current.coverage + pixel {
            return true
        }
        if current.coverage > candidate.coverage + pixel {
            return false
        }
        if candidate.movement < current.movement {
            return true
        }
        if current.movement < candidate.movement {
            return false
        }
        return candidate.rank < current.rank
    }

    private static func containerPosition(
        at index: Int,
        spans: [CGFloat],
        gap: CGFloat
    ) -> CGFloat {
        var position: CGFloat = 0
        for candidateIndex in 0 ..< index {
            position += spans[candidateIndex] + gap
        }
        return position
    }

    private static func primaryIntersects(
        _ lhs: CGRect,
        _ rhs: CGRect,
        orientation: Monitor.Orientation
    ) -> Bool {
        switch orientation {
        case .horizontal:
            lhs.maxX > rhs.minX && lhs.minX < rhs.maxX
        case .vertical:
            lhs.maxY > rhs.minY && lhs.minY < rhs.maxY
        }
    }

    private static func primaryOrigin(
        of rect: CGRect,
        orientation: Monitor.Orientation
    ) -> CGFloat {
        switch orientation {
        case .horizontal: rect.minX
        case .vertical: rect.minY
        }
    }

    private static func primaryMaximum(
        of rect: CGRect,
        orientation: Monitor.Orientation
    ) -> CGFloat {
        switch orientation {
        case .horizontal: rect.maxX
        case .vertical: rect.maxY
        }
    }

    private static func primarySpan(
        of rect: CGRect,
        orientation: Monitor.Orientation
    ) -> CGFloat {
        switch orientation {
        case .horizontal: rect.width
        case .vertical: rect.height
        }
    }
}

extension NiriLayoutEngine {
    @discardableResult
    func recoverSettledCoverage(
        context: NiriInteractionContext,
        state: inout ViewportState
    ) -> Bool {
        assertSanctionedMutation()
        guard interactiveResize == nil, interactiveMove == nil else { return false }
        let settings = effectiveSettings(in: context.workspaceId)
        guard settings.centerFocusedColumn != .always else { return false }

        guard singleWindowLayoutContext(
                  in: context.workspaceId,
                  excluding: projectionExclusions(in: context.workspaceId)
              ) == nil,
              let sourceMonitor = monitorForWorkspace(context.workspaceId)
        else {
            return false
        }

        return withProjectedViewport(state: &state, context: context) { containers, projectedState in
            guard !centresWholeStrip(containers, context: context),
                  containers.count > 1,
                  containers.allSatisfy({ $0.effectiveSizingMode == .normal }),
                  let selectedNodeId = projectedState.selectedNodeId,
                  let selectedNode = findNode(by: selectedNodeId, in: context.workspaceId) as? NiriWindow,
                  !isExcludedFromProjection(selectedNode.token, in: context.workspaceId),
                  let selectedContainer = findColumn(containing: selectedNode, in: context.workspaceId),
                  selectedContainer.effectiveSizingMode == .normal,
                  let selectedIndex = containers.firstIndex(where: { $0 === selectedContainer }),
                  let spans = settledCoverageSpans(in: containers, orientation: context.orientation)
            else {
                return false
            }

            let activeIndex = projectedState.activeColumnIndex.clamped(to: 0 ... containers.count - 1)
            var readyColumns: Set<Int> = []
            let ready = context.readySharedEdgeTokens
            if context.orientation == .horizontal, edgePicturesAvailable, !ready.isEmpty {
                for (index, column) in containers.enumerated() {
                    let windows = projectedWindows(in: column, workspaceId: context.workspaceId)
                    if column.isTabbed {
                        if let tab = projectedActiveWindow(in: column, workspaceId: context.workspaceId),
                           ready.contains(tab.token) { readyColumns.insert(index) }
                    } else if !windows.isEmpty, windows.allSatisfy({ ready.contains($0.token) }) {
                        readyColumns.insert(index)
                    }
                }
            }
            let offset = settledCoverageOffset(
                for: .init(
                    containerSpans: spans,
                    selectedIndex: selectedIndex,
                    activeIndex: activeIndex,
                    semanticOffset: projectedState.viewOffset,
                    gap: context.gaps,
                    workingFrame: context.workingFrame,
                    sourceMonitor: HiddenPlacementMonitorContext(sourceMonitor),
                    monitors: monitors.values.map(HiddenPlacementMonitorContext.init),
                    orientation: context.orientation,
                    scale: sourceMonitor.scale,
                    edgePicturesAvailable: edgePicturesAvailable, readySharedEdgeColumns: readyColumns
                )
            )
            guard abs(offset - projectedState.viewOffset) > 0.0001 else { return false }

            projectedState.animateToOffset(offset, motion: context.motion, scale: sourceMonitor.scale)
            return true
        } ?? false
    }

    private func settledCoverageSpans(
        in containers: [NiriContainer],
        orientation: Monitor.Orientation
    ) -> [CGFloat]? {
        var spans: [CGFloat] = []
        spans.reserveCapacity(containers.count)
        for container in containers {
            let span: CGFloat = switch orientation {
            case .horizontal: container.settledWidth
            case .vertical: container.settledHeight
            }
            guard span > 0 else { return nil }
            spans.append(span)
        }
        return spans
    }
}
