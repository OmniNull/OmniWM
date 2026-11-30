// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ScreenCaptureKit

@MainActor
enum WorkspaceSwipeDisplaySnapshot {
    struct Key: Equatable, Sendable {
        let workspace: WorkspaceDescriptor.ID?
        let monitor: Monitor.ID
        let frame: CGRect
        let scale: CGFloat

        init(monitor: Monitor, frame: CGRect?, workspace: WorkspaceDescriptor.ID?) {
            self.workspace = workspace
            self.monitor = monitor.id
            self.frame = frame ?? monitor.visibleFrame
            scale = WorkspaceSwipeDisplaySnapshot.captureScale(monitor.backingScale)
        }

        var estimatedBytes: Int {
            WorkspaceSwipeDisplaySnapshot.estimatedBytes(of: frame, scale: scale)
        }

        func covers(_ image: CGImage) -> Bool {
            let size = WorkspaceSwipeDisplaySnapshot.pixelSize(of: frame, scale: scale)
            return image.width >= size.width && image.height >= size.height
        }
    }

    static let sharpSetBudget = PreviewCaptureCoordinator.workspaceSwipeBudget / 2

    nonisolated static func captureScale(_ backingScale: CGFloat) -> CGFloat {
        min(2, backingScale)
    }

    nonisolated static func pixelSize(of frame: CGRect, scale: CGFloat) -> (width: Int, height: Int) {
        (Int(ceil(frame.width * scale)), Int(ceil(frame.height * scale)))
    }

    nonisolated static func estimatedBytes(of frame: CGRect, scale: CGFloat) -> Int {
        let size = pixelSize(of: frame, scale: scale)
        return size.width * size.height * MemoryLayout<UInt32>.size
    }

    static func capture(monitor: Monitor, frame: CGRect, registry: OwnedWindowRegistry) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == monitor.displayId }) else {
                return nil
            }
            let iconLayer = Int(CGWindowLevelForKey(.desktopIconWindow))
            let included = content.windows.filter {
                $0.windowLayer != iconLayer && registry.isCaptureEligible(windowNumber: Int($0.windowID))
            }
            let rect = ScreenCoordinateSpace.toWindowServer(rect: frame)
            let config = SCStreamConfiguration()
            config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            let pixels = pixelSize(of: frame, scale: captureScale(monitor.backingScale))
            config.width = pixels.width
            config.height = pixels.height
            config.showsCursor = false
            config.capturesAudio = false
            return try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, including: included),
                configuration: config
            )
        } catch {
            ScreenCapturePermissionMonitor.shared.noteCaptureFailure(error)
            FallbackFiringRecorder.shared.note(.capture, "workspaceSwipeSnapshotException")
            return nil
        }
    }
}
