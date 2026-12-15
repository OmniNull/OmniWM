// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension NiriLayoutEngine {
    func centresFittingStrip(in workspaceId: WorkspaceDescriptor.ID) -> Bool {
        effectiveSettings(in: workspaceId).alwaysCenterSingleColumn
            && !isLiveColumnMoveActive(in: workspaceId)
    }

    func centresWholeStrip(_ columns: [NiriContainer], context: NiriInteractionContext) -> Bool {
        if columns.count == 1 { return effectiveSettings(in: context.workspaceId).alwaysCenterSingleColumn }
        return fittingStripStart(columns, context: context) != nil
    }

    func fittingStripStart(_ columns: [NiriContainer], context: NiriInteractionContext) -> CGFloat? {
        guard columns.count > 1, centresFittingStrip(in: context.workspaceId) else { return nil }
        return ViewportState.centredStripStart(
            of: columns, context: context, scale: displayScale(in: context.workspaceId)
        )
    }

    func fittingStripDrift(_ strip: [LiveColumnMove.StripColumn], context: NiriInteractionContext) -> CGFloat? {
        guard centresFittingStrip(in: context.workspaceId),
              let first = strip.first,
              let last = strip.last
        else { return nil }
        guard let offset = ViewportState.centredStripOffset(
            stripSpan: last.maxX - first.minX,
            viewSpan: context.primarySpan,
            gap: context.gaps,
            scale: displayScale(in: context.workspaceId)
        ) else { return nil }
        return first.minX - (context.primaryOrigin - offset)
    }
}
