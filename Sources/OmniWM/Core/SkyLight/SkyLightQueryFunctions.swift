// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

struct SkyLightQueryFunctions {
    typealias GetOnScreenWindowListFunc = @convention(c) (
        Int32, Int32, Int32, UnsafeMutablePointer<CGWindowID>, UnsafeMutablePointer<Int32>
    ) -> CGError
    typealias WindowQueryWindowsFunc = @convention(c) (Int32, CFArray, UInt) -> Unmanaged<CFTypeRef>?
    typealias WindowQueryResultCopyWindowsFunc = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias WindowIteratorGetCountFunc = @convention(c) (CFTypeRef) -> Int32
    typealias WindowIteratorAdvanceFunc = @convention(c) (CFTypeRef) -> Bool
    typealias WindowIteratorGetCornerRadiiFunc = @convention(c) (
        CFTypeRef,
        CFIndex
    ) -> Unmanaged<CFArray>?
    typealias WindowIteratorGetBoundsFunc = @convention(c) (CFTypeRef) -> CGRect
    typealias WindowIteratorGetWindowIDFunc = @convention(c) (CFTypeRef) -> UInt32
    typealias WindowIteratorGetPIDFunc = @convention(c) (CFTypeRef) -> Int32
    typealias WindowIteratorGetLevelFunc = @convention(c) (CFTypeRef) -> Int32
    typealias WindowIteratorGetTagsFunc = @convention(c) (CFTypeRef) -> UInt64
    typealias WindowIteratorGetAttributesFunc = @convention(c) (CFTypeRef) -> UInt32
    typealias WindowIteratorGetParentIDFunc = @convention(c) (CFTypeRef) -> UInt32

    struct OnScreen {
        typealias QueryCreateFunc = @convention(c) (CFDictionary) -> Unmanaged<CFTypeRef>?
        typealias QueryRunFunc = @convention(c) (Int32, CFTypeRef, UInt) -> Unmanaged<CFTypeRef>?

        private static let shownSpaces = 5
        private static let includingWindowsOnAllSpaces = 2

        let queryRun: QueryRunFunc
        let iteratorGetScreenRect: WindowIteratorGetBoundsFunc

        init?(resolver: inout SkyLightSymbolResolver) {
            guard let queryRun = resolver.resolveOptional("SLSWindowQueryRun", as: QueryRunFunc.self),
                  let iteratorGetScreenRect = resolver.resolveOptional(
                      "SLSWindowIteratorGetScreenRect", as: WindowIteratorGetBoundsFunc.self
                  )
            else { return nil }
            self.queryRun = queryRun
            self.iteratorGetScreenRect = iteratorGetScreenRect
        }

        static func makeRequest() -> CFTypeRef? {
            var resolver = SkyLightSymbolResolver()
            guard let queryCreate = resolver.resolveOptional("SLSWindowQueryCreate", as: QueryCreateFunc.self),
                  let spacesKey = resolver.resolveOptional(
                      "SLSWindowQueryKeySpaceListOptions", as: UnsafePointer<CFString>.self
                  ),
                  let windowsKey = resolver.resolveOptional(
                      "SLSWindowQueryKeyWorkspaceWindowListOptions", as: UnsafePointer<CFString>.self
                  )
            else { return nil }
            let options = [spacesKey.pointee: shownSpaces, windowsKey.pointee: includingWindowsOnAllSpaces]
            return queryCreate(options as CFDictionary)?.takeRetainedValue()
        }
    }

    let onScreen: OnScreen?
    let getOnScreenWindowList: GetOnScreenWindowListFunc?
    let windowQueryWindows: WindowQueryWindowsFunc
    let windowQueryResultCopyWindows: WindowQueryResultCopyWindowsFunc
    let windowIteratorGetCount: WindowIteratorGetCountFunc
    let windowIteratorAdvance: WindowIteratorAdvanceFunc
    let windowIteratorGetCornerRadii: WindowIteratorGetCornerRadiiFunc
    let windowIteratorGetResolvedCornerRadii: WindowIteratorGetCornerRadiiFunc?
    let windowIteratorGetBounds: WindowIteratorGetBoundsFunc
    let windowIteratorGetFrameBounds: WindowIteratorGetBoundsFunc
    let windowIteratorGetWindowID: WindowIteratorGetWindowIDFunc
    let windowIteratorGetPID: WindowIteratorGetPIDFunc
    let windowIteratorGetLevel: WindowIteratorGetLevelFunc
    let windowIteratorGetTags: WindowIteratorGetTagsFunc
    let windowIteratorGetAttributes: WindowIteratorGetAttributesFunc
    let windowIteratorGetParentID: WindowIteratorGetParentIDFunc

    init(resolver: inout SkyLightSymbolResolver) {
        onScreen = OnScreen(resolver: &resolver)
        getOnScreenWindowList = resolver.resolveOptional(
            "SLSGetOnScreenWindowList", as: GetOnScreenWindowListFunc.self
        )
        windowQueryWindows = resolver.resolve("SLSWindowQueryWindows", as: WindowQueryWindowsFunc.self)
        windowQueryResultCopyWindows = resolver.resolve(
            "SLSWindowQueryResultCopyWindows",
            as: WindowQueryResultCopyWindowsFunc.self
        )
        windowIteratorGetCount = resolver.resolve("SLSWindowIteratorGetCount", as: WindowIteratorGetCountFunc.self)
        windowIteratorAdvance = resolver.resolve("SLSWindowIteratorAdvance", as: WindowIteratorAdvanceFunc.self)
        windowIteratorGetCornerRadii = resolver.resolve(
            "SLSWindowIteratorGetCornerRadii",
            as: WindowIteratorGetCornerRadiiFunc.self
        )
        windowIteratorGetResolvedCornerRadii = resolver.resolveOptional(
            "SLSWindowIteratorGetResolvedCornerRadii",
            as: WindowIteratorGetCornerRadiiFunc.self
        )
        windowIteratorGetBounds = resolver.resolve("SLSWindowIteratorGetBounds", as: WindowIteratorGetBoundsFunc.self)
        windowIteratorGetFrameBounds = resolver.resolve(
            "SLSWindowIteratorGetFrameBounds", as: WindowIteratorGetBoundsFunc.self
        )
        windowIteratorGetWindowID = resolver.resolve(
            "SLSWindowIteratorGetWindowID",
            as: WindowIteratorGetWindowIDFunc.self
        )
        windowIteratorGetPID = resolver.resolve("SLSWindowIteratorGetPID", as: WindowIteratorGetPIDFunc.self)
        windowIteratorGetLevel = resolver.resolve("SLSWindowIteratorGetLevel", as: WindowIteratorGetLevelFunc.self)
        windowIteratorGetTags = resolver.resolve("SLSWindowIteratorGetTags", as: WindowIteratorGetTagsFunc.self)
        windowIteratorGetAttributes = resolver.resolve(
            "SLSWindowIteratorGetAttributes",
            as: WindowIteratorGetAttributesFunc.self
        )
        windowIteratorGetParentID = resolver.resolve(
            "SLSWindowIteratorGetParentID",
            as: WindowIteratorGetParentIDFunc.self
        )
    }
}
