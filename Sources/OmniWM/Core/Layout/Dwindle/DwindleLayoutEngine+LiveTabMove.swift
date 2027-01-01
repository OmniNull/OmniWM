// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct DwindleTabMoveTarget {
    let token: WindowToken
    let index: Int
}

extension DwindleLayoutEngine {
    var liveTabMoveToken: WindowToken? {
        guard liveMove?.floatingFrame != nil else { return nil }
        return liveMoveToken
    }

    var liveTabMoveFloatingFrame: CGRect? {
        liveMove?.floatingFrame
    }

    func liveMoveSetFloatingFrame(_ frame: CGRect) {
        assertSanctionedMutation()
        liveMove?.floatingFrame = frame
    }

    func liveTabMoveBegin(
        token: WindowToken,
        startLocation: CGPoint,
        holding region: CGRect? = nil,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        guard liveMoveBegin(token: token, startLocation: startLocation, holding: region, in: workspaceId)
        else { return false }
        if let state = existingState(for: workspaceId), let tile = state.leafByToken[token]?.tile {
            keepLiveTabPeerVisible(tile, token: token, state: state)
        }
        return true
    }

    func liveTabMoveUpdate(
        currentLocation: CGPoint,
        at time: TimeInterval,
        workspaceFrame: CGRect,
        railTarget: DwindleTabMoveTarget?
    ) -> Bool {
        assertSanctionedMutation()
        guard let move = interactiveMove, liveTabMoveToken == move.token else { return false }
        if let railTarget {
            liveMove?.accepted = nil
            liveMove?.entry = nil
            return withLiveMoveSource { _, state in
                guard joinLiveTab(move.token, target: railTarget, state: state, in: move.workspaceId)
                else { return false }
                let peer = state.leafByToken[move.token]?.tile?.activeToken ?? railTarget.token
                acceptLiveMove(.tab(peer), zone: nil, state: state)
                return true
            } ?? false
        }
        return liveMoveUpdate(currentLocation: currentLocation, at: time, workspaceFrame: workspaceFrame)
    }

    func joinLiveTab(
        _ token: WindowToken,
        target: DwindleTabMoveTarget,
        state: DwindleWorkspaceState,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        guard !state.excludedTokens.contains(target.token),
              let source = state.leafByToken[token],
              let destination = state.leafByToken[target.token], let tile = destination.tile,
              !isWindowFullscreen(target.token, in: workspaceId)
        else { return false }
        let peer = tile.activeToken == token ? nil : tile.activeToken
        let joined = source !== destination
        if joined, !groupWindow(token, into: target.token, in: workspaceId) { return false }
        let changed = tile.reorder(token, to: min(max(0, target.index), tile.members.count - 1))
        if let peer { _ = tile.activate(peer) }
        keepLiveTabPeerVisible(tile, token: token, state: state)
        return joined || changed
    }

    private func keepLiveTabPeerVisible(
        _ tile: DwindleTile,
        token: WindowToken,
        state: DwindleWorkspaceState
    ) {
        guard tile.activeToken == token, tile.isGrouped else { return }
        for index in tile.members.indices {
            let peer = tile.members[index].token
            if peer != token, !state.excludedTokens.contains(peer) {
                _ = tile.activate(peer)
                return
            }
        }
    }
}
