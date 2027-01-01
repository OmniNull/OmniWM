// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct WithheldDisplays {
    private(set) var connected: [Monitor] = []
    private(set) var unmanaged: [Monitor] = []
    private(set) var unmanagedBounds: [ExternalDisplayBounds] = []
    var claimed: [ExternalDisplayBounds] = []

    var bounds: [ExternalDisplayBounds] {
        claimed + unmanagedBounds
    }

    mutating func update(connected monitors: [Monitor], managed: [Monitor]) {
        let managedIds = Set(managed.map(\.id))
        connected = monitors
        unmanaged = monitors.filter { !managedIds.contains($0.id) }
        unmanagedBounds = unmanaged.map {
            ExternalDisplayBounds(appKit: $0.frame, windowServer: ScreenCoordinateSpace.toWindowServer(rect: $0.frame))
        }
    }
}

struct UnmanagedDisplayBounds: ~Copyable {
    var bounds: [ExternalDisplayBounds] = []

    @inline(__always)
    borrowing func contains(_ frame: CGRect?, fallbackAppKitFrame: CGRect?) -> Bool {
        !bounds.isEmpty && bounds.containsWindow(
            WindowAdmissionGeometryEvidence.usableFrame(frame), fallbackAppKitFrame: fallbackAppKitFrame
        )
    }
}
