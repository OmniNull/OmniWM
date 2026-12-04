// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class WorkspaceBarNotchModeSettingsTests: XCTestCase {
    func testNotchModeRoundTrips() throws {
        XCTAssertEqual(SettingsExport.defaults().workspaceBar.notchMode, .moveBelowMenuBar)

        var export = SettingsExport.defaults()
        export.workspaceBar.notchMode = .splitActiveLeft
        export.workspaceBar.notchActiveZoneWidth = 220
        let data = try SettingsLuauDocument.initialSource(export)
        let source = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(source.contains("notchMode = \"splitActiveLeft\""))
        XCTAssertTrue(source.contains("notchActiveZoneWidth = 220"))
        let decoded = try SettingsLuauFixture.decode(data)
        XCTAssertEqual(decoded.workspaceBar.notchMode, .splitActiveLeft)
        XCTAssertEqual(decoded.workspaceBar.notchActiveZoneWidth, 220)
    }

    func testMonitorOverrideNotchModeRoundTrips() throws {
        var export = SettingsExport.defaults()
        export.monitorBarSettings = [
            MonitorBarSettings(
                monitorName: "Built-in",
                notchMode: .splitActiveRight,
                notchActiveZoneWidth: 240
            ),
            MonitorBarSettings(monitorName: "External")
        ]
        let data = try SettingsLuauDocument.initialSource(export)

        let decoded = try SettingsLuauFixture.decode(data)
        XCTAssertEqual(decoded.monitorBarSettings.count, 2)
        XCTAssertEqual(decoded.monitorBarSettings[0].notchMode, .splitActiveRight)
        XCTAssertEqual(decoded.monitorBarSettings[0].notchActiveZoneWidth, 240)
        XCTAssertNil(decoded.monitorBarSettings[1].notchMode)
        XCTAssertNil(decoded.monitorBarSettings[1].notchActiveZoneWidth)
    }

    @MainActor
    func testApplyExportClampsNotchActiveZoneWidth() {
        let settings = makeSettingsStore()

        var export = SettingsExport.defaults()
        export.workspaceBar.notchMode = .rightOfNotch
        export.workspaceBar.notchActiveZoneWidth = 12
        settings.applyExport(export)
        XCTAssertEqual(settings.workspaceBar.notchActiveZoneWidth, 100)
        XCTAssertEqual(settings.workspaceBar.notchMode, .rightOfNotch)
        XCTAssertEqual(settings.workspaceBar.export().notchMode, .rightOfNotch)

        export.workspaceBar.notchActiveZoneWidth = 9999
        settings.applyExport(export)
        XCTAssertEqual(settings.workspaceBar.notchActiveZoneWidth, 400)
    }

    @MainActor
    func testResolvedBarSettingsMergesNotchOverrides() {
        let settings = makeSettingsStore()
        settings.workspaceBar.notchMode = .splitActiveLeft
        settings.workspaceBar.notchActiveZoneWidth = 180
        let monitor = Monitor(
            id: .init(displayId: 7),
            displayId: 7,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
            hasNotch: true,
            name: "Built-in"
        )

        let global = settings.workspaceBar.resolved(for: monitor)
        XCTAssertEqual(global.notchMode, .splitActiveLeft)
        XCTAssertEqual(global.notchActiveZoneWidth, 180)

        settings.workspaceBar.update(
            MonitorBarSettings(
                monitorName: "Built-in",
                monitorDisplayId: 7,
                notchMode: .off,
                notchActiveZoneWidth: 300
            ),
            for: monitor
        )

        let resolved = settings.workspaceBar.resolved(for: monitor)
        XCTAssertEqual(resolved.notchMode, .off)
        XCTAssertEqual(resolved.notchActiveZoneWidth, 300)
    }

    func testFillWidthRoundTripsAsAutoOrPoints() throws {
        let width = 616.0
        var export = SettingsExport.defaults()
        XCTAssertNil(export.workspaceBar.fillLeftOfNotchWidth)
        export.workspaceBar.fillLeftOfNotchWidth = .points(width)
        export.monitorBarSettings = [
            MonitorBarSettings(monitorName: "Built-in", fillLeftOfNotchWidth: .auto),
            MonitorBarSettings(monitorName: "External")
        ]
        let data = try SettingsLuauDocument.initialSource(export)
        let source = String(decoding: data, as: UTF8.self)

        XCTAssertTrue(source.contains("fillLeftOfNotchWidth = \(Int(width))"))
        XCTAssertTrue(source.contains("fillLeftOfNotchWidth = \"auto\""))
        let decoded = try SettingsLuauFixture.decode(data)
        XCTAssertEqual(decoded.workspaceBar.fillLeftOfNotchWidth, .points(width))
        XCTAssertEqual(decoded.monitorBarSettings[0].fillLeftOfNotchWidth, .auto)
        XCTAssertEqual(decoded.monitorBarSettings[0].overriddenKeys, ["fillLeftOfNotchWidth"])
        XCTAssertNil(decoded.monitorBarSettings[1].fillLeftOfNotchWidth)
    }

    func testFillWidthRejectsNonPositiveAndUnknownValues() throws {
        let width = 616.0
        var export = SettingsExport.defaults()
        export.workspaceBar.fillLeftOfNotchWidth = .points(width)
        let source = try String(decoding: SettingsLuauDocument.initialSource(export), as: UTF8.self)
        let valid = "fillLeftOfNotchWidth = \(Int(width))"
        XCTAssertTrue(source.contains(valid))

        for invalid in ["0", "-\(Int(width))", "\"wide\"", "true"] {
            let replaced = source.replacingOccurrences(of: valid, with: "fillLeftOfNotchWidth = \(invalid)")
            XCTAssertThrowsError(try SettingsLuauFixture.decode(Data(replaced.utf8)), invalid)
        }
    }

    @MainActor
    func testFillWidthResolvesThroughDisplayOverrides() {
        let width = 616.0
        let settings = makeSettingsStore()
        settings.workspaceBar.fillLeftOfNotchWidth = .points(width)
        let builtIn = Monitor(
            id: .init(displayId: 7),
            displayId: 7,
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
            hasNotch: true,
            name: "Built-in"
        )
        let external = Monitor(
            id: .init(displayId: 8),
            displayId: 8,
            frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
            visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415),
            hasNotch: false,
            name: "External"
        )
        settings.workspaceBar.update(
            MonitorBarSettings(monitorName: "Built-in", monitorDisplayId: 7, fillLeftOfNotchWidth: .auto),
            for: builtIn
        )

        XCTAssertEqual(settings.workspaceBar.resolved(for: builtIn).fillLeftOfNotchWidth, .auto)
        XCTAssertEqual(settings.workspaceBar.resolved(for: external).fillLeftOfNotchWidth, .points(width))
        XCTAssertEqual(settings.workspaceBar.export().fillLeftOfNotchWidth, .points(width))
    }

    @MainActor
    private func makeSettingsStore() -> SettingsStore {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMNotchModeTests-\(UUID().uuidString)", isDirectory: true)
        return SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config", isDirectory: true),
                startWatching: false,
                deferSaves: false
            ),
            runtimeState: RuntimeStateStore(
                directory: root.appendingPathComponent("state", isDirectory: true),
                deferSaves: false
            ),
            autosaveEnabled: false
        )
    }
}
