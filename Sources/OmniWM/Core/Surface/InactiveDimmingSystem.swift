// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin

struct InactiveDimmingSystem {
    typealias SetWindowListBrightness = SkyLightSurfaceFunctions.SetWindowListBrightnessFunc
    typealias MainConnection = SkyLightConnectionFunctions.MainConnectionIDFunc
    typealias ProcessStart = @convention(c) (pid_t) -> UInt64

    static let unknownProcessStart: UInt64 = 0

    var setWindowListBrightness: SetWindowListBrightness?
    var mainConnection: MainConnection
    var windowOwners: @MainActor (Set<UInt32>) -> [UInt32: pid_t]?
    var processStart: ProcessStart = liveProcessStart

    @MainActor static var live: InactiveDimmingSystem {
        InactiveDimmingSystem(
            setWindowListBrightness: SkyLight.shared.surfaces.setWindowListBrightness,
            mainConnection: SkyLight.shared.connections.mainConnectionID,
            windowOwners: { SkyLight.shared.queryWindowInfo(windowIds: $0)?.mapValues(\.pid) }
        )
    }
}

private func liveProcessStart(_ pid: pid_t) -> UInt64 {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
        return InactiveDimmingSystem.unknownProcessStart
    }
    return info.pbi_start_tvsec &* UInt64(USEC_PER_SEC) &+ info.pbi_start_tvusec
}
