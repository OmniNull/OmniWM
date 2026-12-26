// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics

struct CapturedIcon: Sendable {
    let image: CGImage
    let scale: CGFloat
}

struct MenuBarHost: Equatable, Sendable {
    let token: WindowToken
    let frame: CGRect
}

enum HiddenBarIconCaptureService {
    static let captureDeadline: Duration = .milliseconds(500)
    private static let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))

    static func captureVisible(
        _ items: [ResolvedMenuBarItem],
        allowed: () -> Bool = { PrivacyAccess.allowsScreenCapture },
        host: (_ itemBounds: CGRect) -> MenuBarHost? = menuBarHost,
        picture: (WindowToken) async -> CGImage? = windowPicture
    ) async -> [MenuBarItemKey: CapturedIcon] {
        guard !Task.isCancelled, !items.isEmpty, allowed() else { return [:] }
        guard let icons = await captureMenuBarBand(items, host: host, picture: picture) else {
            if !Task.isCancelled { FallbackFiringRecorder.shared.note(.capture, "hiddenBarVisibleCaptureFailed") }
            return [:]
        }
        return icons
    }

    static func captureVisible(
        _ items: [ResolvedMenuBarItem],
        timeout: Duration
    ) async -> [MenuBarItemKey: CapturedIcon] {
        let state = RunLoopResumeState<[MenuBarItemKey: CapturedIcon]>()
        let captureTask = Task {
            let icons = await captureVisible(items)
            guard let continuation = state.takeContinuation(orStore: .success(icons)) else { return }
            continuation.resume(returning: icons)
        }
        let timeoutTask = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            captureTask.cancel()
            guard let continuation = state.takeContinuation(orStore: .success([:])) else { return }
            continuation.resume(returning: [:])
        }
        defer { timeoutTask.cancel() }

        return (try? await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let pendingResult = state.install(continuation) {
                    continuation.resume(with: pendingResult)
                }
            }
        } onCancel: {
            captureTask.cancel()
            guard let continuation = state.takeContinuation(orStore: .failure(CancellationError())) else { return }
            continuation.resume(throwing: CancellationError())
        }) ?? [:]
    }

    private static func captureMenuBarBand(
        _ items: [ResolvedMenuBarItem],
        host: (CGRect) -> MenuBarHost?,
        picture: (WindowToken) async -> CGImage?
    ) async -> [MenuBarItemKey: CapturedIcon]? {
        let bounds = items.map(\.bounds)
        let union = bounds.reduce(CGRect.null) { $0.union($1) }
        guard !union.isNull, union.width > 0, union.height > 0,
              !Task.isCancelled, let host = host(union),
              !Task.isCancelled, let composite = await picture(host.token), !Task.isCancelled
        else { return nil }
        let scale = CGFloat(composite.width) / host.frame.width

        var result: [MenuBarItemKey: CapturedIcon] = [:]
        let rects = cropRects(bounds: bounds, union: host.frame, scale: scale)
        let imageBounds = CGRect(x: 0, y: 0, width: composite.width, height: composite.height)
        for (item, rect) in zip(items, rects) {
            let rect = rect.intersection(imageBounds)
            guard !rect.isNull, !rect.isEmpty,
                  let cropped = isolatedCrop(composite, to: rect),
                  !isEffectivelyTransparent(cropped)
            else { continue }
            result[item.key] = CapturedIcon(image: cropped, scale: scale)
        }
        return result.isEmpty ? nil : result
    }

    static func isolatedCrop(_ image: CGImage, to rect: CGRect) -> CGImage? {
        guard let cropped = image.cropping(to: rect),
              let context = CGContext(
                  data: nil,
                  width: cropped.width,
                  height: cropped.height,
                  bitsPerComponent: 8,
                  bytesPerRow: cropped.width * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return context.makeImage()
    }

    static func windowPicture(of token: WindowToken) async -> CGImage? {
        try? await SkyLight.shared.windowPictureDeferred(for: token)
    }

    static func menuBarHost(containing itemBounds: CGRect) -> MenuBarHost? {
        guard let displayFrame = displayFrame(showing: itemBounds),
              let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as NSArray?
        else { return nil }
        var host: MenuBarHost?
        for case let window as NSDictionary in windows {
            guard let layer = window[kCGWindowLayer] as? Int, layer == menuBarLevel,
                  let windowId = window[kCGWindowNumber] as? Int, windowId > host?.token.windowId ?? 0,
                  let pid = window[kCGWindowOwnerPID] as? pid_t,
                  let bounds = window[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  isMenuBarHostingWindow(
                      bundleIdentifier: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier,
                      layer: layer, frame: frame, displayFrame: displayFrame, itemBounds: itemBounds
                  )
            else { continue }
            host = MenuBarHost(token: WindowToken(pid: pid, windowId: windowId), frame: frame)
        }
        return host
    }

    private static func displayFrame(showing itemBounds: CGRect) -> CGRect? {
        func shownArea(_ display: CGRect) -> CGFloat {
            let shown = display.intersection(itemBounds)
            return shown.width * shown.height
        }
        return StatusItemSession.activeDisplays()
            .filter { $0.intersects(itemBounds) }
            .max { shownArea($0) < shownArea($1) }
    }

    static func isMenuBarHostingWindow(
        bundleIdentifier: @autoclosure () -> String?,
        layer: Int,
        frame: CGRect,
        displayFrame: CGRect,
        itemBounds: CGRect
    ) -> Bool {
        layer == menuBarLevel
            && frame.minX == displayFrame.minX
            && frame.minY == displayFrame.minY
            && frame.width == displayFrame.width
            && frame.height > 0
            && frame.height <= 40
            && frame.contains(itemBounds)
            && bundleIdentifier() == "com.apple.MenuBarAgent"
    }

    static func cropRects(bounds: [CGRect], union: CGRect, scale: CGFloat) -> [CGRect] {
        bounds.map { rect in
            CGRect(
                x: (rect.origin.x - union.origin.x) * scale,
                y: (rect.origin.y - union.origin.y) * scale,
                width: rect.width * scale,
                height: rect.height * scale
            ).integral
        }
    }

    static func isEffectivelyTransparent(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0 else { return true }
        switch image.alphaInfo {
        case .none,
             .noneSkipFirst,
             .noneSkipLast:
            return false
        default:
            break
        }
        var pixel: [UInt8] = [0, 0, 0, 0]
        pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel[3] == 0
    }
}
