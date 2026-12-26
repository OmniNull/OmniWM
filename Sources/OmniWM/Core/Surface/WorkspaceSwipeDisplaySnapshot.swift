// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

protocol WorkspaceSwipePictureSource: Actor {
    func windows(in rect: CGRect) -> [UInt32]
    func image(in rect: CGRect, scale: CGFloat, windows: consuming [UInt32]) -> CGImage?
}

extension SkyLightSwipeCapture: WorkspaceSwipePictureSource {}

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

    static let framesPerSecond = 5
    static let refreshInterval = DispatchTimeInterval.milliseconds(1000 / framesPerSecond)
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

    @concurrent
    private nonisolated static func accessDenied() async -> Bool {
        !PrivacyAccess.allowsScreenCapture
    }

    static func capture(monitor: Monitor, frame: CGRect, registry: OwnedWindowRegistry) async -> CGImage? {
        guard let worker = SkyLight.shared.workspaceSwipeCapture() else { return nil }
        return await capture(monitor: monitor, frame: frame, registry: registry, worker: worker, permission: .shared)
    }

    static func capture(
        monitor: Monitor, frame: CGRect, registry: OwnedWindowRegistry,
        worker: some WorkspaceSwipePictureSource, permission: ScreenCapturePermissionMonitor
    ) async -> CGImage? {
        guard permission.isGranted else { return nil }
        let rect = ScreenCoordinateSpace.toWindowServer(rect: frame)
        var windows = await worker.windows(in: rect)
        guard !Task.isCancelled, permission.isGranted else { return nil }
        windows.removeAll { !registry.isCaptureEligible(windowNumber: Int($0)) }
        let image = await worker.image(in: rect, scale: captureScale(monitor.backingScale), windows: consume windows)
        if image == nil, !Task.isCancelled {
            if await accessDenied(), !Task.isCancelled {
                permission.noteCaptureFailure(SkyLightWindowStream.StartFailure.denied)
            }
            FallbackFiringRecorder.shared.note(.capture, "workspaceSwipeSnapshotUnavailable")
        }
        return image
    }
}
