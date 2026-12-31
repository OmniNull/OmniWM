// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

enum OverviewPlaceFinder {
    private static let sidewaysCost: CGFloat = 2.2
    private static let shortestStep: CGFloat = 4

    static func nearest(
        to point: CGPoint,
        in places: some Collection<OverviewPlace>,
        stopsOnly: Bool = true
    ) -> OverviewPlace? {
        places.lazy.filter { $0.isStop || !stopsOnly }
            .min { distance(from: point, to: $0) < distance(from: point, to: $1) }
    }

    static func next(
        from place: OverviewPlace,
        direction: Direction,
        in places: some Collection<OverviewPlace>
    ) -> OverviewPlace? {
        let start = place.frame.center
        var best: OverviewPlace?
        var lowestCost = CGFloat.infinity
        for candidate in places where candidate.isStop {
            let end = candidate.frame.center
            let (along, across) = switch direction {
            case .left: (start.x - end.x, start.y - end.y)
            case .right: (end.x - start.x, start.y - end.y)
            case .up: (end.y - start.y, start.x - end.x)
            case .down: (start.y - end.y, start.x - end.x)
            }
            guard along > shortestStep else { continue }
            let cost = along + abs(across) * sidewaysCost
            guard cost < lowestCost else { continue }
            best = candidate
            lowestCost = cost
        }
        return best
    }

    @MainActor
    static func find(
        _ query: String, in layout: OverviewLayout, among places: some Collection<OverviewPlace>,
        moving handle: WindowHandle
    ) -> OverviewPlace? {
        let sections = layout.workspaceSections
        let windows = sections.lazy.flatMap(\.windows).filter { $0.handle !== handle && $0.isDisplayed }
        if let window = windows.first(where: { $0.title.localizedCaseInsensitiveContains(query) })
            ?? windows.first(where: { $0.appName.localizedCaseInsensitiveContains(query) })
        {
            return place(rightOf: window, in: layout, among: places)
        }
        guard let workspaceId = sections.first(where: {
            $0.name.range(of: query, options: [.caseInsensitive, .anchored]) != nil
        })?.workspaceId else { return nil }
        return places.first { $0.target == .workspaceMove(workspaceId: workspaceId) }
    }

    @MainActor
    private static func place(
        rightOf window: OverviewWindowItem, in layout: OverviewLayout, among places: some Collection<OverviewPlace>
    ) -> OverviewPlace? {
        let picture = window.pictureFrame(layout.metrics)
        let side = CGPoint(x: picture.minX + picture.width * 0.92, y: picture.midY)
        let own = places.filter { layout.workspaceId(of: $0.target) == window.workspaceId }
        if let target = layout.placementTarget(inContentAt: side),
           let place = own.first(where: { $0.target == target })
        {
            return place
        }
        return nearest(to: side, in: own, stopsOnly: false)
    }

    private static func distance(from point: CGPoint, to place: OverviewPlace) -> CGFloat {
        hypot(place.frame.midX - point.x, place.frame.midY - point.y)
    }
}
