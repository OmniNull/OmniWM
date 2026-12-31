// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum OverviewNavigation {
    private static let navigationGeometryEpsilon: CGFloat = 0.5
    private static let sidewaysCost: CGFloat = 2.2

    private struct HorizontalCandidate {
        let handle: WindowHandle
        let midY: CGFloat
        let horizontalDistance: CGFloat
        let verticalDistance: CGFloat
        let verticalOverlap: CGFloat
    }

    static func findNextWindow(
        in layout: OverviewLayout,
        from currentHandle: WindowHandle?,
        direction: Direction
    ) -> WindowHandle? {
        guard let firstMatchingHandle = OverviewSearchFilter.firstMatchingWindow(in: layout)?.handle else {
            return nil
        }
        guard let currentHandle,
              let currentWindow = layout.window(for: currentHandle),
              currentWindow.matchesSearch
        else {
            return firstMatchingHandle
        }

        switch direction {
        case .left:
            return findHorizontalWindow(
                in: layout,
                from: currentWindow,
                movingLeft: true
            )

        case .right:
            return findHorizontalWindow(
                in: layout,
                from: currentWindow,
                movingLeft: false
            )

        case .up,
             .down:
            return nearestSelection(
                in: layout, from: currentWindow.overviewFrame, movingUp: direction == .up,
                among: selections(in: layout, searching: true)
            )?.windowHandle
        }
    }

    static func nearestSelection(
        in layout: borrowing OverviewLayout,
        from frame: CGRect,
        movingUp: Bool,
        among candidates: [OverviewSelection]
    ) -> OverviewSelection? {
        var nearest: OverviewSelection?
        var lowestCost = CGFloat.infinity
        for candidate in candidates {
            if let handle = candidate.windowHandle, layout.window(for: handle)?.isDisplayed != true { continue }
            guard let other = candidate.frame(in: layout) else { continue }
            let gap = movingUp ? other.minY - frame.maxY : frame.minY - other.maxY
            guard gap > -navigationGeometryEpsilon else { continue }
            let cost = abs(other.midY - frame.midY) + abs(other.midX - frame.midX) * sidewaysCost
            guard cost < lowestCost else { continue }
            nearest = candidate
            lowestCost = cost
        }
        return nearest
    }

    private static func findHorizontalWindow(
        in layout: OverviewLayout,
        from currentWindow: OverviewWindowItem,
        movingLeft: Bool
    ) -> WindowHandle {
        let currentFrame = currentWindow.overviewFrame
        var directCandidate: HorizontalCandidate?

        for section in layout.workspaceSections where section.workspaceId == currentWindow.workspaceId {
            for window in section.windows
                where window.matchesSearch && window.isDisplayed && window.handle != currentWindow.handle
            {
                let frame = window.overviewFrame
                let horizontalDelta = frame.midX - currentFrame.midX
                let verticalOverlap = min(frame.maxY, currentFrame.maxY) - max(frame.minY, currentFrame.minY)
                guard abs(horizontalDelta) > navigationGeometryEpsilon,
                      verticalOverlap > navigationGeometryEpsilon
                else {
                    continue
                }

                let candidate = HorizontalCandidate(
                    handle: window.handle,
                    midY: frame.midY,
                    horizontalDistance: abs(horizontalDelta),
                    verticalDistance: abs(frame.midY - currentFrame.midY),
                    verticalOverlap: verticalOverlap
                )
                let isDirect = movingLeft ? horizontalDelta < 0 : horizontalDelta > 0
                if isDirect,
                   directCandidate.map({ isBetterAligned(candidate, than: $0) }) ?? true
                {
                    directCandidate = candidate
                }
            }
        }

        return directCandidate?.handle ?? currentWindow.handle
    }

    private static func isBetterAligned(
        _ candidate: HorizontalCandidate,
        than current: HorizontalCandidate
    ) -> Bool {
        if candidate.horizontalDistance != current.horizontalDistance {
            return candidate.horizontalDistance < current.horizontalDistance
        }
        return isBetterVerticalMatch(candidate, than: current)
    }

    private static func isBetterVerticalMatch(
        _ candidate: HorizontalCandidate,
        than current: HorizontalCandidate
    ) -> Bool {
        if candidate.verticalOverlap != current.verticalOverlap {
            return candidate.verticalOverlap > current.verticalOverlap
        }
        if candidate.verticalDistance != current.verticalDistance {
            return candidate.verticalDistance < current.verticalDistance
        }
        if candidate.midY != current.midY {
            return candidate.midY > current.midY
        }
        if candidate.handle.pid != current.handle.pid {
            return candidate.handle.pid < current.handle.pid
        }
        return candidate.handle.windowId < current.handle.windowId
    }
}

extension OverviewNavigation {
    static func selectionAfterRemoving(
        _ removedHandle: WindowHandle,
        from visibleOrder: [WindowHandle],
        availableHandles: Set<WindowHandle>
    ) -> WindowHandle? {
        guard let removedIndex = visibleOrder.firstIndex(of: removedHandle) else {
            return visibleOrder.first { availableHandles.contains($0) }
        }
        if removedIndex + 1 < visibleOrder.count,
           let next = visibleOrder[(removedIndex + 1)...].first(where: { availableHandles.contains($0) })
        {
            return next
        }
        return visibleOrder[..<removedIndex].reversed().first { availableHandles.contains($0) }
    }
}
