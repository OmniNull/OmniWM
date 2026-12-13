// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellDesktopEditorTests: XCTestCase {
    func testPreviewedStyleWritesOnlyTheSelectedProfile() async throws {
        let fixture = try await fixture()
        let before = try document(fixture)
        let active = fixture.configuration.config
        fixture.editor.set(58, key: "height")
        await fixture.saves.wait(1)
        fixture.editor.setWidget(.bool(false), widget: "clock", key: "date")
        await fixture.saves.wait(2)
        fixture.editor.selectScheme(.vibrant)
        await fixture.saves.wait(3)
        let selected = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertEqual(selected.barOverride?.settings.height, 58)
        XCTAssertEqual(ShellWidgetSettingsModel.values(widget: "clock", config: selected)["date"], .bool(false))
        XCTAssertEqual(selected.wallpaperScheme, .vibrant)
        XCTAssertEqual(outsideLake(try document(fixture)), outsideLake(before))
        XCTAssertEqual(fixture.configuration.config, active)
        XCTAssertEqual(fixture.editor.scope, .previewing(active: "default"))
        XCTAssertNil(fixture.editor.status(for: "clock"))
    }

    func testBarResetDrainsContinuousValuesBeforeRemovingTheOverride() async throws {
        let fixture = try await fixture()
        let gate = Gate()
        let writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, reloadReady: {})
        fixture.configuration.writer = writer
        let held = Task { try await writer.perform { _ in gate.block() } }
        await gate.wait()
        defer { gate.finish() }
        fixture.editor.set(51, key: "height", continuous: true)
        await waitForSaving(fixture.configuration)
        fixture.editor.set(62, key: "height", continuous: true)
        fixture.editor.reset()
        XCTAssertEqual(fixture.editor.pending(fixture.editor.barTarget("height"), as: Int?.self) ?? nil, 62)
        XCTAssertEqual(fixture.saves.count, 0)
        gate.finish()
        try await held.value
        await fixture.saves.wait(3)
        let drained = await fixture.editor.writes.drain()
        XCTAssertTrue(drained)
        let current = try document(fixture)
        guard case let .record(profiles)? = current["profiles"],
              case let .record(lake)? = profiles["lake"] else { return XCTFail("Missing Lake profile") }
        XCTAssertNil(lake["workspaceBar"])
        XCTAssertEqual(fixture.configuration.config.profile, "default")
    }

    func testDisplayResetDrainsBothContinuousValuesBeforeRemovingTheOverride() async throws {
        let fixture = try await fixture()
        let gate = Gate()
        let writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, reloadReady: {})
        fixture.configuration.writer = writer
        let held = Task { try await writer.perform { _ in gate.block() } }
        await gate.wait()
        defer { gate.finish() }
        let monitor = display()
        fixture.editor.setDisplay(monitor, key: "height", value: 51, continuous: true) { $0.height = $1 }
        await waitForSaving(fixture.configuration)
        fixture.editor.setDisplay(monitor, key: "height", value: 62, continuous: true) { $0.height = $1 }
        fixture.editor.resetDisplay(monitor)
        XCTAssertEqual(fixture.saves.count, 0)
        gate.finish()
        try await held.value
        await fixture.saves.wait(3)
        let drained = await fixture.editor.writes.drain()
        XCTAssertTrue(drained)
        let config = try await fixture.configuration.previewConfig(profile: "lake")
        XCTAssertTrue(config.barOverride?.monitorOverrides.isEmpty == true)
        XCTAssertEqual(fixture.configuration.config.profile, "default")
    }

    func testUseStyleWaitsForThePendingWriteThenBecomesActive() async throws {
        let fixture = try await fixture()
        let held = HeldWrite()
        fixture.editor.writes.submit(51, for: fixture.editor.barTarget("height"), write: held.write)
        await held.entered.wait(1)
        let entered = Events()
        var completed = false
        let use = Task {
            entered.record()
            let result = await fixture.editor.useStyle()
            completed = true
            return result
        }
        await entered.wait(1)
        XCTAssertFalse(completed)
        XCTAssertEqual(fixture.configuration.config.profile, "default")
        held.finish()
        let changed = await use.value
        XCTAssertTrue(changed)
        XCTAssertEqual(fixture.configuration.config.profile, "lake")
        XCTAssertEqual(fixture.editor.scope, .active)
    }

    func testFailureDuringUseStyleDrainBlocksActivationAndRetainsTheFailure() async throws {
        let fixture = try await fixture()
        let held = HeldWrite()
        let target = fixture.editor.barTarget("height")
        fixture.editor.writes.submit(51, for: target, write: held.write)
        await held.entered.wait(1)
        let entered = Events()
        let use = Task {
            entered.record()
            return await fixture.editor.useStyle()
        }
        await entered.wait(1)
        held.finish(failing: true)
        let changed = await use.value
        XCTAssertFalse(changed)
        XCTAssertEqual(fixture.configuration.config.profile, "default")
        XCTAssertNotNil(fixture.editor.writes.failure(for: target))
        XCTAssertNotNil(fixture.editor.problem)
        XCTAssertTrue(fixture.editor.hasUnsavedChanges)
    }

    func testAlreadyFailedWriteBlocksUseStyleAndSetsTheProblem() async throws {
        let fixture = try await fixture()
        let held = HeldWrite()
        let target = fixture.editor.barTarget("height")
        fixture.editor.writes.submit(51, for: target, write: held.write)
        await held.entered.wait(1)
        held.finish(failing: true)
        let drained = await fixture.editor.writes.drain()
        XCTAssertFalse(drained)
        let changed = await fixture.editor.useStyle()
        XCTAssertFalse(changed)
        XCTAssertEqual(fixture.editor.pendingTransition, .useStyle)
        XCTAssertEqual(fixture.configuration.config.profile, "default")
        XCTAssertNotNil(fixture.editor.writes.failure(for: target))
        XCTAssertNotNil(fixture.editor.problem)
    }

    func testResetRefusesAFailedContinuousValueUntilItIsDiscarded() async throws {
        let fixture = try await fixture()
        let file = fixture.shell.appendingPathComponent("shell.luau")
        let original = try Data(contentsOf: file)
        try Data("[invalid".utf8).write(to: file)
        fixture.editor.set(51, key: "height", continuous: true)
        let drained = await fixture.editor.writes.drain()
        XCTAssertFalse(drained)
        try original.write(to: file)
        let target = fixture.editor.barTarget("height")
        XCTAssertNotNil(fixture.editor.writes.failure(for: target))
        let outcome = Events()
        fixture.configuration.onSave = { _ in outcome.record() }
        observeProblem(fixture.editor, changed: outcome)
        fixture.editor.reset()
        await outcome.wait(1)
        XCTAssertNotNil(fixture.editor.problem)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertNotNil(fixture.editor.writes.failure(for: target))
        fixture.editor.writes.discard(target)
        let nextSave = outcome.count + 1
        fixture.editor.reset()
        await outcome.wait(nextSave)
        let current = try document(fixture)
        guard case let .record(profiles)? = current["profiles"],
              case let .record(lake)? = profiles["lake"] else { return XCTFail("Missing Lake profile") }
        XCTAssertNil(lake["workspaceBar"])
        XCTAssertTrue(fixture.editor.writes.failures.isEmpty)
    }
}

extension ShellDesktopEditorTests {
    func testDisconnectedDisplayRetainsSharedAndSelectedStyleOverridesIndependently() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor
        let uuid = UUID().uuidString, styleID = UUID(), sibling = UUID()
        let url = fixture.shell.appendingPathComponent("shell.luau")
        let siblingSource = "{ id = '\(sibling.uuidString.lowercased())', monitorName = 'Twin', height = thickness() }"
        let source = """
        local function thickness() return 52 end
        return { profile = 'default', profiles = {
          default = { workspaceBar = { height = 31 } },
          lake = { workspaceBar = { height = 45 }, monitorBarOverrides = {
            { id = '\(styleID)', monitorName = 'Twin', monitorDisplayUUID = '\(uuid)', height = 62, yOffset = 13 },
            \(siblingSource),
          } },
        } }
        """
        try Data(source.utf8).write(to: url)
        let shared = MonitorBarSettings(
            monitorName: "Twin",
            monitorDisplayUUID: uuid,
            height: 32,
            inactiveIconOpacity: 0.73
        )
        editor.settings.workspaceBar.monitorOverrides = [shared]
        try await fixture.configuration.refresh()
        await editor.reload()
        editor.refreshMonitors([])
        XCTAssertEqual(editor.displayChoices.count, 2)
        let target = try XCTUnwrap(editor.displayChoices.first { $0.settings(in: [shared]) == shared })
        editor.selectedMonitor = target.id
        XCTAssertNil(editor.previewDisplay)
        let row = try XCTUnwrap(target.settings(in: editor.barOverride?.monitorOverrides ?? []))
        XCTAssertEqual(row.height, 62)
        try await fixture.configuration.resetSavedMonitor(row, key: "height", profile: editor.selectedStyle)
        await editor.reload()
        let updated = try XCTUnwrap(target.settings(in: editor.barOverride?.monitorOverrides ?? []))
        XCTAssertEqual(updated.id, styleID)
        XCTAssertNil(updated.height)
        XCTAssertEqual(updated.yOffset, 13)
        XCTAssertEqual(editor.settings.workspaceBar.monitorOverrides, [shared])
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains(siblingSource))
        let live = Monitor(
            id: .init(displayId: 551),
            displayId: 551,
            frame: .zero,
            visibleFrame: .zero,
            hasNotch: false,
            name: "Renamed",
            displayUUID: uuid
        )
        editor.refreshMonitors([live])
        XCTAssertEqual(editor.monitor, live)
        XCTAssertEqual(editor.barSettings.resolved(for: live).height, 45)
        XCTAssertEqual(editor.barSettings.resolved(for: live).inactiveIconOpacity, 0.73)
        XCTAssertEqual(editor.barSettings.resolved(for: live).yOffset, 13)
        editor.refreshMonitors([])
        editor.resetSharedDisplay(target) { $0.height = nil }
        XCTAssertEqual(editor.settings.workspaceBar.monitorOverrides.first?.inactiveIconOpacity, 0.73)
        try await fixture.configuration.resetSavedMonitor(row, key: nil, profile: editor.selectedStyle)
        await editor.reload()
        XCTAssertEqual(editor.selectedDisplay?.id, target.id)
        XCTAssertNil(target.settings(in: editor.barOverride?.monitorOverrides ?? []))
        editor.resetSharedDisplay(target, change: nil)
        XCTAssertNil(editor.selectedDisplay)
        XCTAssertEqual(editor.displayChoices.count, 1)
        editor.refreshMonitors([live])
        XCTAssertEqual(
            editor.inherited(for: live).inactiveIconOpacity,
            editor.settings.workspaceBar.inactiveIconOpacity
        )
        XCTAssertEqual(fixture.configuration.config.profile, "default")
        XCTAssertTrue(
            try String(contentsOf: url, encoding: .utf8)
                .contains("default = { workspaceBar = { height = 31 } }")
        )
    }

    func testClearingAnInheritedDisplayOverrideKeepsTheStyleFile() async throws {
        let fixture = try await fixture()
        let editor = fixture.editor
        let file = fixture.shell.appendingPathComponent("lake/shell.luau")
        let package = Data("""
        local function offset() return 7 end
        return { monitorBarOverrides = {
            { id = '\(UUID())', monitorName = 'Package Panel', yOffset = offset() },
        } }
        """.utf8)
        try package.write(to: file)
        try await fixture.configuration.refresh()
        await editor.reload()
        editor.refreshMonitors([])
        let display = try XCTUnwrap(editor.displayChoices.first)
        let row = try XCTUnwrap(display.settings(in: editor.barOverride?.monitorOverrides ?? []))
        XCTAssertEqual(row.yOffset, 7)

        try await fixture.configuration.resetSavedMonitor(row, key: "yOffset", profile: editor.selectedStyle)
        await editor.reload()
        XCTAssertTrue(editor.displayChoices.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), package)
        XCTAssertEqual(try document(fixture)["profiles"]?["lake"]?["monitorBarOverrides"], .record([:]))
        XCTAssertEqual(fixture.configuration.config.profile, "default")
    }
}
