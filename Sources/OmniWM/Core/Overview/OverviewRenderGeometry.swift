// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreGraphics
import CoreText
import Foundation
import QuartzCore

enum OverviewRenderGeometry {
    struct RestAnchor: Equatable {
        let overviewBounds: CGRect
        let restBounds: CGRect
    }

    static func restAnchor(for section: OverviewWorkspaceSection) -> RestAnchor? {
        if section.visibleFrame.width > 0, section.visibleFrame.height > 0,
           section.viewportFrame.width > 0, section.viewportFrame.height > 0
        {
            return RestAnchor(overviewBounds: section.visibleFrame, restBounds: section.viewportFrame)
        }
        let overviewBounds = section.windows.reduce(CGRect.null) { $0.union($1.overviewFrame) }
        let restBounds = section.windows.reduce(CGRect.null) { $0.union($1.originalFrame) }
        guard overviewBounds.width > 0, overviewBounds.height > 0,
              restBounds.width > 0, restBounds.height > 0,
              overviewBounds.width.isFinite, overviewBounds.height.isFinite,
              restBounds.width.isFinite, restBounds.height.isFinite
        else {
            return nil
        }
        return RestAnchor(overviewBounds: overviewBounds, restBounds: restBounds)
    }

    static func restFrame(for overviewFrame: CGRect, anchor: RestAnchor) -> CGRect {
        let scaleX = anchor.restBounds.width / anchor.overviewBounds.width
        let scaleY = anchor.restBounds.height / anchor.overviewBounds.height
        return CGRect(
            x: anchor.restBounds.minX + (overviewFrame.minX - anchor.overviewBounds.minX) * scaleX,
            y: anchor.restBounds.minY + (overviewFrame.minY - anchor.overviewBounds.minY) * scaleY,
            width: overviewFrame.width * scaleX,
            height: overviewFrame.height * scaleY
        )
    }

    static func cameraTransform(for layout: OverviewLayout, progress: Double) -> CATransform3D {
        guard progress != 1, let section = layout.workspaceSections.first(where: {
            $0.workspaceId == layout.anchorWorkspaceId
        }), let anchor = restAnchor(for: section) else { return CATransform3DIdentity }
        let share = CGFloat(progress)
        let scale = anchor.restBounds.width / anchor.overviewBounds.width
        var transform = CATransform3DIdentity
        transform.m11 = share + (1 - share) * scale
        transform.m22 = transform.m11
        transform.m41 = (1 - share) * (anchor.restBounds.minX - anchor.overviewBounds.minX * scale)
        transform.m42 = (1 - share) * (anchor.restBounds.minY - anchor.overviewBounds.minY * scale)
        return transform
    }

    static func visibleContentRect(
        bounds: CGRect,
        scrollOffset: CGPoint,
        progress: Double = 1,
        transitioning: Bool = false
    ) -> CGRect {
        let share = transitioning ? 1 : CGFloat(progress)
        let visible = bounds.offsetBy(dx: scrollOffset.x * share, dy: scrollOffset.y * share)
        return transitioning ? bounds.union(visible) : visible
    }

    static func shouldRender(frame: CGRect, visibleContentRect: CGRect) -> Bool {
        frame.intersects(visibleContentRect.insetBy(dx: -8, dy: -8))
    }

    static func sectionCullingFrame(
        _ section: OverviewWorkspaceSection,
        progress: Double
    ) -> CGRect {
        section.windows.reduce(section.sectionFrame.union(section.labelFrame)) { frame, window in
            frame.union(window.interpolatedFrame(progress: progress))
        }
    }

    static func aspectFitRect(contentSize: CGSize, in bounds: CGRect) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }

        let scale = min(bounds.width / contentSize.width, bounds.height / contentSize.height)
        let fittedSize = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        return CGRect(
            x: bounds.minX + (bounds.width - fittedSize.width) / 2,
            y: bounds.minY + (bounds.height - fittedSize.height) / 2,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }
}
