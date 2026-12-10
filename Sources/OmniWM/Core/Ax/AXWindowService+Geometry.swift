// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Dispatch
import Foundation

extension AXWindowService {
    static func frame(_ window: AXWindowRef) throws(AXErrorWrapper) -> CGRect {
        try readFrame(window, convert: ScreenCoordinateSpace.toAppKit(rect:))
    }

    @MainActor
    static func floatingFrameObservation(_ window: AXWindowRef) -> ScreenCoordinateSpace.FloatingFrameObservation? {
        if let frame = SkyLight.shared.getWindowBounds(UInt32(windowId(window))) {
            return ScreenCoordinateSpace.floatingFrameObservation(rect: frame)
        }
        return try? readFrame(window, convert: ScreenCoordinateSpace.floatingFrameObservation(rect:))
    }

    private static func readFrame<Frame>(
        _ window: AXWindowRef,
        convert: (CGRect) -> Frame
    ) throws(AXErrorWrapper) -> Frame {
        try MainThreadAXSpanTrace
            .measure(.readFrame, windowId: window.windowId) { () throws(AXErrorWrapper) -> Frame in
                let attributes = [
                    kAXPositionAttribute as CFString,
                    kAXSizeAttribute as CFString
                ] as CFArray
                var valuesPtr: CFArray?
                let result = AXUIElementCopyMultipleAttributeValues(
                    window.element,
                    attributes,
                    .init(),
                    &valuesPtr
                )
                guard result == .success,
                      let values = valuesPtr,
                      CFArrayGetCount(values) == 2,
                      let posRaw = AXAttributeValue.value(at: 0, in: values),
                      let sizeRaw = AXAttributeValue.value(at: 1, in: values)
                else { throw .cannotGetAttribute }
                guard CFGetTypeID(posRaw) == AXValueGetTypeID(),
                      CFGetTypeID(sizeRaw) == AXValueGetTypeID()
                else { throw .cannotGetAttribute }
                var pos = CGPoint.zero
                var size = CGSize.zero
                guard AXValueGetValue(unsafeDowncast(posRaw, to: AXValue.self), .cgPoint, &pos),
                      AXValueGetValue(unsafeDowncast(sizeRaw, to: AXValue.self), .cgSize, &size)
                else { throw .cannotGetAttribute }
                return convert(CGRect(origin: pos, size: size))
            }
    }

    @MainActor
    static func fastFrame(_ window: AXWindowRef) -> CGRect? {
        guard let frame = SkyLight.shared.getWindowBounds(UInt32(windowId(window))) else { return nil }
        return ScreenCoordinateSpace.toAppKit(rect: frame)
    }

    @MainActor
    static func framePreferFast(_ window: AXWindowRef) -> CGRect? {
        fastFrame(window)
    }
}
