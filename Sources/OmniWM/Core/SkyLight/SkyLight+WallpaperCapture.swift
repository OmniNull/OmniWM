// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation

extension SkyLight {
    func captureWallpaper(in frame: CGRect) -> CGImage? {
        surfaces.captureWindowList.flatMap {
            Self.captureWallpaper(in: frame, connectionId: getMainConnectionID(), capture: $0)
        }
    }

    func wallpaperPictureDeferred(in frame: CGRect) async throws -> CGImage? {
        guard let capture = surfaces.captureWindowList else { return nil }
        return try await pictureConnection()?.perform {
            Self.captureWallpaper(in: frame, connectionId: $0, capture: capture)
        }
    }

    private nonisolated static func captureWallpaper(
        in frame: CGRect, connectionId: Int32, capture: SkyLightSurfaceFunctions.CaptureWindowListFunc
    ) -> CGImage? {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        return captureWallpaper(in: windows, frame: frame) { id in
            var windowId = id
            guard let images = capture(connectionId, &windowId, 1, (1 << 11) | (1 << 9) | (1 << 19))?
                .takeRetainedValue() else { return nil }
            return firstCapturedImage(in: images)
        }
    }

    nonisolated static func wallpaperWindow(
        in windows: [[String: Any]],
        frame: CGRect
    ) -> (id: UInt32, frame: CGRect)? {
        wallpaperWindows(in: windows, frame: frame).first
    }

    nonisolated static func captureWallpaper(
        in windows: [[String: Any]],
        frame: CGRect,
        capture: (UInt32) -> CGImage?
    ) -> CGImage? {
        for wallpaper in wallpaperWindows(in: windows, frame: frame) {
            guard let image = capture(wallpaper.id), let cropped = crop(image, from: wallpaper.frame, to: frame),
                  hasVisibleWallpaperContent(cropped) else { continue }
            return cropped
        }
        return nil
    }

    private nonisolated static func wallpaperWindows(in windows: [[String: Any]], frame: CGRect) -> some Collection<(
        id: UInt32,
        frame: CGRect
    )> {
        let levels = (CGWindowLevelForKey(.desktopWindow) - 1) ..< CGWindowLevelForKey(.desktopIconWindow)
        return windows.lazy.compactMap { window in
            guard let level = window[kCGWindowLayer as String] as? Int32,
                  levels.contains(level),
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let windowFrame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  windowFrame.contains(frame),
                  let windowId = window[kCGWindowNumber as String] as? UInt32
            else { return nil }
            return (windowId, windowFrame)
        }
    }

    private nonisolated static func hasVisibleWallpaperContent(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none,
             .noneSkipFirst,
             .noneSkipLast: return true
        default: break
        }
        let side = 8
        let transparentAlphaLimit: UInt8 = 5
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: side * side) { alpha in
            alpha.initialize(repeating: 0)
            guard let context = CGContext(
                data: alpha.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: nil, bitmapInfo: CGBitmapInfo(alpha: .alphaOnly)
            ) else { return true }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return alpha.contains { $0 > transparentAlphaLimit }
        }
    }

    nonisolated static func crop(_ image: CGImage, from windowFrame: CGRect, to frame: CGRect) -> CGImage? {
        if windowFrame == frame { return image }
        guard covers(image, windowFrame) else {
            return covers(image, frame) ? image : nil
        }
        let scale = CGFloat(image.width) / windowFrame.width
        let rect = CGRect(
            x: ((frame.minX - windowFrame.minX) * scale).rounded(),
            y: ((frame.minY - windowFrame.minY) * scale).rounded(),
            width: (frame.width * scale).rounded(),
            height: (frame.height * scale).rounded()
        )
        return image.cropping(to: rect)
    }

    private nonisolated static func covers(_ image: CGImage, _ rect: CGRect) -> Bool {
        guard rect.width > 0 else { return false }
        let scale = CGFloat(image.width) / rect.width
        return scale >= 1 && abs(scale - scale.rounded()) < 0.01
            && Int((rect.height * scale).rounded()) == image.height
    }

    nonisolated static func firstCapturedImage(in images: CFArray) -> CGImage? {
        guard CFArrayGetCount(images) == 1,
              let pointer = CFArrayGetValueAtIndex(images, 0)
        else { return nil }
        let value = Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
        guard CFGetTypeID(value) == CGImage.typeID else { return nil }
        return unsafeDowncast(value, to: CGImage.self)
    }
}
