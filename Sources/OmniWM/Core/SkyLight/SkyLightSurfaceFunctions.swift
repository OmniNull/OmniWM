// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import IOSurface

struct SkyLightSurfaceFunctions {
    typealias NewWindowFunc = @convention(c) (
        Int32,
        Int32,
        Float,
        Float,
        CFTypeRef,
        UnsafeMutablePointer<UInt32>
    ) -> CGError
    typealias ReleaseWindowFunc = @convention(c) (Int32, UInt32) -> CGError
    typealias SetWindowShapeFunc = @convention(c) (Int32, UInt32, Float, Float, CFTypeRef) -> CGError
    typealias SetWindowResolutionFunc = @convention(c) (Int32, UInt32, Float) -> CGError
    typealias GetWindowResolutionFunc = @Sendable @convention(c) (
        Int32, UInt32, UnsafeMutablePointer<CGFloat>
    ) -> CGError
    typealias SetWindowOpacityFunc = @convention(c) (Int32, UInt32, Int32) -> CGError
    typealias SetWindowBackgroundBlurRadiusFunc = @convention(c) (Int32, UInt32, Int32) -> CGError
    typealias SetWindowTagsFunc = @convention(c) (Int32, UInt32, UnsafePointer<UInt64>, Int32) -> CGError
    typealias SetWindowPropertyFunc = @convention(c) (Int32, UInt32, CFString, CFTypeRef) -> CGError
    typealias CopyWindowPropertyFunc = @convention(c) (
        Int32,
        UInt32,
        CFString,
        UnsafeMutablePointer<CFTypeRef?>
    ) -> CGError
    typealias FlushWindowContentRegionFunc = @convention(c) (Int32, UInt32, CFTypeRef?) -> CGError
    typealias NewRegionWithRectFunc = @convention(c) (UnsafePointer<CGRect>, UnsafeMutablePointer<CFTypeRef?>)
        -> CGError
    typealias NewRegionWithRectListFunc = @convention(c) (
        UnsafePointer<CGRect>, Int32, UnsafeMutablePointer<CFTypeRef?>
    ) -> CGError
    typealias SetWindowEventShapeFunc = @convention(c) (Int32, UInt32, CFTypeRef?) -> CGError
    typealias TransactionSetWindowLevelFunc = @convention(c) (CFTypeRef, UInt32, Int32) -> Void
    typealias TransactionSetWindowShapeFunc = @convention(c) (CFTypeRef, UInt32, Float, Float, CFTypeRef) -> Void
    typealias SetWindowLayerContextFunc = @convention(c) (Int32, UInt32, AnyObject) -> CGError
    typealias CaptureWindowListFunc = @convention(c) (
        Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32
    ) -> Unmanaged<CFArray>?
    typealias CaptureWindowListInRectFunc = @Sendable @convention(c) (
        Int32, UnsafeMutablePointer<UInt32>, UInt32, UInt32, CGRect
    ) -> Unmanaged<CFArray>?
    typealias WindowStreamHandler = @Sendable @convention(block) (Int32, UInt64, IOSurface?, CFTypeRef?) -> Void
    typealias CreateWindowStreamFunc = @Sendable @convention(c) (
        UInt32, UInt32, CFDictionary, DispatchQueue, @escaping WindowStreamHandler
    ) -> Unmanaged<CFTypeRef>?
    typealias ControlWindowStreamFunc = @Sendable @convention(c) (CFTypeRef) -> Int32
    typealias GetStreamUpdateRectsFunc = @Sendable @convention(c) (
        CFTypeRef, Int32, UnsafeMutablePointer<Int>
    ) -> UnsafePointer<CGRect>?
    typealias SetWindowListBrightnessFunc = @convention(c) (
        Int32, UnsafePointer<UInt32>, UnsafePointer<Float>, Int
    ) -> CGError

    typealias GetWindowSharingStateFunc = @Sendable @convention(c) (
        Int32, UInt32, UnsafeMutablePointer<UInt32>
    ) -> CGError

    static let fullBackingCaptureOptions: UInt32 = (1 << 11) | (1 << 15)
    static let withShadow: UInt32 = 1 << 0

    let newWindow: NewWindowFunc
    let releaseWindow: ReleaseWindowFunc
    let setWindowShape: SetWindowShapeFunc
    let setWindowResolution: SetWindowResolutionFunc
    let getWindowResolution: GetWindowResolutionFunc?
    let setWindowOpacity: SetWindowOpacityFunc
    let setWindowBackgroundBlurRadius: SetWindowBackgroundBlurRadiusFunc?
    let setWindowTags: SetWindowTagsFunc
    let setWindowProperty: SetWindowPropertyFunc?
    let copyWindowProperty: CopyWindowPropertyFunc?
    let flushWindowContentRegion: FlushWindowContentRegionFunc
    let newRegionWithRect: NewRegionWithRectFunc
    let newRegionWithRectList: NewRegionWithRectListFunc?
    let setWindowEventShape: SetWindowEventShapeFunc?
    let transactionSetWindowLevel: TransactionSetWindowLevelFunc
    let transactionSetWindowShape: TransactionSetWindowShapeFunc?
    let setWindowLayerContext: SetWindowLayerContextFunc?
    let captureWindowList: CaptureWindowListFunc?
    let captureWindowListInRect: CaptureWindowListInRectFunc?
    let createWindowStream: CreateWindowStreamFunc?
    let startWindowStream: ControlWindowStreamFunc?
    let stopWindowStream: ControlWindowStreamFunc?
    let getStreamUpdateRects: GetStreamUpdateRectsFunc?
    let getWindowSharingState: GetWindowSharingStateFunc?
    let setWindowListBrightness: SetWindowListBrightnessFunc?

    init(resolver: inout SkyLightSymbolResolver) {
        newWindow = resolver.resolve("SLSNewWindow", as: NewWindowFunc.self)
        releaseWindow = resolver.resolve("SLSReleaseWindow", as: ReleaseWindowFunc.self)
        setWindowShape = resolver.resolve("SLSSetWindowShape", as: SetWindowShapeFunc.self)
        setWindowResolution = resolver.resolve("SLSSetWindowResolution", as: SetWindowResolutionFunc.self)
        getWindowResolution = resolver.resolveOptional("SLSGetWindowResolution", as: GetWindowResolutionFunc.self)
        setWindowOpacity = resolver.resolve("SLSSetWindowOpacity", as: SetWindowOpacityFunc.self)
        setWindowBackgroundBlurRadius = resolver.resolveOptional(
            "SLSSetWindowBackgroundBlurRadius",
            as: SetWindowBackgroundBlurRadiusFunc.self
        )
        setWindowTags = resolver.resolve("SLSSetWindowTags", as: SetWindowTagsFunc.self)
        setWindowProperty = resolver.resolveOptional("SLSSetWindowProperty", as: SetWindowPropertyFunc.self)
        copyWindowProperty = resolver.resolveOptional("SLSCopyWindowProperty", as: CopyWindowPropertyFunc.self)
        flushWindowContentRegion = resolver.resolve(
            "SLSFlushWindowContentRegion", as: FlushWindowContentRegionFunc.self
        )
        newRegionWithRect = resolver.resolve("CGSNewRegionWithRect", as: NewRegionWithRectFunc.self)
        newRegionWithRectList = resolver.resolveOptional("CGSNewRegionWithRectList", as: NewRegionWithRectListFunc.self)
        setWindowEventShape = resolver.resolveOptional("SLSSetWindowEventShape", as: SetWindowEventShapeFunc.self)
        transactionSetWindowLevel = resolver.resolve(
            "SLSTransactionSetWindowLevel",
            as: TransactionSetWindowLevelFunc.self
        )
        transactionSetWindowShape = resolver.resolveOptional(
            "SLSTransactionSetWindowShape",
            as: TransactionSetWindowShapeFunc.self
        )
        setWindowLayerContext = resolver.resolveOptional(
            "SLSSetWindowLayerContext",
            as: SetWindowLayerContextFunc.self
        )
        captureWindowList = resolver.resolveOptional("SLSHWCaptureWindowList", as: CaptureWindowListFunc.self)
        captureWindowListInRect = resolver.resolveOptional(
            "SLSHWCaptureWindowListInRect", as: CaptureWindowListInRectFunc.self
        )
        createWindowStream = resolver.resolveOptional(
            "SLSHWCaptureStreamCreateWithWindow", as: CreateWindowStreamFunc.self
        )
        startWindowStream = resolver.resolveOptional("SLDisplayStreamStart", as: ControlWindowStreamFunc.self)
        stopWindowStream = resolver.resolveOptional("SLDisplayStreamStop", as: ControlWindowStreamFunc.self)
        getStreamUpdateRects = resolver.resolveOptional(
            "SLDisplayStreamUpdateGetRects", as: GetStreamUpdateRectsFunc.self
        )
        getWindowSharingState = resolver.resolveOptional(
            "SLSGetWindowSharingState", as: GetWindowSharingStateFunc.self
        )
        setWindowListBrightness = resolver.resolveOptional(
            "SLSSetWindowListBrightness",
            as: SetWindowListBrightnessFunc.self
        )
    }
}
