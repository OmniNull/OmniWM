// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension NiriLayoutEngine {
    @discardableResult
    func recoverSettledCoverage(
        context: NiriInteractionContext,
        state: inout ViewportState,
        readySharedEdgeTokens: borrowing Set<WindowToken>? = nil
    ) -> Bool {
        assertSanctionedMutation()
        guard interactiveResize == nil, interactiveMove == nil else { return false }
        let settings = effectiveSettings(in: context.workspaceId)
        guard settings.centerFocusedColumn != .always else { return false }

        guard singleWindowLayoutContext(
                  in: context.workspaceId,
                  excluding: projectionExclusions(in: context.workspaceId)
              ) == nil,
              let sourceMonitor = monitorForWorkspace(context.workspaceId)
        else {
            return false
        }

        return withProjectedViewport(state: &state, context: context) { containers, projectedState in
            guard !centresWholeStrip(containers, context: context),
                  containers.count > 1,
                  containers.allSatisfy({ $0.effectiveSizingMode == .normal }),
                  let selectedNodeId = projectedState.selectedNodeId,
                  let selectedNode = findNode(by: selectedNodeId, in: context.workspaceId) as? NiriWindow,
                  !isExcludedFromProjection(selectedNode.token, in: context.workspaceId),
                  let selectedContainer = findColumn(containing: selectedNode, in: context.workspaceId),
                  selectedContainer.effectiveSizingMode == .normal,
                  let selectedIndex = containers.firstIndex(where: { $0 === selectedContainer }),
                  let spans = settledCoverageSpans(in: containers, orientation: context.orientation)
            else {
                return false
            }

            let activeIndex = projectedState.activeColumnIndex.clamped(to: 0 ... containers.count - 1)
            let offset = settledCoverageOffset(
                for: .init(
                    containerSpans: spans,
                    selectedIndex: selectedIndex,
                    activeIndex: activeIndex,
                    semanticOffset: projectedState.viewOffset,
                    gap: context.gaps,
                    workingFrame: context.workingFrame,
                    sourceMonitor: HiddenPlacementMonitorContext(sourceMonitor),
                    monitors: monitors.values.map(HiddenPlacementMonitorContext.init),
                    orientation: context.orientation,
                    scale: sourceMonitor.scale,
                    edgePicturesAvailable: edgePicturesAvailable,
                    readySharedEdgeColumns: readySharedEdgeColumns(
                        in: containers, context: context, tokens: readySharedEdgeTokens
                    )
                )
            )
            guard abs(offset - projectedState.viewOffset) > 0.0001 else { return false }

            projectedState.animateToOffset(offset, motion: context.motion, scale: sourceMonitor.scale)
            return true
        } ?? false
    }

    private func readySharedEdgeColumns(
        in containers: [NiriContainer], context: NiriInteractionContext, tokens: Set<WindowToken>?
    ) -> Set<Int> {
        guard context.orientation == .horizontal, edgePicturesAvailable,
              let ready = tokens, !ready.isEmpty else { return [] }
        var columns: Set<Int> = []
        for (index, column) in containers.enumerated() {
            if column.isTabbed {
                if let tab = projectedActiveWindow(in: column, workspaceId: context.workspaceId),
                   ready.contains(tab.token) { columns.insert(index) }
            } else {
                let windows = projectedWindows(in: column, workspaceId: context.workspaceId)
                if !windows.isEmpty, windows.allSatisfy({ ready.contains($0.token) }) {
                    columns.insert(index)
                }
            }
        }
        return columns
    }

    private func settledCoverageSpans(
        in containers: [NiriContainer],
        orientation: Monitor.Orientation
    ) -> [CGFloat]? {
        var spans: [CGFloat] = []
        spans.reserveCapacity(containers.count)
        for container in containers {
            let span: CGFloat = switch orientation {
            case .horizontal: container.settledWidth
            case .vertical: container.settledHeight
            }
            guard span > 0 else { return nil }
            spans.append(span)
        }
        return spans
    }
}
