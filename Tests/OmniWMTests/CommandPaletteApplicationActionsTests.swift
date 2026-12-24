// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteApplicationActionsTests: XCTestCase {
    private final class Recorder {
        var submissions: [(
            Int,
            @MainActor (Int, [LauncherSection<LauncherApplicationResult>], [LauncherChip]) -> Void
        )] = []
        var opened: [URL] = []
        var revealed: [URL] = []
        var copiedFiles: [[URL]] = []
        var copiedText: [String] = []
        var windowApplication: LauncherApplicationResult?
        var windowLookups = 0
    }

    private let apps = [
        LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: "/Applications/Alpha.app"),
            bundleIdentifier: "org.example.alpha", displayName: "Alpha"
        ),
        LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: "/Applications/Alpine.app"),
            bundleIdentifier: nil, displayName: "Alpine"
        )
    ]

    private func fixture(_ recorder: Recorder, unified: Bool = false) -> CommandPaletteFocusFixture {
        let fixture = CommandPaletteFocusFixture(initialMode: .applications) { environment in
            environment.submitApplicationSearch = { _, _, _, generation, publish in
                recorder.submissions.append((generation, publish))
            }
            environment.stopApplicationSearch = {}
            environment.runningApplicationForResult = { _ in nil }
            environment.windowApplicationForPID = { _ in
                recorder.windowLookups += 1
                return recorder.windowApplication
            }
            environment.openApplication = { url, _ in recorder.opened.append(url) }
            environment.revealInFinder = { recorder.revealed.append($0) }
            environment.copyFiles = { recorder.copiedFiles.append($0) }
            environment.copyText = { recorder.copiedText.append($0) }
        }
        fixture.controller.settings.commandPalette.unifiedSearch = unified
        fixture.controller.settings.commandPalette.searchedModes = [.applications]
        return fixture
    }

    private func publish(_ recorder: Recorder, items: [LauncherApplicationResult]) throws {
        let (generation, publish) = try XCTUnwrap(recorder.submissions.last)
        publish(generation, [LauncherSection(id: .results, title: "Applications", items: items)], [])
    }

    private func data(_ fixture: CommandPaletteFocusFixture) -> ShellCommandPaletteData {
        fixture.palette.shellData(size: CGSize(width: CommandPalettePanel.width, height: 4000))
    }

    private func shortcut(_ fixture: CommandPaletteFocusFixture, _ action: PaletteShortcut) throws {
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(action)))
    }

    private func key(_ fixture: CommandPaletteFocusFixture, _ code: Int, _ characters: String = "") throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: UInt16(code)
        ))
        XCTAssertTrue(fixture.palette.handleKeyDown(event))
    }

    private func type(_ text: String, in fixture: CommandPaletteFocusFixture) throws {
        fixture.palette.publishShellData()
        try fixture.insertText(text)
    }

    private func selectWindow(_ fixture: CommandPaletteFocusFixture, recorder: Recorder) throws -> WindowToken {
        _ = try fixture.show()
        try type("Alpha", in: fixture)
        let token = WindowToken(pid: 92_011, windowId: 1)
        fixture.palette.windows = [
            CommandPaletteWindowItem(
                id: token, handle: WindowHandle(id: token), title: "Alpha document", appName: "Alpha",
                workspaceName: "1", isAppHidden: false, markNames: [], bundleIdentifier: apps[0].bundleIdentifier
            )
        ]
        let selection = CommandPaletteSelectionID.window(token)
        fixture.palette.unifiedResults = .init(groups: [.init(mode: .windows, rows: [selection], hasMore: false)])
        fixture.palette.highlightUnifiedRow(selection)
        recorder.windowApplication = apps[0]
        return token
    }

    func testWindowActionsPreserveSelectionAndUseOwningApplication() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder, unified: true)
        defer { fixture.cleanup() }
        let token = try selectWindow(fixture, recorder: recorder)
        let row = try XCTUnwrap(data(fixture).rows.first { $0.id == CommandPaletteController.shellRowID(token) })
        XCTAssertTrue(row.hint == "Actions" || row.badges.contains { $0.text.contains("Actions") })
        try shortcut(fixture, .applicationActions)
        XCTAssertTrue(data(fixture).rows.contains { $0.title == "Copy Path" })
        try type("copy", in: fixture)
        try key(fixture, kVK_Escape, "\u{1b}")
        XCTAssertEqual(fixture.palette.selectedItemID, .window(token))
        XCTAssertEqual(fixture.palette.searchText, "Alpha")
        try shortcut(fixture, .applicationActions)
        try type("Copy Path", in: fixture)
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.copiedText, [apps[0].bundleURL.path])
    }

    func testWindowHintReusesSnapshotButOpeningAndExecutingRecheckTheApp() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder, unified: true)
        defer { fixture.cleanup() }
        _ = try selectWindow(fixture, recorder: recorder)
        _ = data(fixture)
        let initial = recorder.windowLookups
        _ = data(fixture)
        XCTAssertEqual(recorder.windowLookups, initial)
        try shortcut(fixture, .applicationActions)
        XCTAssertEqual(recorder.windowLookups, initial + 1)
        let actions = data(fixture).rows
        XCTAssertFalse(actions.contains { $0.title.contains("Uninstall") })
        let copy = try XCTUnwrap(actions.first { $0.title == "Copy Path" })
        try type("bundle", in: fixture)
        fixture.palette.performApplicationAction(id: copy.id)
        XCTAssertTrue(recorder.copiedText.isEmpty)
        XCTAssertEqual(recorder.windowLookups, initial + 1)
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.windowLookups, initial + 2)
        XCTAssertEqual(recorder.copiedText, [try XCTUnwrap(apps[0].bundleIdentifier)])
    }

    func testWindowActionsRejectMismatchedOrChangedApplication() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder, unified: true)
        defer { fixture.cleanup() }
        _ = try selectWindow(fixture, recorder: recorder)
        recorder.windowApplication = LauncherApplicationResult(
            bundleURL: apps[0].bundleURL, bundleIdentifier: "different.bundle", displayName: "Alpha"
        )
        try shortcut(fixture, .applicationActions)
        XCTAssertNil(fixture.palette.applicationActions)

        recorder.windowApplication = apps[0]
        try shortcut(fixture, .applicationActions)
        XCTAssertNotNil(fixture.palette.applicationActions)
        recorder.windowApplication = LauncherApplicationResult(
            bundleURL: apps[1].bundleURL, bundleIdentifier: apps[0].bundleIdentifier, displayName: "Alpha"
        )
        fixture.palette.performApplicationAction()
        XCTAssertTrue(recorder.opened.isEmpty)
        XCTAssertTrue(fixture.palette.isVisible)
        recorder.windowApplication = nil
        fixture.palette.performApplicationAction()
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testWindowHintKeepsSummonShortcutVisible() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder, unified: true)
        defer { fixture.cleanup() }
        let token = try selectWindow(fixture, recorder: recorder)
        var row = try XCTUnwrap(fixture.palette.shellUnifiedRow(.window(token)))
        row.hint = "Summon Right"
        row.hintShortcut = "⇧↩"
        fixture.palette.addWindowApplicationActionsHint(for: token, to: &row)
        XCTAssertEqual(row.hint, "Summon Right")
        XCTAssertEqual(row.hintShortcut, "⇧↩")
        XCTAssertTrue(row.badges.contains { $0.text.contains("Actions") })
    }

    func testWindowOpenAndRevealActionsUseApplicationPath() throws {
        for reveal in [false, true] {
            let recorder = Recorder()
            let fixture = fixture(recorder, unified: true)
            defer { fixture.cleanup() }
            _ = try selectWindow(fixture, recorder: recorder)
            try shortcut(fixture, .applicationActions)
            if reveal { try key(fixture, kVK_DownArrow) }
            try key(fixture, kVK_Return, "\r")
            XCTAssertEqual(recorder.opened, reveal ? [] : [apps[0].bundleURL])
            XCTAssertEqual(recorder.revealed, reveal ? [apps[0].bundleURL] : [])
        }
    }

    func testShellDrawsFilteredActionsAndClickCopiesTheApp() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder, unified: true)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        try type("Alpha", in: fixture)
        try publish(recorder, items: apps)
        try shortcut(fixture, .applicationActions)
        try type("Copy", in: fixture)
        let shell = try XCTUnwrap(fixture.palette.presentation.shell)
        try awaitPaletteTree(shell) {
            shell.published?.query == "Copy" && shell.drawsPublishedList()
        }
        let row = try XCTUnwrap(shell.published?.rows.first { $0.title == "Copy" })
        fixture.palette.performShellCommand("activate " + row.id)
        XCTAssertEqual(recorder.copiedFiles, [[apps[0].bundleURL]])
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testActionsProjectAndReturnOpensSelectedApplicationInBothSearchModes() throws {
        for unified in [false, true] {
            let recorder = Recorder()
            let fixture = fixture(recorder, unified: unified)
            defer { fixture.cleanup() }
            _ = try fixture.show(mode: unified ? nil : .applications)
            try type("Al", in: fixture)
            try publish(recorder, items: apps)
            if unified {
                fixture.palette.highlightUnifiedRow(.application(.results, apps[0].id))
            }
            try shortcut(fixture, .applicationActions)
            let projected = data(fixture)
            XCTAssertEqual(projected.query, "")
            let titles = projected.rows.map(\.title)
            for title in ["Open", "Show in Finder", "Copy", "Copy Path", "Copy Name", "Copy Bundle Identifier"] {
                XCTAssertTrue(titles.contains(title), "Missing \(title) in \(titles)")
            }
            try key(fixture, kVK_Return, "\r")
            XCTAssertEqual(recorder.opened, [apps[0].bundleURL])
            XCTAssertFalse(fixture.palette.isVisible)
        }
    }

    func testFilteringAndNavigationPerformActionsOnCapturedApplication() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try type("Al", in: fixture)
        try publish(recorder, items: apps)
        fixture.palette.selectLauncherItem(LauncherSelection(sectionID: .results, itemID: apps[1].id), activate: false)
        try shortcut(fixture, .applicationActions)
        XCTAssertFalse(data(fixture).rows.map(\.title).contains("Copy Bundle Identifier"))
        try type("Show in Finder", in: fixture)
        XCTAssertEqual(data(fixture).query, "Show in Finder")
        XCTAssertEqual(data(fixture).rows.map(\.title), ["Show in Finder"])
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.revealed, [apps[1].bundleURL])
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testArrowAndControlNavigationChooseFinderAction() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        try shortcut(fixture, .applicationActions)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Open")
        try key(fixture, kVK_DownArrow)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Show in Finder")
        try shortcut(fixture, .nextResult)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Copy")
        try shortcut(fixture, .previousResult)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Show in Finder")
        try key(fixture, kVK_UpArrow)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Open")
        try key(fixture, kVK_DownArrow)
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.revealed, [apps[0].bundleURL])
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testFilteredCopyPathCopiesTheSelectedApplicationPath() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        try shortcut(fixture, .applicationActions)
        try type("Copy Path", in: fixture)
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.copiedText, [apps[0].bundleURL.path])
        XCTAssertTrue(recorder.copiedFiles.isEmpty)
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testFilteredCopyNameAndBundleIdentifierCopyTheirValues() throws {
        for (query, expected) in [
            ("Copy Name", apps[0].displayName),
            ("Copy Bundle Identifier", "org.example.alpha")
        ] {
            let recorder = Recorder()
            let fixture = fixture(recorder)
            defer { fixture.cleanup() }
            _ = try fixture.show(mode: .applications)
            try publish(recorder, items: apps)
            try shortcut(fixture, .applicationActions)
            try type(query, in: fixture)
            try key(fixture, kVK_Return, "\r")
            XCTAssertEqual(recorder.copiedText, [expected])
            XCTAssertTrue(recorder.opened.isEmpty)
        }
    }

    func testCopyCopiesTheApplicationURL() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        try shortcut(fixture, .applicationActions)
        try shortcut(fixture, .nextResult)
        try shortcut(fixture, .nextResult)
        XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Copy")
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.copiedFiles, [[apps[0].bundleURL]])
        XCTAssertTrue(recorder.opened.isEmpty)
    }

    func testEscapeAndShortcutRestoreQueryAndSelection() throws {
        for escape in [true, false] {
            let recorder = Recorder()
            let fixture = fixture(recorder)
            defer { fixture.cleanup() }
            _ = try fixture.show(mode: .applications)
            try type("Al", in: fixture)
            try publish(recorder, items: apps)
            let selection = LauncherSelection(sectionID: .results, itemID: apps[1].id)
            fixture.palette.selectLauncherItem(selection, activate: false)
            try shortcut(fixture, .applicationActions)
            try type("copy", in: fixture)
            if escape {
                try key(fixture, kVK_Escape, "\u{1b}")
            } else {
                try shortcut(fixture, .applicationActions)
            }
            XCTAssertTrue(fixture.palette.isVisible)
            XCTAssertEqual(fixture.palette.searchText, "Al")
            XCTAssertEqual(fixture.palette.selectedItemID, .application(.results, apps[1].id))
            try key(fixture, kVK_Return, "\r")
            XCTAssertEqual(recorder.opened, [apps[1].bundleURL])
        }
    }

    func testHeldShortcutAndEscapeReturnToTheOriginalSearchOnlyOnce() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        func repeatKey(_ event: NSEvent) throws {
            let repeated = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: event.modifierFlags, timestamp: 0,
                windowNumber: 0, context: nil, characters: event.characters ?? "",
                charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
                isARepeat: true, keyCode: event.keyCode
            ))
            XCTAssertTrue(fixture.palette.handleKeyDown(repeated))
        }
        let toggle = try CommandPaletteTestShortcuts.event(.applicationActions)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: UInt16(kVK_Escape)
        ))
        for close in [toggle, escape] {
            XCTAssertTrue(fixture.palette.handleKeyDown(toggle))
            try repeatKey(toggle)
            XCTAssertNotNil(fixture.palette.applicationActions)
            try repeatKey(CommandPaletteTestShortcuts.event(.nextResult))
            XCTAssertEqual(data(fixture).rows.first(where: \.selected)?.title, "Show in Finder")
            XCTAssertTrue(fixture.palette.handleKeyDown(close))
            try repeatKey(close)
            XCTAssertNil(fixture.palette.applicationActions)
            XCTAssertTrue(fixture.palette.isVisible)
        }
    }

    func testNoMatchesReturnDoesNothingAndDismissalDoesNotLeakActions() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        try shortcut(fixture, .applicationActions)
        try type("not an action", in: fixture)
        XCTAssertTrue(data(fixture).rows.isEmpty)
        try key(fixture, kVK_Return, "\r")
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertTrue(recorder.opened.isEmpty)
        XCTAssertTrue(recorder.revealed.isEmpty)
        XCTAssertTrue(recorder.copiedText.isEmpty)
        XCTAssertTrue(recorder.copiedFiles.isEmpty)
        fixture.palette.dismiss(reason: .cancel)
        _ = try fixture.show(mode: .applications)
        try publish(recorder, items: apps)
        XCTAssertFalse(data(fixture).rows.map(\.title).contains("Copy Path"))
        try key(fixture, kVK_Return, "\r")
        XCTAssertEqual(recorder.opened, [apps[0].bundleURL])
    }

    func testActionsUnavailableForSavedEntryAndPendingSearch() throws {
        let recorder = Recorder()
        let fixture = fixture(recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.name = "Saved command"
        entry.command = "true"
        fixture.controller.settings.launcher.entries = [entry]
        _ = try fixture.show(mode: .applications)
        fixture.palette.selectLauncherFilter(.saved)
        _ = fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.applicationActions))
        XCTAssertEqual(fixture.palette.selectedItemID, .launcherEntry(entry.id))
        XCTAssertFalse(data(fixture).rows.map(\.title).contains("Copy Path"))

        fixture.palette.selectLauncherFilter(.apps)
        try publish(recorder, items: apps)
        try type("Al", in: fixture)
        _ = fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.applicationActions))
        XCTAssertFalse(data(fixture).rows.map(\.title).contains("Copy Path"))
        XCTAssertTrue(recorder.opened.isEmpty)
        XCTAssertTrue(recorder.copiedText.isEmpty)
    }
}
