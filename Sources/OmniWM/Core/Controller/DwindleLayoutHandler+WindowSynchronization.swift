// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import QuartzCore

extension DwindleLayoutHandler {
    func prepareRelayoutTransition(
        snapshot: DwindleWorkspaceSnapshot,
        engine: DwindleLayoutEngine,
        now: TimeInterval
    ) -> DwindleFrameTransition {
        var previousTargetFrames = engine.currentFrames(in: snapshot.workspaceId)
        var oldFrames = engine.presentedFrames(in: snapshot.workspaceId, at: now)
        engine.consumePendingMovementFrameSeeds(
            in: snapshot.workspaceId,
            oldFrames: &oldFrames,
            previousTargetFrames: &previousTargetFrames
        )
        let windowTokens = snapshot.windows.map(\.token)
        restoreInitialDwindlePlacementsIfNeeded(
            windowTokens: windowTokens,
            engine: engine,
            workspaceId: snapshot.workspaceId
        )
        let removedTokens = engine.syncWindows(
            windowTokens,
            in: snapshot.workspaceId,
            focusedToken: snapshot.preferredFocusToken,
            bootstrapScreen: snapshot.monitor.workingFrame,
            bootstrapBorderSafeFillScreen: snapshot.monitor.borderSafeFillFrame,
            bootstrapFullscreenScreen: snapshot.monitor.fullscreenLayoutFrame
        )

        for window in snapshot.windows {
            engine.updateWindowConstraints(for: window.token, constraints: window.constraints)
        }

        let newFrames = engine.calculateLayout(
            for: snapshot.workspaceId,
            screen: snapshot.monitor.workingFrame,
            borderSafeFillScreen: snapshot.monitor.borderSafeFillFrame,
            fullscreenScreen: snapshot.monitor.fullscreenLayoutFrame
        )
        if !removedTokens.isEmpty {
            controller?.windowActionHandler.refreshOverviewProjection(
                affectedWorkspaceIds: [snapshot.workspaceId],
                selectedToken: engine.projectedActiveToken(in: snapshot.workspaceId)
            )
        }

        return DwindleFrameTransition(
            oldFrames: oldFrames,
            previousTargetFrames: previousTargetFrames,
            newFrames: newFrames
        )
    }

    private func restoreInitialDwindlePlacementsIfNeeded(
        windowTokens: [WindowToken],
        engine: DwindleLayoutEngine,
        workspaceId: WorkspaceDescriptor.ID
    ) {
        guard let manager = controller?.workspaceManager else { return }
        var placements: [WindowToken: PersistedDwindlePlacement] = [:]
        for token in windowTokens {
            guard let placement = manager.withEntry(token, { $0.restoreIntent?.dwindlePlacement }) ?? nil
            else { continue }
            placements[token] = placement
        }
        engine.restoreInitialPlacements(placements, matching: windowTokens, in: workspaceId) { token in
            manager.withEntry(token) { $0.restoreIntent?.isOffSavedDwindlePath == true } == true
        }
    }
}
