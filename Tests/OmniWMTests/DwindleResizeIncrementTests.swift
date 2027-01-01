// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DwindleResizeIncrementTests: XCTestCase {
    func testResizeCommandsUseUpdatedIncrementImmediately() throws {
        let controller = WindowAdmissionTestSupport.controller(prefix: "OmniWM Dwindle resize increment")
        controller.motionPolicy.animationsEnabled = false
        let frame = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let monitor = Monitor(
            id: .init(displayId: 476_000), displayId: 476_000,
            frame: frame, visibleFrame: frame, hasNotch: false, name: "Dwindle resize increment"
        )
        controller.workspaceManager.applyMonitorConfigurationChange([monitor])
        let wsId = try XCTUnwrap(WindowAdmissionTestSupport.workspace(
            named: "1", layoutType: .dwindle, controller: controller
        ))
        _ = controller.workspaceManager.focusWorkspace(named: "1")
        controller.enableDwindleLayout()
        let engine = try XCTUnwrap(controller.dwindleEngine)
        defer { controller.layoutRefreshController.resetState() }

        let first = WindowToken(pid: 1, windowId: 1)
        let second = WindowToken(pid: 2, windowId: 2)
        controller.workspaceManager.withEngineMutationScope {
            _ = engine.addWindow(token: first, to: wsId, activeWindowFrame: nil)
            _ = engine.addWindow(token: second, to: wsId, activeWindowFrame: nil)
            _ = engine.calculateLayout(for: wsId, screen: frame)
            engine.setSelectedNode(engine.findNode(for: first, in: wsId), in: wsId)
        }
        let root = try XCTUnwrap(engine.root(for: wsId))
        let actions = controller.dwindleLayoutHandler
        let initial = engine.settings.ratioToFraction(engine.settings.defaultSplitRatio)
        let customPercent = 12
        let custom = CGFloat(customPercent) / 100
        let standard = CGFloat(BuiltInSettingsDefaults.dwindleResizeStepPercent) / 100
        func checkFraction(_ expected: CGFloat) throws {
            let ratio = try XCTUnwrap(root.splitRatio)
            XCTAssertEqual(engine.settings.ratioToFraction(ratio), expected, accuracy: CGFloat.ulpOfOne)
        }

        try checkFraction(initial)
        controller.settings.dwindle.resizeStepPercent = customPercent
        XCTAssertTrue(actions.resizeAlongAxisInDwindle(orientation: .horizontal, grow: true))
        try checkFraction(initial + custom)
        XCTAssertTrue(actions.resizeFocusedWindowInDwindle(grow: false))
        try checkFraction(initial)
        XCTAssertTrue(actions.resizeInDirectionInDwindle(direction: .right))
        try checkFraction(initial + custom)
        controller.settings.dwindle.resizeStepPercent = BuiltInSettingsDefaults.dwindleResizeStepPercent
        XCTAssertTrue(actions.resizeAlongAxisInDwindle(orientation: .horizontal, grow: false))
        try checkFraction(initial + custom - standard)
    }
}
