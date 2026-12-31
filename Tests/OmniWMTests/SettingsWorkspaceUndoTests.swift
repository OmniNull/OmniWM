// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import ApplicationServices
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class SettingsWorkspaceUndoTests: XCTestCase {
    private func fixture() -> SettingsControlFixture {
        let fixture = SettingsControlFixture(prefix: "SettingsWorkspaceUndo", displays: ["Desk", "Side"])
        addTeardownBlock { @MainActor in fixture.close() }
        return fixture
    }

    func testUndoDeletionRestoresTheShortcutAndAllWindowAssignmentTogether() throws {
        let fixture = fixture()
        let settings = fixture.settings
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = editor.add(on: nil)
        let shortcut = try XCTUnwrap(ActionCatalog.workspaceNumberSpecs(forWorkspaceNumber: workspace.sortOrder).first)
        let binding = KeyBinding(keyCode: UInt32(kVK_ANSI_0), modifiers: UInt32(optionKey))
        settings.updateBinding(for: shortcut.id, newBinding: binding)
        let rules = [AppRule(
            bundleId: "org.example.app", assignToWorkspace: workspace.name, assignToWorkspaceForAllWindows: true
        )]
        settings.appRules = rules
        var registered: HotkeyTrigger?
        settings.onDynamicHotkeysChanged = { [weak settings] in
            registered = settings?.hotkeyBindings.first { $0.id == shortcut.id }?.binding
        }
        editor.delete(workspace)
        XCTAssertFalse(settings.hotkeyBindings.contains { $0.id == shortcut.id })
        let cleared = try XCTUnwrap(settings.appRules.first)
        XCTAssertNil(cleared.assignToWorkspace)
        XCTAssertNil(cleared.assignToWorkspaceForAllWindows)
        fixture.undo.undo()
        XCTAssertTrue(editor.workspaces.contains(workspace))
        XCTAssertEqual(settings.appRules, rules)
        XCTAssertEqual(settings.hotkeyBindings.first { $0.id == shortcut.id }?.binding, .chord(binding))
        XCTAssertEqual(registered, .chord(binding))
    }

    func testUndoDeletionCannotReplaceANewerRule() throws {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = try XCTUnwrap(editor.workspaces.last)
        let assigned = AppRule(bundleId: "org.example.app", assignToWorkspace: workspace.name)
        fixture.settings.appRules = [assigned]
        editor.delete(workspace)
        var changed = assigned
        changed.assignToWorkspace = try XCTUnwrap(editor.workspaces.first).name
        fixture.settings.appRules = [changed]
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.appRules, [changed])
    }

    func testAddingCannotBeUndoneOnceTheWorkspaceHasWindows() throws {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = editor.add(on: nil)
        let manager = fixture.controller.workspaceManager
        let id = try XCTUnwrap(manager.workspaceId(named: workspace.name))
        let pid = ProcessInfo.processInfo.processIdentifier
        let windowID = workspace.sortOrder
        manager.addWindow(
            AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowID),
            pid: pid, windowId: windowID, to: id, mode: .tiling
        )
        XCTAssertFalse(editor.canDelete(workspace))
        XCTAssertNil(fixture.undo.current)
        fixture.undo.undo()
        XCTAssertTrue(editor.workspaces.contains(workspace))
    }

    func testCommittingTheNameAfterMovingKeepsTheMove() throws {
        let fixture = fixture()
        let editor = SettingsWorkspaceEditor(context: fixture.context())
        let workspace = try XCTUnwrap(editor.workspaces.first)
        let side = try XCTUnwrap(fixture.monitors.last)
        let name = "My desk"
        editor.move(workspace.id, to: side, among: fixture.monitors)
        editor.rename(workspace, to: name)
        let updated = try XCTUnwrap(editor.workspaces.first)
        XCTAssertEqual(updated.displayName, name)
        XCTAssertEqual(updated.monitorAssignment, .specificDisplay(OutputId(from: side)))
        fixture.undo.undo()
        XCTAssertEqual(editor.workspaces.first?.displayName, workspace.displayName)
        XCTAssertEqual(editor.workspaces.first?.monitorAssignment, updated.monitorAssignment)
    }
}
