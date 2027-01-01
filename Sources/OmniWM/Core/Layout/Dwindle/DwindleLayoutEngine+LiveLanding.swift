// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension DwindleLayoutEngine {
    var liveLanding: DragLanding? {
        guard let token = liveMoveToken, let workspaceId = liveMoveWorkspaceId, let place = liveMove?.place
        else { return nil }
        return withLiveMoveSource { source, _ in
            source.cachedContentFrame
                .map { DragLanding(token: token, workspaceId: workspaceId, place: place, frame: $0) }
        } ?? nil
    }

    func splitLandingPlace(
        _ splitId: DwindleNodeId, in workspaceId: WorkspaceDescriptor.ID
    ) -> DragLanding.Place? {
        guard let state = existingState(for: workspaceId),
              let split = findNodeById(splitId, in: state.root),
              let first = split.firstChild(), let second = split.secondChild()
        else { return nil }
        let source = liveMoveWorkspaceId == workspaceId ? liveMoveToken : nil
        func nearest(in node: DwindleNode, last: Bool) -> WindowToken? {
            if let tile = node.tile {
                let token = visibleMember(in: tile, excluding: state.excludedTokens)?.token
                return token == source ? nil : token
            }
            guard let left = node.firstChild(), let right = node.secondChild() else { return nil }
            return nearest(in: last ? right : left, last: last)
                ?? nearest(in: last ? left : right, last: last)
        }
        guard let before = nearest(in: first, last: true), let after = nearest(in: second, last: false)
        else { return nil }
        return .between(before, after)
    }
}
