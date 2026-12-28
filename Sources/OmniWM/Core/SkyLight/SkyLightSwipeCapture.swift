// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

actor SkyLightSwipeCapture {
    static let parkedWindowReveal: CGFloat = 1

    private nonisolated let queue = DispatchSerialQueue(label: "app.omniwm.swipe-capture", qos: .userInitiated)
    private let connection: SkyLight.WindowInfoConnection
    private let capture: SkyLightSurfaceFunctions.CaptureWindowListInRectFunc
    private var reusableIDs: [UInt32] = []

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(
        connection: SkyLight.WindowInfoConnection,
        capture: @escaping SkyLightSurfaceFunctions.CaptureWindowListInRectFunc
    ) {
        self.connection = connection
        self.capture = capture
    }

    func windows(in rect: CGRect) -> [UInt32] {
        guard !Task.isCancelled else { return [] }
        let icons = CGWindowLevelForKey(.desktopIconWindow)
        let page = rect.insetBy(dx: Self.parkedWindowReveal, dy: Self.parkedWindowReveal)
        var windows: [UInt32] = []
        swap(&windows, &reusableIDs)
        windows.removeAll(keepingCapacity: true)
        let complete = SkyLight.visitOnScreenWindows(on: connection) { window in
            if window.level != icons, window.bounds.intersects(page) { windows.append(window.id) }
            return true
        }
        return complete ? windows : []
    }

    func image(in rect: CGRect, scale: CGFloat, windows: consuming [UInt32]) -> CGImage? {
        defer { reusableIDs = windows }
        guard !Task.isCancelled, !windows.isEmpty else { return nil }
        let nominalResolution: UInt32 = 1 << 9
        let options = SkyLightSurfaceFunctions.fullBackingCaptureOptions | (scale == 1 ? nominalResolution : 0)
        return connection.performNow { cid in
            windows.withUnsafeMutableBufferPointer { ids in
                guard let base = ids.baseAddress,
                      let result = capture(cid, base, UInt32(ids.count), options, rect)?.takeRetainedValue()
                else { return nil }
                return SkyLight.firstCapturedImage(in: result)
            }
        }
    }
}
