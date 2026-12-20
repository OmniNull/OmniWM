// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

@MainActor
final class OwnedWindowRegistry {
    static let shared = OwnedWindowRegistry()

    private let surfaceCoordinator: SurfaceCoordinator
    var onWindowWillClose: (@MainActor () -> Void)?

    init(surfaceCoordinator: SurfaceCoordinator = .shared) {
        self.surfaceCoordinator = surfaceCoordinator
    }

    func register(_ window: NSWindow) {
        register(
            window,
            surfaceId: "utility-\(ObjectIdentifier(window).hashValue)",
            policy: SurfacePolicy(
                kind: .utility,
                hitTestPolicy: .frontmostInteractive,
                capturePolicy: .included,
                suppressesManagedFocusRecovery: true
            )
        )
    }

    func register(
        _ window: NSWindow,
        surfaceId: String,
        policy: SurfacePolicy,
        visibilityProvider: (@MainActor () -> Bool)? = nil,
        regionProvider: (@MainActor () -> [CGRect])? = nil
    ) {
        surfaceCoordinator.register(
            window: window,
            id: surfaceId,
            policy: policy,
            regionProvider: regionProvider,
            visibilityProvider: visibilityProvider
        )
    }

    func registerWindowNumber(
        surfaceId: String,
        policy: SurfacePolicy,
        windowNumber: Int,
        frameProvider: @escaping @MainActor () -> CGRect?,
        visibilityProvider: @escaping @MainActor () -> Bool
    ) {
        surfaceCoordinator.registerWindowNumber(
            id: surfaceId,
            windowNumber: windowNumber,
            frameProvider: frameProvider,
            visibilityProvider: visibilityProvider,
            policy: policy
        )
    }

    @discardableResult
    func setManagedFocusRecoverySuppressed(_ suppressed: Bool, for window: NSWindow) -> Bool? {
        surfaceCoordinator.setManagedFocusRecoverySuppressed(suppressed, for: window)
    }

    func unregister(_ window: NSWindow) {
        surfaceCoordinator.unregister(window: window)
    }

    func windowWillClose(_ window: NSWindow) {
        unregister(window)
        onWindowWillClose?()
    }

    func unregister(surfaceId: String) {
        surfaceCoordinator.unregister(id: surfaceId)
    }

    func contains(point: CGPoint, excluding kinds: [SurfaceKind] = [], excludingWindow: NSWindow? = nil) -> Bool {
        surfaceCoordinator.containsInteractive(point: point, excluding: kinds, excludingWindow: excludingWindow)
    }

    func containsGeometric(point: CGPoint) -> Bool {
        surfaceCoordinator.containsGeometric(point: point)
    }

    func visibleSurfaceInfos() -> [SurfaceScene.VisibleSurfaceInfo] {
        surfaceCoordinator.visibleSurfaceInfos()
    }

    func contains(window: NSWindow?) -> Bool {
        surfaceCoordinator.contains(window: window)
    }

    func contains(windowNumber: Int) -> Bool {
        surfaceCoordinator.contains(windowNumber: windowNumber)
    }

    var hasFrontmostWindow: Bool {
        surfaceCoordinator.hasFrontmostSuppressingWindow
    }

    var hasVisibleWindow: Bool {
        surfaceCoordinator.hasVisibleSuppressingWindow
    }

    func isCaptureEligible(windowNumber: Int) -> Bool {
        surfaceCoordinator.isCaptureEligible(windowNumber: windowNumber)
    }

    func visibleSurfaceIDs(
        kind: SurfaceKind? = nil,
        capturePolicy: CapturePolicy? = nil,
        suppressesManagedFocusRecovery: Bool? = nil
    ) -> [String] {
        surfaceCoordinator.visibleSurfaceIDs(
            kind: kind,
            capturePolicy: capturePolicy,
            suppressesManagedFocusRecovery: suppressesManagedFocusRecovery
        )
    }

    func visibleWindows(
        kind: SurfaceKind? = nil,
        capturePolicy: CapturePolicy? = nil,
        suppressesManagedFocusRecovery: Bool? = nil
    ) -> [NSWindow] {
        surfaceCoordinator.visibleWindows(
            kind: kind,
            capturePolicy: capturePolicy,
            suppressesManagedFocusRecovery: suppressesManagedFocusRecovery
        )
    }
}
