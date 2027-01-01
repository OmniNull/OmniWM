// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension DwindleLayoutEngine {
    func appendWorkspaceTree(from source: WorkspaceDescriptor.ID, to target: WorkspaceDescriptor.ID) {
        assertSanctionedMutation()
        guard source != target, let origin = existingState(for: source), origin.tileCount > 0 else { return }
        let destination = ensureState(for: target)
        let beforeSource = layoutSnapshot(in: source)
        let beforeTarget = layoutSnapshot(in: target)
        let selected = selectedNode(in: source)?.windowToken
        seedMovementFramesFromPresentedLeaves(in: destination)
        _ = exitFullscreen(in: target)

        let root = destination.root
        if destination.tileCount == 0 {
            root.kind = origin.root.kind
            for child in origin.root.children { root.appendChild(child) }
        } else {
            let existing = DwindleNode(kind: root.kind)
            for child in root.children { existing.appendChild(child) }
            let incoming = DwindleNode(kind: origin.root.kind)
            for child in origin.root.children { incoming.appendChild(child) }
            root.kind = .split(orientation: Direction.right.dwindleOrientation, ratio: 1)
            root.replaceChildren(first: existing, second: incoming)
        }
        root.edgeExpansion = nil
        root.cachedContentFrame = nil
        destination.leafByToken.removeAll(keepingCapacity: true)
        destination.tileCount = 0
        indexLeaves(from: root, into: destination)
        destination.selectedNodeId = selected.flatMap { destination.leafByToken[$0]?.id }
            ?? root.descendToFirstLeaf().id

        origin.root.kind = .leaf(tile: nil)
        origin.root.edgeExpansion = nil
        origin.root.cachedContentFrame = nil
        origin.root.clearAnimations()
        origin.selectedNodeId = nil
        origin.preselection = nil
        origin.leafByToken.removeAll()
        origin.pendingMovementFrameSeeds.removeAll()
        origin.excludedTokens.removeAll()
        origin.tileCount = 0
        recordLayoutTransfer(
            from: source, to: target, sourceBefore: consume beforeSource, targetBefore: consume beforeTarget
        )
    }
}
