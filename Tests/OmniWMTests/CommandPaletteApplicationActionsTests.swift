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
        var uninstallRequests: [URL] = []
        var eligible: URL?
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
            environment.openApplication = { url, _ in recorder.opened.append(url) }
            environment.revealInFinder = { recorder.revealed.append($0) }
            environment.copyFiles = { recorder.copiedFiles.append($0) }
            environment.copyText = { recorder.copiedText.append($0) }
            environment.canUninstallApplication = { $0.bundleURL == recorder.eligible }
            environment.uninstallApplication = { recorder.uninstallRequests.append($0.bundleURL) }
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

    func testUninstallOnlyRequestsReviewForEligibleSelectionInBothModes() throws {
        for unified in [false, true] {
            let recorder = Recorder()
            let fixture = fixture(recorder, unified: unified)
            defer { fixture.cleanup() }
            _ = try fixture.show(mode: unified ? nil : .applications)
            try type("Alpha", in: fixture)
            try publish(recorder, items: apps)
            try shortcut(fixture, .applicationActions)
            XCTAssertFalse(data(fixture).rows.contains { $0.title.hasPrefix("Uninstall") })
            try shortcut(fixture, .applicationActions)
            recorder.eligible = apps[0].bundleURL
            try shortcut(fixture, .applicationActions)
            try type("uninstall", in: fixture)
            XCTAssertEqual(data(fixture).rows.map(\.title), ["Uninstall App…"])
            XCTAssertTrue(recorder.uninstallRequests.isEmpty)
            try key(fixture, kVK_Return, "\r")
            XCTAssertEqual(recorder.uninstallRequests, [apps[0].bundleURL])
            XCTAssertTrue(recorder.opened.isEmpty)
            XCTAssertFalse(fixture.palette.isVisible)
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
