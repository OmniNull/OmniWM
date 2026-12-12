// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
extension ShellDesktopEditorTests {
    private enum Staged {
        static let widget = "vpn"
        static let style = "plain"
        static let key = ShellEditorDraft.Key.options(widget)
        static let defaultSize = 17
        static let styleSize = 23
        static let savedSize = 29
        static let changedSize = 31
        static let defaultLabel = "VPN"
        static let savedLabel = "Home"
        static let changedLabel = "Work"
        static let labelLimit = 8
        static let host = "h"
        static let note = "Hi"
        static let interval = ShellWidgetDeclaration.maximumInterval
    }

    func testSavingStagedComponentOptionsWritesThemInOneBatch() async throws {
        let fixture = try await stagedFixture()
        let editor = fixture.editor
        let saves = fixture.saves.count
        stage(editor, size: Staged.changedSize, label: Staged.changedLabel)
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.key }, ["label", "size"])
        XCTAssertEqual(fixture.saves.count, saves)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves + 1)
        XCTAssertNil(editor.draft(Staged.key))
        XCTAssertEqual(editor.values(for: Staged.widget), [
            "size": .number(Double(Staged.changedSize)), "label": .string(Staged.changedLabel),
            "interval": .number(Staged.interval)
        ])
        await editor.beginOptionsDraft(Staged.widget)
        stage(editor, size: Staged.savedSize, label: Staged.savedLabel)
        let left = await editor.request(.widget(nil))
        XCTAssertFalse(left)
        await editor.resolve(.save)
        XCTAssertEqual(fixture.saves.count, saves + 2)
        XCTAssertNil(editor.selectedWidget)
        XCTAssertEqual(editor.values(for: Staged.widget)["size"], .number(Double(Staged.savedSize)))
        XCTAssertEqual(editor.values(for: Staged.widget)["label"], .string(Staged.savedLabel))
    }

    func testCancellingOrSavingAnUnchangedStagedDraftWritesNothing() async throws {
        let fixture = try await stagedFixture()
        let editor = fixture.editor
        let saves = fixture.saves.count
        let bytes = try Data(contentsOf: fixture.shell.appendingPathComponent("shell.luau"))
        stage(editor, size: Staged.changedSize, label: Staged.changedLabel)
        XCTAssertTrue(editor.hasUnsavedChanges)
        editor.cancelDraft(Staged.key)
        XCTAssertNil(editor.draft(Staged.key))
        XCTAssertFalse(editor.hasUnsavedChanges)
        await editor.beginOptionsDraft(Staged.widget)
        stage(editor, size: Staged.changedSize, label: Staged.changedLabel)
        stage(editor, size: Staged.savedSize, label: Staged.savedLabel)
        XCTAssertFalse(editor.hasUnsavedChanges)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertNil(editor.draft(Staged.key))
        XCTAssertEqual(fixture.saves.count, saves)
        XCTAssertEqual(try Data(contentsOf: fixture.shell.appendingPathComponent("shell.luau")), bytes)
    }

    func testResetPreviewsAndSavesTheStyleValuesAndClearsAnUnreadableOverride() async throws {
        let fixture = try await layeredFixture(personal: "size = \(Staged.savedSize), label = { 1 }, ")
        let editor = fixture.editor
        let saves = fixture.saves.count
        let draft = try XCTUnwrap(editor.draft(Staged.key))
        guard case let .options(loaded) = draft.value else { return XCTFail("options draft expected") }
        XCTAssertEqual(loaded.personal, ["size": .value(.number(Double(Staged.savedSize))), "label": .unreadable])
        XCTAssertEqual(loaded.inherited, ["size": .number(Double(Staged.styleSize))])
        editor.resetStagedOptions(Staged.widget)
        guard case let .options(reset)? = editor.draft(Staged.key)?.value else { return XCTFail("staged reset") }
        XCTAssertEqual(reset.value("size"), .number(Double(Staged.styleSize)))
        XCTAssertNil(reset.value("label"))
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.key }, ["label", "size"])
        XCTAssertEqual(fixture.saves.count, saves)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves + 1)
        XCTAssertEqual(editor.values(for: Staged.widget), [
            "size": .number(Double(Staged.styleSize)), "interval": .number(Staged.interval)
        ])
        let personal = try await fixture.configuration.widgetLayers(Staged.widget, profile: Staged.style).personal
        XCTAssertEqual(personal.keys.sorted(), ["interval"])
    }

    func testReturningToAnImplicitValueLeavesNothingToSave() async throws {
        let fixture = try await layeredFixture(personal: "")
        let editor = fixture.editor
        let saves = fixture.saves.count
        stage(editor, size: Staged.changedSize, label: Staged.changedLabel)
        XCTAssertTrue(editor.hasUnsavedChanges)
        stage(editor, size: Staged.styleSize, label: Staged.defaultLabel)
        XCTAssertFalse(editor.hasUnsavedChanges)
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.isEmpty, true)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves)
    }

    func testEditingAnOverrideBackToTheStyleValueStagesItsDeletion() async throws {
        let fixture = try await layeredFixture(personal: "size = \(Staged.savedSize), ")
        let editor = fixture.editor
        editor.stageOption(Staged.widget, key: "size", value: .number(Double(Staged.styleSize)))
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.key }, ["size"])
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.value }, [nil])
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(editor.values(for: Staged.widget)["size"], .number(Double(Staged.styleSize)))
        let personal = try await fixture.configuration.widgetLayers(Staged.widget, profile: Staged.style).personal
        XCTAssertEqual(personal.keys.sorted(), ["interval"])
    }

    func testAnUntouchedOverrideThatMatchesTheStyleValueStays() async throws {
        let fixture = try await layeredFixture(personal: "size = \(Staged.styleSize), ")
        let editor = fixture.editor
        let saves = fixture.saves.count
        editor.stageOption(Staged.widget, key: "size", value: .number(Double(Staged.changedSize)))
        editor.stageOption(Staged.widget, key: "size", value: .number(Double(Staged.styleSize)))
        XCTAssertFalse(editor.hasUnsavedChanges)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves)
        let personal = try await fixture.configuration.widgetLayers(Staged.widget, profile: Staged.style).personal
        XCTAssertEqual(personal.keys.sorted(), ["interval", "size"])
    }

    func testResetInTheInspectorStagesDeletionsForPopulatedFieldsWithoutDefaults() async throws {
        let fixture = try await layeredFixture(personal: "note = \"\(Staged.note)\", hosts = { \"\(Staged.host)\" }, ")
        let editor = fixture.editor
        let options = try XCTUnwrap(editor.schema(for: Staged.widget)?.options)
        let window = hosted(ShellDesktopStagedOptions(editor: editor, widget: Staged.widget, options: options))
        defer { window.close() }
        editor.resetStagedOptions(Staged.widget)
        redraw(window)
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.key }, ["hosts", "note"])
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.map { $0.value }, [nil, nil])
    }

    func testACancelledOptionsLoadInstallsNoDraftAndReportsNoError() async throws {
        let fixture = try await stagedFixture()
        let editor = fixture.editor
        editor.cancelDraft(Staged.key)
        for failing in [false, true] {
            let gate = Gate()
            let writer = ShellIslandConfigWriter(shellDirectory: fixture.shell, reloadReady: {})
            fixture.configuration.writer = writer
            let held = Task { try await writer.perform { _ in gate.block() } }
            await gate.wait()
            if failing {
                try Data("return {".utf8).write(to: fixture.shell.appendingPathComponent("shell.luau"))
            }
            let load = Task { await editor.beginOptionsDraft(Staged.widget) }
            load.cancel()
            gate.finish()
            try await held.value
            await load.value
            XCTAssertNil(editor.draft(Staged.key), "failing read: \(failing)")
            XCTAssertNil(editor.problem, "failing read: \(failing)")
        }
    }

    func testAListWithATrailingNewlineAtTheLimitSavesTheSameWayFromBothSaveButtons() async throws {
        let fixture = try await stagedFixture()
        let editor = fixture.editor
        let options = try XCTUnwrap(editor.schema(for: Staged.widget)?.options)
        let full = Array(repeating: Staged.host, count: ShellComponentOption.listLimit)
        editor.stageOption(Staged.widget, key: "hosts", value: .strings(full + [""]))
        XCTAssertEqual(editor.draft(Staged.key)?.optionChanges.first { $0.key == "hosts" }?.value, .strings(full))
        XCTAssertEqual(editor.draft(Staged.key)?.accepts(options), true)
        _ = await editor.request(.widget(nil))
        await editor.resolve(.save)
        XCTAssertNil(editor.selectedWidget)
        XCTAssertEqual(editor.values(for: Staged.widget)["hosts"], .strings(full))
        let selected = await editor.selectWidget(Staged.widget)
        XCTAssertTrue(selected)
        await editor.beginOptionsDraft(Staged.widget)
        editor.stageOption(Staged.widget, key: "hosts", value: .strings(full + [Staged.host]))
        XCTAssertEqual(editor.draft(Staged.key)?.accepts(options), false)
        _ = await editor.request(.widget(nil))
        await editor.resolve(.save)
        XCTAssertEqual(editor.selectedWidget, Staged.widget)
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertEqual(editor.values(for: Staged.widget)["hosts"], .strings(full))
    }

    func testAnInvalidStagedOptionShowsItsErrorAndWritesNothing() async throws {
        let fixture = try await stagedFixture()
        let editor = fixture.editor
        let saves = fixture.saves.count
        let bytes = try Data(contentsOf: fixture.shell.appendingPathComponent("shell.luau"))
        let limit = try XCTUnwrap(editor.schema(for: Staged.widget)?.options["label"]?.maxLength)
        stage(editor, size: Staged.changedSize, label: String(repeating: "W", count: limit + 1))
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertFalse(saved)
        XCTAssertEqual(editor.draft(Staged.key)?.error, "Invalid setting label for \(Staged.widget)")
        XCTAssertTrue(editor.hasUnsavedChanges)
        XCTAssertEqual(fixture.saves.count, saves)
        XCTAssertEqual(try Data(contentsOf: fixture.shell.appendingPathComponent("shell.luau")), bytes)
    }

    func testAddWidgetOptionsStageAndSaveAnUnplacedComponentWithoutPlacingIt() async throws {
        let fixture = try await stagedFixture(placed: false)
        let editor = fixture.editor
        let saves = fixture.saves.count
        XCTAssertEqual(editor.layout?.addable.first { $0.name == Staged.widget }?.isBarComponent, true)
        let opened = await editor.showOptions(Staged.widget)
        XCTAssertTrue(opened)
        XCTAssertEqual(editor.selectedWidget, Staged.widget)
        XCTAssertEqual(editor.schema(for: Staged.widget)?.options.keys.sorted(), ["hosts", "label", "note", "size"])
        await editor.beginOptionsDraft(Staged.widget)
        guard case let .options(loaded)? = editor.draft(Staged.key)?.value else { return XCTFail("options draft") }
        XCTAssertEqual(loaded.value("size"), .number(Double(Staged.savedSize)))
        stage(editor, size: Staged.changedSize, label: Staged.savedLabel)
        let saved = await editor.saveDraft(Staged.key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves + 1)
        XCTAssertEqual(editor.values(for: Staged.widget)["size"], .number(Double(Staged.changedSize)))
        XCTAssertNil(editor.layout?.lane(of: Staged.widget))
    }

    func testASlottedComponentStagesAndSavesItsOwnOptions() async throws {
        let fixture = try await fixture()
        try installComponent(in: fixture.shell)
        let slot = "\(Staged.widget)@2"
        try Data("""
        return {
            profile = "default",
            profiles = {
                lake = {
                    trailing = { "\(Staged.widget)", "\(slot)" },
                    widgets = { \(Staged.widget) = { size = \(Staged.savedSize) } },
                },
            },
        }
        """.utf8).write(to: fixture.shell.appendingPathComponent("shell.luau"))
        try await fixture.configuration.refresh()
        await fixture.editor.reload()
        let editor = fixture.editor
        XCTAssertEqual(editor.layout?.lane(of: slot), .trailing)
        XCTAssertEqual(editor.componentOptions(for: slot)?.keys.sorted(), ["hosts", "label", "note", "size"])
        let selected = await editor.selectWidget(slot)
        XCTAssertTrue(selected)
        await editor.beginOptionsDraft(slot)
        let key = ShellEditorDraft.Key.options(slot)
        XCTAssertNotNil(editor.draft(key))
        editor.stageOption(slot, key: "size", value: .number(Double(Staged.changedSize)))
        let saves = fixture.saves.count
        let saved = await editor.saveDraft(key)
        XCTAssertTrue(saved)
        XCTAssertEqual(fixture.saves.count, saves + 1)
        XCTAssertEqual(editor.values(for: slot)["size"], .number(Double(Staged.changedSize)))
        XCTAssertEqual(editor.values(for: Staged.widget)["size"], .number(Double(Staged.savedSize)))
    }

    private func hosted(_ content: some View) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Form { content }.formStyle(.grouped))
        redraw(window)
        return window
    }

    private func redraw(_ window: NSWindow) {
        NSApp.updateWindows()
        window.contentView?.layoutSubtreeIfNeeded()
        window.display()
    }

    private func stage(_ editor: ShellDesktopEditor, size: Int, label: String) {
        editor.stageOption(Staged.widget, key: "size", value: .number(Double(size)))
        editor.stageOption(Staged.widget, key: "label", value: .string(label))
    }

    private func installComponent(in shell: URL) throws {
        let folder = shell.appendingPathComponent("widgets/\(Staged.widget)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
        return {views={'bar'},options={size={type='number',default=\(Staged.defaultSize)},
            label={type='string',default='\(Staged.defaultLabel)',maxLength=\(Staged.labelLimit)},
            hosts={type='strings'},note={type='string'}}}
        """.utf8).write(to: folder.appendingPathComponent(ShellComponentCatalog.manifestName))
        try Data("return {views={bar=function() return ui.box{} end}}".utf8)
            .write(to: folder.appendingPathComponent(ShellComponentCatalog.sourceName))
    }

    private func stagedFixture(placed: Bool = true) async throws -> Fixture {
        let fixture = try await fixture()
        try installComponent(in: fixture.shell)
        try Data("""
        return {
            profile = "default",
            profiles = {
                lake = {
                    \(placed ? "trailing = { \"\(Staged.widget)\" }," : "")
                    widgets = { \(Staged.widget) = {
                        size = \(Staged.savedSize), label = "\(Staged.savedLabel)", interval = \(Staged.interval),
                    } },
                },
            },
        }
        """.utf8).write(to: fixture.shell.appendingPathComponent("shell.luau"))
        try await fixture.configuration.refresh()
        await fixture.editor.reload()
        XCTAssertEqual(fixture.editor.layout?.lane(of: Staged.widget), placed ? .trailing : nil)
        if placed {
            let selected = await fixture.editor.selectWidget(Staged.widget)
            XCTAssertTrue(selected)
            await fixture.editor.beginOptionsDraft(Staged.widget)
            XCTAssertNotNil(fixture.editor.draft(Staged.key))
        }
        return fixture
    }

    private func layeredFixture(personal: String) async throws -> Fixture {
        let fixture = try await fixture()
        try installComponent(in: fixture.shell)
        let style = fixture.shell.appendingPathComponent(Staged.style, isDirectory: true)
        try FileManager.default.createDirectory(at: style, withIntermediateDirectories: true)
        try Data("""
        return { trailing = { "\(Staged.widget)" }, widgets = { \(Staged.widget) = { size = \(Staged.styleSize) } } }
        """.utf8).write(to: style.appendingPathComponent("shell.luau"))
        try Data("""
        return {
            profile = "default",
            profiles = {
                \(Staged.style) = { widgets = { \(Staged.widget) = { \(personal)interval = \(Staged.interval) } } },
            },
        }
        """.utf8).write(to: fixture.shell.appendingPathComponent("shell.luau"))
        try await fixture.configuration.refresh()
        let styled = await fixture.editor.selectStyle(Staged.style)
        XCTAssertTrue(styled)
        let selected = await fixture.editor.selectWidget(Staged.widget)
        XCTAssertTrue(selected)
        await fixture.editor.beginOptionsDraft(Staged.widget)
        XCTAssertNotNil(fixture.editor.draft(Staged.key))
        return fixture
    }
}
