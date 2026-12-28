// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class MonitorSetupGuideTests: XCTestCase {
    func testGuideBuildsAtMinimumSettingsWindowSize() {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = SettingsStore(
            persistence: SettingsFilePersistence(directory: root.appendingPathComponent("config")),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state"),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
        let controller = WMController(settings: settings)
        let monitors = [
            monitor(id: 1, frame: CGRect(x: 0, y: 0, width: 1600, height: 900)),
            monitor(id: 2, frame: CGRect(x: 1600, y: 0, width: 1200, height: 700))
        ]
        let hostingView = NSHostingView(rootView: MonitorSetupGuide(
            settings: settings,
            controller: controller,
            monitors: monitors,
            onFinish: {},
            onSkip: {}
        ))

        hostingView.frame = CGRect(x: 0, y: 0, width: 760, height: 560)
        hostingView.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(hostingView.fittingSize.width, 0)
        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)
    }

    func testIdentificationOverlayCleanupIsIdempotent() {
        let controller = MonitorIdentificationOverlayController()

        controller.hide()
        controller.hide()

        XCTAssertEqual(controller.visibleCount, 0)
    }

    private func monitor(id: CGDirectDisplayID, frame: CGRect) -> Monitor {
        Monitor(
            id: .init(displayId: id),
            displayId: id,
            frame: frame,
            visibleFrame: frame,
            hasNotch: false,
            name: "Display \(id)",
            displayUUID: String(format: "00000000-0000-4000-8000-%012d", id)
        )
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("omniwm-monitor-setup-\(UUID().uuidString)", isDirectory: true)
    }
}
