// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class WorkspaceBarWidgetDragTests: XCTestCase {
    func testDropTargetsFollowTheVisibleEdgesOfHorizontalAndVerticalWidgets() throws {
        for orientation in [WorkspaceBarOrientation.horizontal, .vertical] {
            let anchor = NSView()
            let snapshot = WorkspaceBarSnapshot(
                projection: WorkspaceBarProjection(items: [], scratchpads: []),
                backgroundOpacity: 1, barHeight: 24, orientation: orientation,
                shellWidgets: [
                    .init(id: "anchor", size: CGSize(width: 20, height: 20), lane: .leading),
                    .init(id: "moving", size: CGSize(width: 20, height: 20), lane: .trailing)
                ]
            )
            let host = WorkspaceBarWidgetDragView(rootView: WorkspaceBarView(
                model: WorkspaceBarModel(snapshot: snapshot), motionPolicy: MotionPolicy(animationsEnabled: false),
                shellSurface: { $0 == "anchor" ? anchor : nil }
            ))
            let panel = WorkspaceBarPanel.defaultPanel()
            panel.contentView = host
            panel.setContentSize(orientation.isVertical ? CGSize(width: 24, height: 60) : CGSize(width: 60, height: 24))
            host.layoutSubtreeIfNeeded()

            let slot = try XCTUnwrap(anchor.superview as? ShellWidgetClipView)
            let frame = host.convert(slot.bounds.intersection(slot.visibleRect), from: slot)
            XCTAssertFalse(frame.isEmpty)
            for after in [false, true] {
                let offset = CGFloat(after ? 5 : -5)
                let point = orientation.isVertical
                    ? CGPoint(x: frame.midX, y: frame.midY + (host.isFlipped ? offset : -offset))
                    : CGPoint(x: frame.midX + offset, y: frame.midY)
                let target = try XCTUnwrap(host.destination(at: point, moving: "moving"))
                XCTAssertEqual(target.name, "anchor")
                XCTAssertEqual(target.after, after)
                XCTAssertNil(host.destination(at: point, moving: "anchor"))
            }
            XCTAssertNil(host.destination(at: CGPoint(x: host.bounds.maxX + 1, y: 0), moving: "moving"))
        }
    }
}
