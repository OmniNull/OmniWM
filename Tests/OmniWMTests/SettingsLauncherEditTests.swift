// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsLauncherEditTests: XCTestCase {
    func testShellAndProgramUndoSurvivesAnUnrelatedEntryEdit() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsLauncher")
        defer { fixture.close() }
        let context = fixture.context()
        let settings = fixture.settings
        settings.launcher.shell = .fish
        settings.launcher.shellExecutable = "/opt/homebrew/bin/fish"
        let before = settings.launcher
        guard case let .choice(shell, labels) = context.value(of: .launcherShell) else {
            return XCTFail("Missing launcher shell")
        }
        context.choose(try XCTUnwrap(labels.firstIndex(of: LauncherShell.zsh.title)), in: shell)
        XCTAssertEqual(settings.launcher.shell, .zsh)
        XCTAssertTrue(settings.launcher.shellExecutable.isEmpty)
        let entry = LauncherEntry()
        settings.launcher.entries.append(entry)
        fixture.undo.undo()
        XCTAssertEqual(settings.launcher.entries, before.entries + [entry])
        XCTAssertEqual(settings.launcher.shell, before.shell)
        XCTAssertEqual(settings.launcher.shellExecutable, before.shellExecutable)
    }

    func testAnUnfinishedProgramCannotOverrideAnotherShell() {
        let fixture = SettingsControlFixture(prefix: "SettingsLauncher")
        defer { fixture.close() }
        let context = fixture.context()
        let settings = fixture.settings
        settings.launcher.shell = .fish
        let executable = context.launcherExecutable
        settings.launcher.shell = .zsh
        context.commit("/opt/homebrew/bin/fish", to: executable)
        XCTAssertTrue(settings.launcher.shellExecutable.isEmpty)
        XCTAssertNil(fixture.undo.current)
    }

    func testLeavingTheShellFieldAppliesTheProgram() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsLauncher")
        defer { fixture.close() }
        let original = fixture.settings.launcher.shellExecutable
        let host = SettingsControlHost(SettingsShellProgram(context: fixture.context()))
        defer { host.close() }
        let program = "/opt/homebrew/bin/fish"
        try host.type(program, into: XCTUnwrap(host.numberFields.first))
        host.view.layoutSubtreeIfNeeded()
        host.finishTyping()
        XCTAssertEqual(fixture.settings.launcher.shellExecutable, program)
        fixture.undo.undo()
        XCTAssertEqual(fixture.settings.launcher.shellExecutable, original)
    }
}
