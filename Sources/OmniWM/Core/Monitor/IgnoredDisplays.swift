// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct IgnoredDisplays {
    private(set) var connected: [Monitor] = []
    private(set) var bounds: [ExternalDisplayBounds] = []
    private(set) var placementContexts: [HiddenPlacementMonitorContext] = []
    private var ids: Set<Monitor.ID> = []
    var claimedPointerBounds: [ExternalDisplayBounds] = []
    var claimedParkingBounds: [ExternalDisplayBounds] = []

    static func select(
        in monitors: [Monitor], ranking: [OutputId], assignments: some Sequence<MonitorDescription>
    ) -> [Monitor] {
        var wanted = Set(ranking.compactMap { MonitorRanking.resolve($0, in: monitors)?.id })
        for case let .output(output) in assignments {
            if let monitor = output.resolveMonitor(in: monitors) { wanted.insert(monitor.id) }
        }
        return monitors.filter { $0.isVirtual && !$0.isMain && !wanted.contains($0.id) }
    }

    mutating func update(connected monitors: [Monitor], ignoring ignored: [Monitor]) {
        connected = monitors
        ids = Set(ignored.map(\.id))
        placementContexts = ignored.map {
            HiddenPlacementMonitorContext(
                id: $0.id, frame: $0.frame, visibleFrame: $0.visibleFrame, canHostParkedWindows: false
            )
        }
        bounds = ignored.map {
            ExternalDisplayBounds(appKit: $0.frame, windowServer: ScreenCoordinateSpace.toWindowServer(rect: $0.frame))
        }
    }

    func managed(_ monitors: [Monitor]) -> [Monitor] {
        ids.isEmpty ? monitors : monitors.filter { !ids.contains($0.id) }
    }
}

extension NiriLayoutEngine {
    var placementContexts: [HiddenPlacementMonitorContext] {
        var contexts = monitors.values.map(HiddenPlacementMonitorContext.init)
        if !withheldDisplays.isEmpty {
            contexts.append(contentsOf: withheldDisplays)
        }
        return contexts
    }
}
