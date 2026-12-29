// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct SkyLightWindowIdentity: Sendable {
    private let queryWindows: SkyLightQueryFunctions.WindowQueryWindowsFunc
    private let copyWindows: SkyLightQueryFunctions.WindowQueryResultCopyWindowsFunc
    private let advance: SkyLightQueryFunctions.WindowIteratorAdvanceFunc
    private let windowId: SkyLightQueryFunctions.WindowIteratorGetWindowIDFunc
    private let pid: SkyLightQueryFunctions.WindowIteratorGetPIDFunc
    private let bounds: SkyLightQueryFunctions.WindowIteratorGetBoundsFunc
    private let frameBounds: SkyLightQueryFunctions.WindowIteratorGetBoundsFunc

    init(_ queries: SkyLightQueryFunctions) {
        queryWindows = queries.windowQueryWindows
        copyWindows = queries.windowQueryResultCopyWindows
        advance = queries.windowIteratorAdvance
        windowId = queries.windowIteratorGetWindowID
        pid = queries.windowIteratorGetPID
        bounds = queries.windowIteratorGetBounds
        frameBounds = queries.windowIteratorGetFrameBounds
    }

    @Sendable func matches(_ token: WindowToken, windowId wid: UInt32, connectionId: Int32) -> Bool {
        read(token, listed: [NSNumber(value: wid)], windowId: wid, connectionId: connectionId) { _ in true } ?? false
    }

    @Sendable func outline(of token: WindowToken, windowId wid: UInt32) -> @Sendable (Int32) -> WindowOutline? {
        let listed = [NSNumber(value: wid)]
        return { connectionId in
            read(token, listed: listed, windowId: wid, connectionId: connectionId) { row in
                let window = bounds(row)
                return WindowOutline(
                    size: window.size, margins: WindowShadowMargins(around: window, within: frameBounds(row))
                )
            }
        }
    }

    private func read<Value>(
        _ token: WindowToken, listed: [NSNumber], windowId wid: UInt32, connectionId: Int32,
        _ value: (CFTypeRef) -> Value
    ) -> Value? {
        guard let query = queryWindows(connectionId, listed as CFArray, 0)?.takeRetainedValue(),
              let iterator = copyWindows(query)?.takeRetainedValue(),
              advance(iterator), windowId(iterator) == wid, pid(iterator) == token.pid
        else { return nil }
        return value(iterator)
    }
}
