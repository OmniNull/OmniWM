// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class WorkspaceBarIslandPanel {
    let panel: WorkspaceBarPanel
    let hostingView: NSHostingView<WorkspaceBarView>
    var slice: WorkspaceBarIslandSlice
    var lastAppliedFrame: NSRect?
    private var lastObservedFrame: NSRect?
    private var configuredLevel = NSWindow.Level.normal
    private var banners: [NativeNotificationBanner] = []

    init(
        panel: WorkspaceBarPanel,
        rootView: WorkspaceBarView,
        resolved: ResolvedBarSettings,
        monitor: Monitor,
        appearance: NSAppearance?
    ) {
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.appearance = appearance
        hostingView.appearance = appearance
        self.panel = panel
        self.hostingView = hostingView
        slice = rootView.slice
        lastAppliedFrame = nil
        applySettings(resolved: resolved, monitor: monitor)
    }

    func applySettings(resolved: ResolvedBarSettings, monitor: Monitor) {
        let fillsMenuBar = resolved.notchMode == .fillLeftOfNotch
        panel.collectionBehavior = fillsMenuBar
            ? [.canJoinAllSpaces, .stationary]
            : [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let level = resolved.windowLevel.nsWindowLevel
        configuredLevel = if fillsMenuBar {
            NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        } else if level.rawValue >= NSWindow.Level.mainMenu.rawValue,
                  WorkspaceBarGeometry.effectivePosition(for: monitor, resolved: resolved) == .overlappingMenuBar
        {
            NSWindow.Level(rawValue: max(level.rawValue, NSWindow.Level.statusBar.rawValue + 1))
        } else {
            level
        }
        updateLevel()
    }

    func applyNotificationBanners(_ banners: [NativeNotificationBanner]) {
        self.banners = banners
        updateLevel()
    }

    private func updateLevel() {
        var level = configuredLevel.rawValue
        if !banners.isEmpty {
            let frame = ScreenCoordinateSpace.toWindowServer(rect: panel.frame)
            for banner in banners where frame.intersects(banner.affectedBand) {
                level = min(level, banner.level - 1)
            }
        }
        if panel.level.rawValue != level { panel.level = NSWindow.Level(rawValue: level) }
    }

    func applyFrame(
        _ frame: NSRect,
        fittingWidth: CGFloat = 0,
        using frameApplier: (WorkspaceBarPanel, NSRect) -> Void
    ) {
        // A widget can outgrow its island without changing the clamped frame.
        let fitsOverflow = fittingWidth > frame.width
        if hostingView.rootView.fitsOverflow != fitsOverflow {
            hostingView.rootView.fitsOverflow = fitsOverflow
        }
        guard lastAppliedFrame != frame || lastObservedFrame != panel.frame else { return }
        frameApplier(panel, frame)
        panel.layoutIfNeeded()
        lastAppliedFrame = frame
        lastObservedFrame = panel.frame
        updateLevel()
    }
}
