// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension ViewportFittingAreas {
    func fittingArea(for target: ViewportColumnTarget) -> CGRect {
        let area = area(for: target.mode)
        guard let edgePeeks, target.mode == .normal else { return area }
        let leading = target.index > 0 && edgePeeks.leading > 0
            ? max(0, origin(of: parent) + edgePeeks.leading - origin(of: area))
            : 0
        let trailing = target.index < target.columnCount - 1 && edgePeeks.trailing > 0
            ? max(0, origin(of: area) + span(of: area) - (origin(of: parent) + span(of: parent) - edgePeeks.trailing))
            : 0
        guard span(of: area) - leading - trailing > target.span else { return area }
        return switch orientation {
        case .horizontal:
            CGRect(x: area.minX + leading, y: area.minY, width: area.width - leading - trailing, height: area.height)
        case .vertical:
            CGRect(x: area.minX, y: area.minY + leading, width: area.width, height: area.height - leading - trailing)
        }
    }

    func viewStartShowingEdgePeeks(
        _ viewStart: CGFloat, count: Int, gap: CGFloat, spanAt: (Int) -> CGFloat
    ) -> CGFloat? {
        guard let edgePeeks, count > 1 else { return viewStart }
        let pixel = 1.0 / max(scale, 1.0)
        let missing = missingEdgePeeks(at: viewStart, count: count, gap: gap, peeks: edgePeeks, spanAt: spanAt)
        let needsLeading = missing.leading > pixel
        let needsTrailing = missing.trailing > pixel
        guard needsLeading || needsTrailing else { return viewStart }
        guard needsLeading != needsTrailing else { return nil }
        let corrected = needsLeading ? viewStart - missing.leading : viewStart + missing.trailing
        let remaining = missingEdgePeeks(at: corrected, count: count, gap: gap, peeks: edgePeeks, spanAt: spanAt)
        guard remaining.leading <= pixel, remaining.trailing <= pixel else { return nil }
        return corrected
    }

    func missingEdgePeeks(
        at viewStart: CGFloat,
        count: Int,
        gap: CGFloat,
        peeks: EdgePeekSpans,
        spanAt: (Int) -> CGFloat
    ) -> (leading: CGFloat, trailing: CGFloat) {
        let pixel = 1.0 / max(scale, 1.0)
        let leadingEdge = viewStart + origin(of: parent)
        let trailingEdge = leadingEdge + span(of: parent)
        var leading: CGFloat = 0
        var start: CGFloat = 0
        for index in 0 ..< count {
            let span = spanAt(index)
            let end = start + span
            if peeks.leading > 0, start < leadingEdge - pixel {
                leading = max(0, min(peeks.leading, span) - (end - leadingEdge))
            }
            if peeks.trailing > 0, end > trailingEdge + pixel {
                return (leading, max(0, min(peeks.trailing, span) - (trailingEdge - start)))
            }
            start = end + gap
        }
        return (leading, 0)
    }
}

extension ViewportFittingAreas {
    private func nearestViewStartShowingEdgePeeks(
        _ viewStart: CGFloat, count: Int, gap: CGFloat,
        within range: ClosedRange<CGFloat>, spanAt: (Int) -> CGFloat
    ) -> CGFloat? {
        if let corrected = viewStartShowingEdgePeeks(viewStart, count: count, gap: gap, spanAt: spanAt),
           range.contains(corrected)
        {
            return corrected
        }
        guard let edgePeeks else { return nil }
        let pixel = 1.0 / max(scale, 1.0)
        var widest: CGFloat = 0
        for index in 0 ..< count {
            widest = max(widest, spanAt(index))
        }
        var distance: CGFloat = 1
        while distance <= widest + gap {
            for candidate in [viewStart - distance, viewStart + distance] where range.contains(candidate) {
                let missing = missingEdgePeeks(at: candidate, count: count, gap: gap, peeks: edgePeeks, spanAt: spanAt)
                if missing.leading <= pixel, missing.trailing <= pixel {
                    return candidate
                }
            }
            distance += 1
        }
        return nil
    }

    func viewStartRestoringEdgePeeks(
        _ viewStart: CGFloat, focusedIndex: Int, count: Int, gap: CGFloat, spanAt: (Int) -> CGFloat
    ) -> CGFloat {
        guard edgePeeks != nil, count > 1 else { return viewStart }
        var targetPosition: CGFloat = 0
        var stripEnd: CGFloat = 0
        for index in 0 ..< count {
            if index == focusedIndex { targetPosition = stripEnd }
            stripEnd += spanAt(index) + gap
        }
        let earliest = min(viewStart, -gap)
        let latest = max(viewStart, earliest, stripEnd - viewSpan)
        guard let corrected = nearestViewStartShowingEdgePeeks(
            viewStart, count: count, gap: gap, within: earliest ... latest, spanAt: spanAt
        ), corrected != viewStart else { return viewStart }
        guard (0 ..< count).contains(focusedIndex) else { return corrected }
        let offset = viewStart - targetPosition
        let slack = span(of: working) - spanAt(focusedIndex)
        guard offset <= 0, offset >= -slack else { return corrected }
        let limited = boundedPeekOffset(corrected - targetPosition, from: offset, slack: slack, gap: gap)
        return targetPosition + limited
    }

    func gestureViewStart(
        _ viewStart: CGFloat, focusedIndex: Int, columns: [NiriContainer], gap: CGFloat
    ) -> CGFloat {
        let strip = columns.span
        let horizontal = orientation == .horizontal
        return viewStartRestoringEdgePeeks(viewStart, focusedIndex: focusedIndex, count: strip.count, gap: gap) {
            horizontal ? strip[$0].cachedWidth : strip[$0].cachedHeight
        }
    }
}

extension ViewportState {
    func edgePeekLanding(
        _ landing: NiriGestureMomentumPlan.Landing,
        _ columns: [NiriContainer],
        geometry: NiriViewportGeometry
    ) -> NiriGestureMomentumPlan.Landing {
        guard columns.indices.contains(landing.normalizedActiveColumn),
              columns[landing.normalizedActiveColumn].effectiveSizingMode == .normal
        else { return landing }
        let sizeKeyPath = geometry.orientation.renderedSpanKeyPath
        let activePosition = containerPosition(
            at: landing.normalizedActiveColumn,
            containers: columns,
            gap: geometry.gap,
            sizeKeyPath: sizeKeyPath
        )
        let viewStart = ViewportFittingAreas(geometry: geometry).gestureViewStart(
            activePosition + CGFloat(landing.finalOffset),
            focusedIndex: landing.normalizedActiveColumn, columns: columns, gap: geometry.gap
        )
        return .init(
            finalOffset: Double(viewStart - activePosition),
            normalizedActiveColumn: landing.normalizedActiveColumn
        )
    }
}

extension ViewportFittingAreas {
    @inline(__always)
    func offsetShowingEdgePeeks(
        _ offset: CGFloat, target: ViewportColumnTarget, gap: CGFloat, spanAt: (Int) -> CGFloat
    ) -> CGFloat {
        guard target.mode == .normal, edgePeeks != nil, target.columnCount > 1 else { return offset }
        let slack = span(of: working) - target.span
        guard slack > 0 else { return offset }
        let start = target.position + offset
        guard let corrected = viewStartShowingEdgePeeks(start, count: target.columnCount, gap: gap, spanAt: spanAt),
              corrected != start
        else { return offset }
        return boundedPeekOffset(corrected - target.position, from: offset, slack: slack, gap: gap)
    }

    private func boundedPeekOffset(
        _ proposed: CGFloat, from offset: CGFloat, slack: CGFloat, gap: CGFloat
    ) -> CGFloat {
        let padding = min(gap, slack / 2)
        let lower = min(offset, padding - slack)
        let upper = max(offset, -padding)
        return proposed.clamped(to: lower ... upper)
    }
}
