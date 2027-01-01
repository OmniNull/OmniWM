// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension MouseEventHandler {
    func handleModifierCrossing(
        at location: CGPoint, released: Bool, from source: WorkspaceDescriptor.ID,
        to destination: Monitor, controller: borrowing WMController
    ) {
        let dwindle = state.moveLayout == .dwindle
        guard let token = dwindle ? controller.dwindleEngine?.liveMoveToken : liveDragSession?.carriedWindow?.token
        else {
            cancelActiveMouseInteraction()
            return
        }
        if released {
            if dwindle {
                _ = cancelCarriedDwindleMove(controller)
                clearMoveInteractionState()
                NSCursor.arrow.set()
            } else {
                cancelLiveColumnDrag(refresh: false)
            }
        } else if !dwindle, livePointer.location != nil {
            endLiveEdgeScroll()
            cancelLiveHoverCheck()
            cancelLiveDragFollowUp()
            livePointer.location = nil
        }
        followDragSign(to: location)
        let target = classifyCrossDisplayDrop(
            at: location, sourceToken: token, from: source, to: destination, controller: controller
        )
        if released {
            guard case let .crossDisplay(drop) = target, let plan = controller.crossDisplayDropPlan(for: drop),
                  controller.performCrossDisplayDrop(plan)
            else {
                if !dwindle, let engine = controller.niriEngine {
                    refreshLiveColumnLayout(in: source, engine: engine)
                } else {
                    restoreManagedMove(in: source)
                }
                return
            }
        } else if case let .crossDisplay(drop) = target {
            if state.crossingDrop != drop {
                state.crossingDrop = drop
                state.crossingLanding = controller.crossDisplayLanding(for: drop)
                    ?? .putBack(token, seenIn: drop.workspaceId)
            }
            showDragLanding(state.crossingLanding)
        } else {
            state.crossingDrop = nil
            state.crossingLanding = .putBack(
                token, seenIn: controller.workspaceManager.activeWorkspaceOrFirst(on: destination.id)?.id ?? source
            )
            showDragLanding(state.crossingLanding)
        }
    }

    func endCrossing() {
        guard state.crossingLanding != nil else { return }
        state.crossingDrop = nil
        state.crossingLanding = nil
    }
}
