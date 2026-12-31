// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct DwindleLiveMove: ~Copyable {
    let token: WindowToken
    let workspaceId: WorkspaceDescriptor.ID
    var before: DwindleLayoutSnapshot?
    var entry: DwindleLayoutSnapshot?
    var accepted: DwindleLiveZone?
    var place = DragLanding.Place.home
    var arrival: DragLanding.Place?
    var floatingFrame: CGRect?

    init(
        token: WindowToken,
        workspaceId: WorkspaceDescriptor.ID,
        before: consuming DwindleLayoutSnapshot,
        acceptedRegion: CGRect?
    ) {
        self.token = token
        self.workspaceId = workspaceId
        self.before = consume before
        accepted = acceptedRegion.map(DwindleLiveZone.region)
    }
}

extension DwindleLayoutEngine {
    var liveMoveWorkspaceId: WorkspaceDescriptor.ID? {
        liveMove?.workspaceId
    }

    var liveMoveToken: WindowToken? {
        liveMove?.token
    }

    func liveMoveBegin(
        token: WindowToken,
        startLocation: CGPoint,
        startFrame: CGRect? = nil,
        holding region: CGRect? = nil,
        in workspaceId: WorkspaceDescriptor.ID
    ) -> Bool {
        assertSanctionedMutation()
        guard liveMoveWorkspaceId == nil,
              interactiveMoveBegin(
                  token: token, startLocation: startLocation, startFrame: startFrame, allowsInsertion: true,
                  in: workspaceId
              )
        else { return false }
        guard let before = layoutSnapshot(in: workspaceId) else {
            interactiveMoveCancel()
            return false
        }
        liveMove = DwindleLiveMove(
            token: token, workspaceId: workspaceId, before: consume before, acceptedRegion: region
        )
        return true
    }

    func liveMoveHoldsTarget(at point: CGPoint) -> Bool {
        guard let move = interactiveMove, case .held = liveTargetChange(
            at: point, carriedCenter: nil, from: move.startLocation
        ) else { return false }
        return hasLiveSource
    }

    private var hasLiveSource: Bool {
        withLiveMoveSource { _, _ in true } ?? false
    }

    func liveMoveUpdate(
        currentLocation: CGPoint,
        at time: TimeInterval,
        workspaceFrame: CGRect
    ) -> Bool {
        assertSanctionedMutation()
        guard liveMoveWorkspaceId != nil else { return false }
        guard let region = prepareLiveMoveTarget(at: currentLocation, time: time, workspaceFrame: workspaceFrame)
        else { return false }
        return applyLiveMoveTarget(in: region)
    }

    func prepareLiveMoveTarget(
        at point: CGPoint,
        carriedCenter: CGPoint? = nil,
        time: TimeInterval,
        workspaceFrame: CGRect
    ) -> DwindleLiveTarget? {
        guard let move = interactiveMove else { return nil }
        let change = liveTargetChange(at: point, carriedCenter: carriedCenter, from: move.startLocation)
        if case .held = change {
            if !hasLiveSource { interactiveMoveCancel() }
            return nil
        }
        guard let proposal = withLiveMoveSource({ source, state -> DwindleLiveTarget? in
            if case let .change(tile) = change, state.leafByToken[tile.token] != nil,
               !state.excludedTokens.contains(tile.token), !isWindowFullscreen(tile.token, in: move.workspaceId)
            {
                interactiveMove?.target = .tile(tile.token, direction: tile.direction)
                return DwindleLiveTarget(zone: .tile(tile), time: time, retarget: true)
            }
            let pointer = DwindleLivePointer(
                point: point, carriedCenter: carriedCenter, time: time, workspace: workspaceFrame
            )
            return acquireLiveTarget(move, source: source, state: state, pointer: pointer)
        })
        else {
            interactiveMoveCancel()
            return nil
        }
        return proposal
    }

    private func acquireLiveTarget(
        _ move: DwindleInteractiveMove,
        source: borrowing DwindleNode,
        state: borrowing DwindleWorkspaceState,
        pointer: DwindleLivePointer
    ) -> DwindleLiveTarget? {
        liveMove?.accepted = nil
        liveMove?.entry = nil
        guard pointer.workspace.contains(pointer.point) else { return nil }
        let hit = updateInteractiveMoveTarget(
            move, source: source, currentLocation: pointer.point, at: pointer.time, workspaceFrame: pointer.workspace
        )
        let zone: DwindleLiveZone
        switch interactiveMove?.target {
        case .tile,
             nil:
            let token: WindowToken
            let frame: CGRect
            if let target = hit.token, let region = hit.region {
                token = target
                frame = region
            } else {
                guard liveTabMoveToken != nil, let peer = source.tile?.activeToken, peer != move.token,
                      let ownFrame = source.presentedFrame(at: pointer.time)
                else { return nil }
                token = peer
                frame = ownFrame
            }
            let tile = liveTile(token, frame: frame, source: source, state: state, pointer: pointer)
            interactiveMove?.target = .tile(token, direction: tile.direction)
            zone = .tile(tile)
        case let .workspaceEdge(direction, frame):
            zone = .edge(direction, frame)
        case .splitBoundary:
            guard let band = hit.region else { return nil }
            zone = .region(band)
        }
        return DwindleLiveTarget(zone: zone, time: pointer.time)
    }

    func applyLiveMoveTarget(in proposal: DwindleLiveTarget) -> Bool {
        assertSanctionedMutation()
        guard let move = interactiveMove, let state = existingState(for: move.workspaceId) else { return false }
        defer { interactiveMoveClearTarget() }
        if proposal.retarget {
            guard let entry = liveMove?.entry ?? liveMove?.before else { return false }
            restoreLayoutSnapshot(entry, in: move.workspaceId, at: proposal.time)
        } else if case .tile = proposal.zone, liveMove?.place != .home || liveTabMoveToken != nil {
            liveMove?.entry = layoutSnapshot(in: move.workspaceId)
        }
        guard let place = applyLivePlacement(move, state: state) else { return false }
        acceptLiveMove(place, zone: proposal.zone, state: state)
        return true
    }

    private func applyLivePlacement(
        _ move: DwindleInteractiveMove, state: DwindleWorkspaceState
    ) -> DragLanding.Place? {
        let tab = liveTabMoveToken != nil
        if tab, case let .tile(token, side) = move.target,
           let target = state.leafByToken[token], let tile = target.tile
        {
            if state.leafByToken[move.token] === target {
                guard let side else { return .tab(token) }
                guard ungroupWindow(move.token, direction: side, in: move.workspaceId) else { return nil }
                return .beside(token, side)
            }
            if side == nil {
                guard joinLiveTab(
                    move.token, target: .init(token: token, index: tile.activeIndex + 1),
                    state: state, in: move.workspaceId
                ) else { return nil }
                return .tab(token)
            }
        }
        let place: DragLanding.Place
        switch move.target {
        case let .tile(token, direction):
            place = direction.map { .beside(token, $0) } ?? .swap(token)
        case let .workspaceEdge(direction, _):
            place = .side(direction)
        case let .splitBoundary(split, _):
            guard let between = splitLandingPlace(split, in: move.workspaceId) else { return nil }
            place = between
        case nil:
            return nil
        }
        if tab, state.leafByToken[move.token]?.tile?.isGrouped == true {
            guard ungroupWindow(move.token, direction: move.targetDirection ?? .right, in: move.workspaceId)
            else { return nil }
        }
        return applyInteractiveMoveTarget(move) == nil ? nil : place
    }

    func acceptLiveMove(_ place: DragLanding.Place, zone: DwindleLiveZone?, state: DwindleWorkspaceState) {
        liveMove?.accepted = zone
        let home = liveMove?.before?.matches(state.root, pulling: liveTabMoveToken) == true
        let resting = liveMove?.arrival ?? .home
        liveMove?.place = home ? resting : place
    }

    func liveMoveArrived(at place: DragLanding.Place) {
        liveMove?.arrival = place
        liveMove?.place = place
    }

    func endCarriedLiveMove(at time: TimeInterval) -> WorkspaceDescriptor.ID? {
        assertSanctionedMutation()
        guard let carried = interactiveMove, let frame = carried.floatingFrame,
              withLiveMoveSource({ _, state in state.pendingMovementFrameSeeds[carried.token] = frame }) != nil
        else { return liveMoveCancel(at: time) }
        return liveMoveEnd()
    }

    func liveMoveEnd(recordingHistory: Bool = true) -> WorkspaceDescriptor.ID? {
        assertSanctionedMutation()
        guard var move = liveMove.take() else { return nil }
        interactiveMoveCancel()
        let workspaceId = move.workspaceId
        if move.floatingFrame != nil {
            _ = activateWindow(move.token, in: workspaceId)
        }
        let before = move.before.take()
        if recordingHistory { recordLayoutChange(in: workspaceId, since: consume before) }
        return workspaceId
    }

    func liveMoveCancel(at time: TimeInterval) -> WorkspaceDescriptor.ID? {
        assertSanctionedMutation()
        guard var move = liveMove.take(), let before = move.before.take() else { return nil }
        interactiveMoveCancel()
        restoreLayoutSnapshot(before, in: move.workspaceId, at: time)
        return move.workspaceId
    }
}
