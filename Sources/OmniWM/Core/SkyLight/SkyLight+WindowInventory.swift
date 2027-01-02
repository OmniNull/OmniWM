// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMLayerCorners

extension SkyLight {
    private struct WindowBoundsQuery: Sendable {
        let windowIds: [UInt32]
        let windowQueryWindows: SkyLightQueryFunctions.WindowQueryWindowsFunc
        let windowQueryResultCopyWindows: SkyLightQueryFunctions.WindowQueryResultCopyWindowsFunc
        let windowIteratorAdvance: SkyLightQueryFunctions.WindowIteratorAdvanceFunc
        let windowIteratorGetWindowID: SkyLightQueryFunctions.WindowIteratorGetWindowIDFunc
        let windowIteratorGetBounds: SkyLightQueryFunctions.WindowIteratorGetBoundsFunc

        nonisolated func read(connectionId cid: Int32) -> [UInt32: CGRect]? {
            guard cid != 0 else { return nil }
            let windowNumbers = windowIds.map { NSNumber(value: $0) } as CFArray
            guard let query = windowQueryWindows(cid, windowNumbers, 0)?.takeRetainedValue(),
                  let iterator = windowQueryResultCopyWindows(query)?.takeRetainedValue()
            else { return nil }
            var bounds: [UInt32: CGRect] = [:]
            bounds.reserveCapacity(windowIds.count)
            while windowIteratorAdvance(iterator) {
                bounds[windowIteratorGetWindowID(iterator)] = windowIteratorGetBounds(iterator)
            }
            return bounds
        }
    }

    func queryWindowBounds(_ windowId: UInt32) -> CGRect? {
        queryWindowBounds([windowId])[windowId]
    }

    func queryWindowBounds(_ windowIds: [UInt32]) -> [UInt32: CGRect] {
        let query = WindowBoundsQuery(
            windowIds: windowIds,
            windowQueryWindows: queries.windowQueryWindows,
            windowQueryResultCopyWindows: queries.windowQueryResultCopyWindows,
            windowIteratorAdvance: queries.windowIteratorAdvance,
            windowIteratorGetWindowID: queries.windowIteratorGetWindowID,
            windowIteratorGetBounds: queries.windowIteratorGetBounds
        )
        return immediateQueryConnection()?.performNow { query.read(connectionId: $0) }
            ?? query.read(connectionId: getMainConnectionID())
            ?? [:]
    }

    private struct WindowInfoQuery: Sendable {
        let windowIds: Set<UInt32>
        let windowQueryWindows: SkyLightQueryFunctions.WindowQueryWindowsFunc
        let windowQueryResultCopyWindows: SkyLightQueryFunctions.WindowQueryResultCopyWindowsFunc
        let windowIteratorAdvance: SkyLightQueryFunctions.WindowIteratorAdvanceFunc
        let windowIteratorGetWindowID: SkyLightQueryFunctions.WindowIteratorGetWindowIDFunc
        let windowIteratorGetPID: SkyLightQueryFunctions.WindowIteratorGetPIDFunc
        let windowIteratorGetLevel: SkyLightQueryFunctions.WindowIteratorGetLevelFunc
        let windowIteratorGetBounds: SkyLightQueryFunctions.WindowIteratorGetBoundsFunc
        let windowIteratorGetTags: SkyLightQueryFunctions.WindowIteratorGetTagsFunc
        let windowIteratorGetAttributes: SkyLightQueryFunctions.WindowIteratorGetAttributesFunc
        let windowIteratorGetParentID: SkyLightQueryFunctions.WindowIteratorGetParentIDFunc
        let includeOrderedIn: Bool

        nonisolated func read(connectionId cid: Int32) -> [UInt32: WindowServerInfo]? {
            guard !windowIds.isEmpty else { return [:] }
            guard cid != 0 else { return nil }

            let windowNumbers = windowIds.map { NSNumber(value: $0) } as CFArray
            guard let query = windowQueryWindows(cid, windowNumbers, 0)?.takeRetainedValue()
            else { return nil }
            guard let iterator = windowQueryResultCopyWindows(query)?.takeRetainedValue() else { return nil }

            var windowInfoById: [UInt32: WindowServerInfo] = [:]
            windowInfoById.reserveCapacity(windowIds.count)
            while windowIteratorAdvance(iterator) {
                let windowId = windowIteratorGetWindowID(iterator)
                guard windowIds.contains(windowId) else { continue }
                let attributes = windowIteratorGetAttributes(iterator)
                windowInfoById[windowId] = WindowServerInfo(
                    id: windowId,
                    pid: windowIteratorGetPID(iterator),
                    level: windowIteratorGetLevel(iterator),
                    frame: windowIteratorGetBounds(iterator),
                    tags: windowIteratorGetTags(iterator),
                    attributes: attributes,
                    parentId: windowIteratorGetParentID(iterator),
                    isOrderedIn: includeOrderedIn ? WindowServerInfo.hasVisibleAttribute(attributes) : nil
                )
            }
            return windowInfoById
        }
    }

    private func windowInfoQuery(_ windowIds: Set<UInt32>, includeOrderedIn: Bool = false) -> WindowInfoQuery {
        WindowInfoQuery(
            windowIds: windowIds,
            windowQueryWindows: queries.windowQueryWindows,
            windowQueryResultCopyWindows: queries.windowQueryResultCopyWindows,
            windowIteratorAdvance: queries.windowIteratorAdvance,
            windowIteratorGetWindowID: queries.windowIteratorGetWindowID,
            windowIteratorGetPID: queries.windowIteratorGetPID,
            windowIteratorGetLevel: queries.windowIteratorGetLevel,
            windowIteratorGetBounds: queries.windowIteratorGetBounds,
            windowIteratorGetTags: queries.windowIteratorGetTags,
            windowIteratorGetAttributes: queries.windowIteratorGetAttributes,
            windowIteratorGetParentID: queries.windowIteratorGetParentID,
            includeOrderedIn: includeOrderedIn
        )
    }

    func queryWindowInfo(windowIds: Set<UInt32>) -> [UInt32: WindowServerInfo]? {
        guard !windowIds.isEmpty else { return [:] }
        return MainThreadAXSpanTrace.measure(.windowServerBatchQuery, count: windowIds.count) {
            windowInfoQuery(windowIds).read(connectionId: getMainConnectionID())
        } succeeded: { $0 != nil }
    }

    func visitWindowsAbove(_ windowId: Int, _ visit: @MainActor (Int) -> Bool) -> Bool {
        func scan(_ count: Int, idAt: (Int) -> Int) -> Bool {
            for index in 0 ..< count {
                let id = idAt(index)
                if id == windowId { return true }
                if !visit(id) { return false }
            }
            return false
        }

        if let read = queries.getOnScreenWindowList {
            let connection = getMainConnectionID()
            let stackCapacity = 256
            let found = withUnsafeTemporaryAllocation(of: CGWindowID.self, capacity: stackCapacity) { ids -> Bool? in
                var count: Int32 = 0
                guard connection != 0, let base = ids.baseAddress,
                      read(connection, 0, Int32(ids.count), base, &count) == .success,
                      count > 0, count < ids.count
                else { return nil }
                return scan(Int(count)) { Int(ids[$0]) }
            }
            if let found { return found }
        }
        guard let windows = omniwm_copy_on_screen_window_ids() else { return false }
        return scan(CFArrayGetCount(windows)) { Int(bitPattern: CFArrayGetValueAtIndex(windows, $0)) }
    }

    func visitWindowsFrontToBack(_ visit: (WindowToken) -> Bool) {
        _ = Self.visitOnScreenWindows(on: immediateQueryConnection()) {
            visit(WindowToken(pid: $0.pid, windowId: Int($0.id)))
        }
    }

    func onScreenWindowRanksFrontToBack() -> [UInt32: Int] {
        var ranks = [UInt32: Int](minimumCapacity: 32)
        _ = Self.visitOnScreenWindows(on: immediateQueryConnection()) { window in
            if ranks[window.id] == nil { ranks[window.id] = ranks.count }
            return true
        }
        return ranks
    }

    func normalWindowsDeferred(in rect: CGRect) async throws -> [OnScreenWindow]? {
        let area = rect.insetBy(
            dx: SkyLightSwipeCapture.parkedWindowReveal,
            dy: SkyLightSwipeCapture.parkedWindowReveal
        )
        return try await captureConnection()?.onScreenWindows { window in
            window.level == CGWindowLevelForKey(.normalWindow) && window.frame.intersects(area)
        }
    }

    func isWindowOnScreen(_ windowId: Int) -> Bool {
        guard let id = CGWindowID(exactly: windowId) else { return false }
        return MainThreadAXSpanTrace.measure(.windowServerQuery, windowId: windowId, count: 1) {
            let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[CFString: Any]]
            return windows?.first?[kCGWindowIsOnscreen] as? Bool == true
        } succeeded: { _ in true }
    }

    func hasOverlappingWindowsAbove(
        _ windowId: UInt32,
        among candidates: Set<UInt32>,
        landingFrame: CGRect? = nil
    ) -> Bool? {
        MainThreadAXSpanTrace.measure(.focusCoverageQuery, windowId: Int(windowId), count: candidates.count) {
            let connection = immediateQueryConnection()
            return Self.hasOverlappingWindowsAbove(windowId, among: candidates, landingFrame: landingFrame) {
                Self.visitOnScreenWindows(on: connection, $0)
            }
        } succeeded: { $0 != nil }
    }

    static func hasOverlappingWindowsAbove(
        _ windowId: UInt32,
        among candidates: Set<UInt32>,
        landingFrame: CGRect? = nil,
        visiting visitWindows: ((OnScreenWindow) -> Bool) -> Bool
    ) -> Bool? {
        withTemporaryAllocation(of: CGRect.self, capacity: candidates.count) { above in
            var target: CGRect?
            let complete = visitWindows { window in
                if window.id == windowId {
                    target = window.frame
                } else if candidates.contains(window.id), !above.isFull {
                    above.append(window.frame)
                }
                return target == nil
            }
            guard complete, let target else { return nil }
            for index in above.span.indices {
                let frame = above.span[index]
                if overlapsForFocusRaise(target, frame) ||
                    (landingFrame.map { overlapsForFocusRaise($0, frame) } ?? false)
                {
                    return true
                }
            }
            return false
        }
    }

    private static func overlapsForFocusRaise(_ target: CGRect, _ candidate: CGRect) -> Bool {
        let overlap = target.intersection(candidate)
        return !overlap.isNull && overlap.width > 4 && overlap.height > 4
    }

    func queryAfterSubmittedWindowOperations(
        windowIds: Set<UInt32>
    ) async throws -> [UInt32: WindowServerInfo]? {
        try Task.checkCancellation()
        guard !isTransactionScopeActive, let connection = windowInfoConnection() else { return nil }
        let main = getMainConnectionID()
        guard main != 0 else { return nil }
        let create = transactions.transactionCreate
        let commit = transactions.transactionCommit
        let query = windowInfoQuery(windowIds)
        return try await connection.perform { independent in
            guard let marker = create(main)?.takeRetainedValue() else { return nil }
            let synchronous: Int32 = 1
            commit(marker, synchronous)
            return query.read(connectionId: independent)
        }
    }

    func queryWindowInfoDeferred(
        windowIds: Set<UInt32>,
        includeOrderedIn: Bool = false
    ) async throws -> [UInt32: WindowServerInfo]? {
        try Task.checkCancellation()
        guard !windowIds.isEmpty else { return [:] }
        guard let connection = windowInfoConnection() else { return nil }
        let query = windowInfoQuery(windowIds, includeOrderedIn: includeOrderedIn)
        return try await connection.perform { query.read(connectionId: $0) }
    }

    func queryWindowInfoOffMainConnection(_ windowId: UInt32) -> WindowServerInfo? {
        let query = windowInfoQuery([windowId])
        let infos = MainThreadAXSpanTrace.measure(.windowServerQuery, windowId: Int(windowId), count: 1) {
            immediateQueryConnection()?.performNow { query.read(connectionId: $0) }
        } succeeded: { $0 != nil }
        guard let infos else { return queryWindowInfo(windowId) }
        return infos[windowId]
    }

    func queryAllVisibleWindows() -> [WindowServerInfo] {
        let result = MainThreadAXSpanTrace.measure(.windowServerVisibleQuery) { () -> [WindowServerInfo]? in
            let cid = getMainConnectionID()
            guard cid != 0 else { return nil }

            let emptyArray = [] as CFArray
            guard let query = queries.windowQueryWindows(cid, emptyArray, 0)?.takeRetainedValue() else { return nil }
            guard let iterator = queries.windowQueryResultCopyWindows(query)?.takeRetainedValue() else { return nil }

            var results: [WindowServerInfo] = []

            while queries.windowIteratorAdvance(iterator) {
                let parentId = queries.windowIteratorGetParentID(iterator)
                guard parentId == 0 else { continue }

                let level = queries.windowIteratorGetLevel(iterator)
                guard level == 0 || level == 3 || level == 8 else { continue }

                let tags = queries.windowIteratorGetTags(iterator)
                let attributes = queries.windowIteratorGetAttributes(iterator)

                let hasVisibleAttribute = WindowServerInfo.hasVisibleAttribute(attributes)
                let hasTagBit54 = (tags & 0x0040_0000_0000_0000) != 0
                guard hasVisibleAttribute || hasTagBit54 else { continue }
                let hasDocumentTag = WindowServerInfo.hasDocumentTag(tags)
                let hasFloatingTag = WindowServerInfo.hasFloatingTag(tags)
                let hasModalTag = WindowServerInfo.hasModalTag(tags)
                guard hasDocumentTag || (hasFloatingTag && hasModalTag) else { continue }

                let wid = queries.windowIteratorGetWindowID(iterator)
                let pid = queries.windowIteratorGetPID(iterator)
                let bounds = queries.windowIteratorGetBounds(iterator)
                let info = WindowServerInfo(
                    id: wid,
                    pid: pid,
                    level: level,
                    frame: bounds,
                    tags: tags,
                    attributes: attributes,
                    parentId: parentId
                )

                results.append(info)
            }

            return results
        } succeeded: { $0 != nil }
        return result ?? []
    }

    func queryWindowInfo(_ windowId: UInt32) -> WindowServerInfo? {
        MainThreadAXSpanTrace.measure(.windowServerQuery, windowId: Int(windowId), count: 1) {
            let cid = getMainConnectionID()
            guard cid != 0 else { return nil }

            var widValue = Int32(windowId)
            let widNumber = CFNumberCreate(nil, .sInt32Type, &widValue)!
            let windowArray = [widNumber] as CFArray

            guard let query = queries.windowQueryWindows(cid, windowArray, 0)?.takeRetainedValue() else { return nil }
            guard let iterator = queries.windowQueryResultCopyWindows(query)?.takeRetainedValue() else { return nil }
            guard queries.windowIteratorAdvance(iterator) else { return nil }

            let wid = queries.windowIteratorGetWindowID(iterator)
            let pid = queries.windowIteratorGetPID(iterator)
            let level = queries.windowIteratorGetLevel(iterator)
            let bounds = queries.windowIteratorGetBounds(iterator)
            let tags = queries.windowIteratorGetTags(iterator)
            let attributes = queries.windowIteratorGetAttributes(iterator)
            let parentId = queries.windowIteratorGetParentID(iterator)

            return WindowServerInfo(
                id: wid,
                pid: pid,
                level: level,
                frame: bounds,
                tags: tags,
                attributes: attributes,
                parentId: parentId
            )
        } succeeded: { $0 != nil }
    }
}
