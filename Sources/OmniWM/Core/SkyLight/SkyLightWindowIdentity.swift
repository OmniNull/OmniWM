// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct SkyLightWindowIdentity: Sendable {
    private let queryWindows: SkyLightQueryFunctions.WindowQueryWindowsFunc
    private let copyWindows: SkyLightQueryFunctions.WindowQueryResultCopyWindowsFunc
    private let advance: SkyLightQueryFunctions.WindowIteratorAdvanceFunc
    private let windowId: SkyLightQueryFunctions.WindowIteratorGetWindowIDFunc
    private let pid: SkyLightQueryFunctions.WindowIteratorGetPIDFunc

    init(_ queries: SkyLightQueryFunctions) {
        queryWindows = queries.windowQueryWindows
        copyWindows = queries.windowQueryResultCopyWindows
        advance = queries.windowIteratorAdvance
        windowId = queries.windowIteratorGetWindowID
        pid = queries.windowIteratorGetPID
    }

    @Sendable func matches(_ token: WindowToken, windowId wid: UInt32, connectionId: Int32) -> Bool {
        guard let query = queryWindows(connectionId, [NSNumber(value: wid)] as CFArray, 0)?.takeRetainedValue(),
              let iterator = copyWindows(query)?.takeRetainedValue()
        else { return false }
        return advance(iterator) && windowId(iterator) == wid && pid(iterator) == token.pid
    }
}
