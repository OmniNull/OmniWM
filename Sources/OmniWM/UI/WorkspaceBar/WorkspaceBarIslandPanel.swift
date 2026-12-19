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
        let hostingView = WorkspaceBarHostingView(rootView: rootView)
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

class WorkspaceBarHostingView: NSHostingView<WorkspaceBarView> {
    private var resizingWidgets: [ShellSurfaceView] = []

    func trackResize(of view: ShellSurfaceView) {
        resizingWidgets.append(view)
    }

    func endResize(of view: ShellSurfaceView) {
        resizingWidgets.removeAll { $0 === view }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let recent = resizingWidgets.last, bounds.contains(convert(point, from: superview)) else {
            return super.hitTest(point)
        }
        if recent.subviews.isEmpty, isFrontmost(recent), hits(recent, at: point) { return recent }
        let hit = super.hitTest(point)
        guard !resizingWidgets.isEmpty, hit == nil || hit === self || hit is ShellSurfaceView else { return hit }
        var target = hit as? ShellSurfaceView
        for index in resizingWidgets.indices.reversed() {
            let view = resizingWidgets[index]
            guard view !== target, hits(view, at: point) else { continue }
            if let target, !above(view, target) { continue }
            target = view
        }
        return target ?? hit
    }

    private func hits(_ view: ShellSurfaceView, at point: NSPoint) -> Bool {
        guard let clip = view.superview, !clip.clipsToBounds, !view.isHiddenOrHasHiddenAncestor else { return false }
        return view.hitsResizingWidget(at: view.convert(point, from: superview))
    }

    private func isFrontmost(_ view: NSView) -> Bool {
        var child = view
        while let parent = child.superview {
            guard parent.subviews.last === child else { return false }
            if parent === self { return true }
            child = parent
        }
        return false
    }

    private func above(_ candidate: NSView, _ other: NSView) -> Bool {
        guard let parent = candidate.ancestorShared(with: other) else { return false }
        for child in parent.subviews.reversed() {
            if candidate.isDescendant(of: child) { return true }
            if other.isDescendant(of: child) { return false }
        }
        return false
    }
}
