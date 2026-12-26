// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMLayerCorners

actor SkyLightSwipeCapture {
    static let parkedWindowReveal: CGFloat = 1

    private nonisolated let queue = DispatchSerialQueue(label: "app.omniwm.swipe-capture", qos: .userInitiated)
    private let connection: SkyLight.WindowInfoConnection
    private let queries: SkyLightQueryFunctions
    private let capture: SkyLightSurfaceFunctions.CaptureWindowListInRectFunc
    private var numbers: [NSNumber] = []
    private var included: Set<UInt32> = []
    private var reusableIDs: [UInt32] = []

    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    init(
        connection: SkyLight.WindowInfoConnection, queries: SkyLightQueryFunctions,
        capture: @escaping SkyLightSurfaceFunctions.CaptureWindowListInRectFunc
    ) {
        self.connection = connection
        self.queries = queries
        self.capture = capture
    }

    func windows(in rect: CGRect) -> [UInt32] {
        guard !Task.isCancelled, let windows = omniwm_copy_on_screen_window_ids() else { return [] }
        let count = CFArrayGetCount(windows)
        numbers.removeAll(keepingCapacity: true)
        numbers.reserveCapacity(count)
        for index in 0 ..< count {
            let raw = UInt(bitPattern: CFArrayGetValueAtIndex(windows, index))
            if let window = UInt32(exactly: raw), window != 0 { numbers.append(NSNumber(value: window)) }
        }
        guard !numbers.isEmpty else { return [] }
        return connection.performNow { cid in
            guard let query = queries.windowQueryWindows(cid, numbers as CFArray, 0)?.takeRetainedValue(),
                  let iterator = queries.windowQueryResultCopyWindows(query)?.takeRetainedValue()
            else { return nil }
            let icons = CGWindowLevelForKey(.desktopIconWindow)
            let page = rect.insetBy(dx: Self.parkedWindowReveal, dy: Self.parkedWindowReveal)
            included.removeAll(keepingCapacity: true)
            while queries.windowIteratorAdvance(iterator) {
                if queries.windowIteratorGetLevel(iterator) != icons,
                   queries.windowIteratorGetBounds(iterator).intersects(page)
                {
                    included.insert(queries.windowIteratorGetWindowID(iterator))
                }
            }
            var ordered: [UInt32] = []
            swap(&ordered, &reusableIDs)
            ordered.removeAll(keepingCapacity: true)
            ordered.reserveCapacity(included.count)
            for index in 0 ..< count {
                let raw = UInt(bitPattern: CFArrayGetValueAtIndex(windows, index))
                if let window = UInt32(exactly: raw), let id = included.remove(window) { ordered.append(id) }
            }
            return ordered
        } ?? []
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
