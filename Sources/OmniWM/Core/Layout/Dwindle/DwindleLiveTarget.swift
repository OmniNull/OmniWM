// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct DwindleLivePointer {
    let point: CGPoint
    let carriedCenter: CGPoint?
    let time: TimeInterval
    let workspace: CGRect
}

struct DwindleLiveTile {
    let token: WindowToken
    let frame: CGRect
    let workspace: CGRect
    let originalSide: Direction?
    var direction: Direction?

    func choice(at point: CGPoint, carriedCenter: CGPoint?) -> Direction? {
        let side = WindowMoveGeometry.insertionDirection(at: point, in: frame)
        guard let originalSide, side == originalSide,
              let carriedCenter, frame.contains(carriedCenter)
        else { return side }
        return WindowMoveGeometry.insertionDirection(at: carriedCenter, in: frame)
    }

    func changed(at point: CGPoint, carriedCenter: CGPoint?) -> Self? {
        let next = choice(at: point, carriedCenter: carriedCenter)
        guard next != direction else { return nil }
        let margin = min(4, min(frame.width, frame.height) / 20)
        func keepsChoice(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
            let sample = CGPoint(x: point.x + dx, y: point.y + dy)
            let center = carriedCenter.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            return choice(at: sample, carriedCenter: center) == direction
        }
        if keepsChoice(-margin, -margin) || keepsChoice(-margin, margin)
            || keepsChoice(margin, -margin) || keepsChoice(margin, margin) { return nil }
        var result = self
        result.direction = next
        return result
    }
}

enum DwindleLiveZone {
    case tile(DwindleLiveTile)
    case edge(Direction, CGRect)
    case region(CGRect)
}

struct DwindleLiveTarget {
    let zone: DwindleLiveZone
    let time: TimeInterval
    var retarget = false
}

extension DwindleLayoutEngine {
    enum LiveTargetChange {
        case held
        case change(DwindleLiveTile)
        case leave
    }

    func liveTargetChange(at point: CGPoint, carriedCenter: CGPoint?, from start: CGPoint) -> LiveTargetChange {
        switch liveMove?.accepted {
        case let .tile(tile):
            guard tile.frame.contains(point), tile.workspace.contains(point),
                  workspaceEdgeDirection(at: point, in: tile.workspace, from: start) == nil
            else { return .leave }
            guard let next = tile.changed(at: point, carriedCenter: carriedCenter) else { return .held }
            return .change(next)
        case let .edge(direction, frame):
            return frame.contains(point) && workspaceEdgeDirection(at: point, in: frame, from: start) == direction
                ? .held : .leave
        case let .region(frame):
            return frame.contains(point) ? .held : .leave
        case nil:
            return .leave
        }
    }

    func liveTile(
        _ token: WindowToken, frame: CGRect, source: borrowing DwindleNode, state: borrowing DwindleWorkspaceState,
        pointer: DwindleLivePointer
    ) -> DwindleLiveTile {
        var originalSide: Direction?
        if pointer.carriedCenter != nil, let node = state.leafByToken[token], source.sibling() === node,
           let own = source.presentedFrame(at: pointer.time)
        {
            if own.maxX <= frame.minX { originalSide = .left }
            else if own.minX >= frame.maxX { originalSide = .right }
            else if own.maxY <= frame.minY { originalSide = .down }
            else if own.minY >= frame.maxY { originalSide = .up }
        }
        var tile = DwindleLiveTile(
            token: token, frame: frame, workspace: pointer.workspace, originalSide: originalSide
        )
        tile.direction = tile.choice(at: pointer.point, carriedCenter: pointer.carriedCenter)
        return tile
    }
}
