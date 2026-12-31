// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Synchronization

extension InputTapThread {
    nonisolated func swallowCoasting(_ event: CGEvent) {
        swallowedCoasting.wrappingAdd(1, ordering: .relaxed)
        guard TrackpadScrollTrace.shared.isActive || MouseTrace.shared.isActive else { return }
        let location = ScreenCoordinateSpace.toAppKit(point: event.location)
        let scroll = MouseEventHandler.scrollPayload(event, at: location, modifiersRawValue: event.flags.rawValue)
        TrackpadScrollTrace.record(.scroll(.init(
            payload: scroll.payload, metadata: scroll.traceMetadata, decision: .momentumTail, before: nil, after: nil
        )))
        MouseTrace.record("tap: scroll suppressed loc=\(TraceFormat.point(location))")
    }
}
