// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class DwindleResizeIncrementTests: XCTestCase {
    func testApplyResolvedSettingsUsesConfiguredResizeStep() throws {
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
        XCTAssertEqual(engine.root(for: wsId)?.splitRatio ?? 0, 1.0, accuracy: 0.0001)

        controller.settings.dwindle.resizeStepPercent = 12
        XCTAssertTrue(controller.dwindleLayoutHandler.resizeAlongAxisInDwindle(orientation: .horizontal, grow: true))
        XCTAssertEqual(engine.settings.resizeStep, 0.24, accuracy: 0.0001)
        XCTAssertEqual(engine.root(for: wsId)?.splitRatio ?? 0, 1.24, accuracy: 0.0001)
    }
}
