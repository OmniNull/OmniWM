// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

extension NiriLayoutEngine {
    func resolvePrimaryContainerSpans(in workspaceId: WorkspaceDescriptor.ID, geometry: NiriSizingGeometry) {
        resolvePrimaryContainerSpans(
            in: workspaceId, workingFrame: geometry.workingFrame, gaps: geometry.gaps, orientation: geometry.orientation
        )
    }

    func columnBeyondView(
        step: Int, columns: borrowing [NiriProjectedColumn], state: borrowing ViewportState,
        geometry: NiriSizingGeometry, in workspaceId: WorkspaceDescriptor.ID
    ) -> Int? {
        var index = projectedActiveColumnIndex(state: copy state, columns: copy columns, in: workspaceId)
        guard columns.indices.contains(index) else { return nil }
        let end = geometry.orientation == .horizontal ? geometry.workingFrame.width : geometry.workingFrame.height
        var start = -state.viewOffset
        while columns.indices.contains(index + step) {
            let passed = step > 0 ? index : index + step
            let span = projectedPrimarySpan(
                for: columns[passed], workingFrame: geometry.workingFrame, gap: geometry.gaps,
                orientation: geometry.orientation
            ) + geometry.gaps
            start += step > 0 ? span : -span
            index += step
            let width = projectedPrimarySpan(
                for: columns[index], workingFrame: geometry.workingFrame, gap: geometry.gaps,
                orientation: geometry.orientation
            )
            if start < -0.5 || start + width > end + 0.5 { return index }
        }
        return nil
    }
}
