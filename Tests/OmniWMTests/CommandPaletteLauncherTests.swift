// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteLauncherTests: XCTestCase {
    final class Recorder {
        var fileSubmissions: [(
            query: String,
            publish: @MainActor (Int, [LauncherSection<LauncherFileResult>]) -> Void
        )] = []
        var appSubmissions: [(query: String, publish: @MainActor (
            Int,
            [LauncherSection<LauncherApplicationResult>],
            [LauncherChip]
        ) -> Void)] = []
        var fileStops = 0
        var openedFiles: [URL] = []
        var openedApplications: [URL] = []
        var revealed: [URL] = []
        var completions: [@MainActor @Sendable (String?) -> Void] = []
        var recorded: [String] = []
        var failures: [String] = []
        var removalRequests: [LauncherEntry] = []
        var removalReplies: [@MainActor (Bool) -> Void] = []
        var runningPaths: Set<String> = []
        var runningReads = 0
    }

    func makeFixture(
        mode: CommandPaletteMode, recorder: Recorder, layout: [UInt16: UInt16] = [:]
    ) -> CommandPaletteFocusFixture {
        CommandPaletteFocusFixture(initialMode: mode) { environment in
            environment.presentationShortcuts = { controller in
                PresentationShortcuts(bindings: controller.settings.hotkeyBindings, layout: layout)
            }
            environment.submitFileSearch = { _, query, _, _, publish in
                recorder.fileSubmissions.append((query, publish))
            }
            environment.submitApplicationSearch = { _, query, _, _, publish in
                recorder.appSubmissions.append((query, publish))
            }
            environment.stopFileSearch = { recorder.fileStops += 1 }
            environment.stopApplicationSearch = {}
            environment.openFile = { url, completion in
                recorder.openedFiles.append(url)
                recorder.completions.append(completion)
            }
            environment.openApplication = { url, completion in
                recorder.openedApplications.append(url)
                recorder.completions.append(completion)
            }
            environment.runningApplicationForResult = { _ in nil }
            environment.runningApplicationPaths = {
                recorder.runningReads += 1
                return recorder.runningPaths
            }
            environment.revealInFinder = { recorder.revealed.append($0) }
            environment.recordLauncherLaunch = { _, targetID, _, _ in recorder.recorded.append(targetID) }
            environment.presentCommandFailure = { recorder.failures.append($0) }
            environment.confirmLauncherEntryRemoval = { entry, _, _, reply in
                recorder.removalRequests.append(entry)
                recorder.removalReplies.append(reply)
            }
        }
    }

    func fileSection(_ names: [String]) -> [LauncherSection<LauncherFileResult>] {
        [LauncherSection(
            id: .results,
            title: "Results",
            items: names.map { LauncherFileResult(fileURL: URL(fileURLWithPath: "/tmp/\($0)"), displayName: $0) }
        )]
    }

    func key(_ keyCode: Int, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        ))
    }

    func testReopeningInFilesModeStartsASearchAndDismissStopsIt() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .files, recorder: recorder)
        defer { fixture.cleanup() }

        _ = try fixture.show()
        XCTAssertEqual(recorder.fileSubmissions.map(\.query), [""])
        fixture.palette.toggle(wmController: fixture.controller)
        XCTAssertGreaterThan(recorder.fileStops, 0)
        fixture.palette.show(wmController: fixture.controller)
        XCTAssertEqual(recorder.fileSubmissions.map(\.query), ["", ""])
    }

    func testRevealOfSavedShellCommandDoesNotRunIt() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.name = "Saved command"
        entry.command = "false"
        fixture.controller.settings.launcher.entries = [entry]
        _ = try fixture.show()
        fixture.palette.selectLauncherFilter(.saved)
        XCTAssertEqual(fixture.palette.selectedItemID, .launcherEntry(entry.id))
        XCTAssertNil(fixture.palette.resolvedSelectionAction(for: .reveal))
        XCTAssertNotNil(fixture.palette.resolvedSelectionAction(for: .primary))
    }

    func testSavedListNavigationDoesNotUsePreviousGridColumnCount() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        let entries = (0 ..< 10).map { index in
            var entry = LauncherEntry()
            entry.name = "Entry \(index)"
            entry.command = "true"
            return entry
        }
        fixture.controller.settings.launcher.entries = entries
        _ = try fixture.show()
        fixture.palette.selectLauncherFilter(.saved)
        fixture.palette.launcherColumnCount = 7
        XCTAssertTrue(fixture.palette.handleKeyDown(try key(kVK_DownArrow, "")))
        XCTAssertEqual(fixture.palette.selectedItemID, .launcherEntry(entries[1].id))
    }

    func testRemovingSavedAppRestoresItsDiscoveredResult() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.kind = .application
        entry.path = ApplicationCatalogFilter.finderPath
        entry.name = "Saved Finder"
        fixture.controller.settings.launcher.entries = [entry]
        _ = try fixture.show()
        let item = LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: entry.path), bundleIdentifier: "com.apple.finder", displayName: "Finder"
        )
        recorder.appSubmissions[0].publish(
            fixture.palette.launcherRequestGeneration, [LauncherSection(id: .all, title: "", items: [item])], []
        )
        XCTAssertTrue(fixture.palette.displayedApplicationSections.isEmpty)
        fixture.palette.removeLauncherEntry(entry.id)
        XCTAssertEqual(recorder.removalRequests, [entry])
        XCTAssertEqual(fixture.controller.settings.launcher.entries, [entry])
        XCTAssertTrue(fixture.palette.displayedApplicationSections.isEmpty)
        XCTAssertTrue(fixture.palette.isPresentingModalPrompt)
        fixture.palette.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
        XCTAssertTrue(fixture.palette.isVisible)
        recorder.removalReplies[0](false)
        XCTAssertEqual(fixture.controller.settings.launcher.entries, [entry])
        XCTAssertFalse(fixture.palette.isPresentingModalPrompt)
        fixture.palette.removeLauncherEntry(entry.id)
        recorder.removalReplies[1](true)
        XCTAssertTrue(fixture.controller.settings.launcher.entries.isEmpty)
        XCTAssertFalse(fixture.palette.isPresentingModalPrompt)
        XCTAssertEqual(fixture.palette.currentSelectionList(), [.application(.all, item.id)])
    }

    func testSavedAppHidesItsDiscoveredResultOnlyWhileTheSavedEntryIsShown() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.kind = .application
        entry.path = ApplicationCatalogFilter.finderPath
        entry.name = "Work Browser"
        fixture.controller.settings.launcher.entries = [entry]
        _ = try fixture.show()
        fixture.palette.searchText = "Files"
        let item = LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: entry.path), bundleIdentifier: "com.apple.finder", displayName: "Files"
        )
        try XCTUnwrap(recorder.appSubmissions.last).publish(
            fixture.palette.launcherRequestGeneration, [LauncherSection(id: .all, title: "", items: [item])], []
        )
        XCTAssertTrue(fixture.palette.launcherSavedEntries.isEmpty)
        XCTAssertEqual(fixture.palette.currentSelectionList(), [.application(.all, item.id)])
    }

    func testSettingsCanConfirmRemovalWhilePaletteIsClosed() {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.name = "Saved command"
        entry.command = "true"
        let settings = fixture.controller.settings
        settings.launcher.entries = [entry]
        fixture.palette.removeLauncherEntry(entry.id, settings: settings)
        XCTAssertEqual(recorder.removalRequests, [entry])
        XCTAssertEqual(settings.launcher.entries, [entry])
        recorder.removalReplies[0](true)
        XCTAssertTrue(settings.launcher.entries.isEmpty)
    }

    func testConfirmationDoesNotRemoveAnEntryChangedWhilePromptWasOpen() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        var entry = LauncherEntry()
        entry.name = "Saved command"
        entry.command = "true"
        fixture.controller.settings.launcher.entries = [entry]
        _ = try fixture.show()
        fixture.palette.removeLauncherEntry(entry.id)
        entry.command = "printf updated"
        fixture.controller.settings.launcher.entries = [entry]
        recorder.removalReplies[0](true)
        XCTAssertEqual(fixture.controller.settings.launcher.entries, [entry])
        XCTAssertFalse(fixture.palette.isPresentingModalPrompt)
    }

    func testRemovalAlertNamesTheEntryAndHasSafeCancelAndExplicitRemove() {
        var entry = LauncherEntry()
        entry.name = "Build Project"
        let alert = LauncherEntryRemovalPrompt.makeAlert(entry: entry, clearsShortcut: false)
        XCTAssertEqual(alert.messageText, "Remove “Build Project”?")
        XCTAssertEqual(
            alert.informativeText,
            "This removes the saved launcher entry. Your apps and script files stay on disk."
        )
        XCTAssertEqual(alert.buttons.map(\.title), ["Cancel", "Remove"])
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\u{1b}")
        XCTAssertTrue(alert.buttons[1].hasDestructiveAction)
        XCTAssertTrue(alert.buttons[1].keyEquivalent.isEmpty)
        XCTAssertNil(alert.window.defaultButtonCell)
    }

    func testRemovalAlertSaysWhenTheShortcutIsClearedToo() {
        var entry = LauncherEntry()
        entry.name = "Finder"
        XCTAssertEqual(
            LauncherEntryRemovalPrompt.makeAlert(entry: entry, clearsShortcut: true).informativeText,
            "This removes the saved launcher entry and clears its keyboard shortcut. Your apps and script files stay on disk."
        )
    }

    func testStalePublicationIsIgnoredAndCurrentOneSelectsFirstResult() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .files, recorder: recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let staleGeneration = fixture.palette.launcherRequestGeneration

        fixture.palette.searchText = "rep"
        recorder.fileSubmissions[0].publish(staleGeneration, fileSection(["stale.txt"]))
        XCTAssertTrue(fixture.palette.fileSections.isEmpty)

        recorder.fileSubmissions[1].publish(fixture.palette.launcherRequestGeneration, fileSection(["report.txt"]))
        XCTAssertEqual(fixture.palette.fileSections.first?.items.map(\.displayName), ["report.txt"])
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/report.txt"))
    }

    func testReturnBeforeResultsOpensFirstResultOnceAndRecordsOnlyAfterSuccess() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .files, recorder: recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        fixture.palette.searchText = "rep"

        fixture.palette.selectCurrent()
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        recorder.fileSubmissions[1].publish(fixture.palette.launcherRequestGeneration, fileSection(["report.txt"]))

        XCTAssertEqual(recorder.openedFiles, [URL(fileURLWithPath: "/tmp/report.txt")])
        XCTAssertFalse(fixture.palette.isVisible)
        XCTAssertTrue(recorder.recorded.isEmpty)
        recorder.completions[0](nil)
        XCTAssertEqual(recorder.recorded, ["/tmp/report.txt"])
    }

    func testApplicationOpenFailureIsReportedAndNotRecorded() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .applications, recorder: recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let app = LauncherApplicationResult(
            bundleURL: URL(fileURLWithPath: "/Applications/Missing.app"),
            bundleIdentifier: "com.example.missing",
            displayName: "Missing"
        )
        recorder.appSubmissions[0].publish(
            fixture.palette.launcherRequestGeneration,
            [LauncherSection(id: .all, title: "", items: [app])],
            []
        )

        fixture.palette.selectCurrent()
        XCTAssertEqual(recorder.openedApplications, [app.bundleURL])
        recorder.completions[0]("The application can’t be opened.")
        XCTAssertEqual(recorder.failures, ["The application can’t be opened."])
        XCTAssertTrue(recorder.recorded.isEmpty)
    }

    func testBackspaceOnEmptyQueryRemovesTheActiveChip() throws {
        let recorder = Recorder()
        let fixture = makeFixture(mode: .files, recorder: recorder)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let chip = try XCTUnwrap(FileSearchEngine.chips.first)

        fixture.palette.selectLauncherChip(chip)
        XCTAssertEqual(fixture.palette.selectedFileChip?.id, chip.id)
        XCTAssertTrue(fixture.palette.handleKeyDown(try key(kVK_Delete, "\u{7f}")))
        XCTAssertNil(fixture.palette.selectedFileChip)
    }

    func testRevealAndPreviewDefaultsFollowTheFixtureLayout() throws {
        let recorder = Recorder()
        let defaultPreview = try CommandPaletteTestShortcuts.chord(.togglePreview)
        let defaultReveal = try CommandPaletteTestShortcuts.chord(.reveal)
        let mappedPreview = KeyBinding(keyCode: UInt32(kVK_ANSI_Z), modifiers: defaultPreview.modifiers)
        let mappedReveal = KeyBinding(keyCode: UInt32(kVK_ANSI_P), modifiers: defaultReveal.modifiers)
        let layout = [
            UInt16(defaultPreview.keyCode): KeyboardLayoutKeyCode.letter("z"),
            UInt16(defaultReveal.keyCode): KeyboardLayoutKeyCode.letter("p"),
            UInt16(mappedPreview.keyCode): KeyboardLayoutKeyCode.letter("y"),
            UInt16(mappedReveal.keyCode): KeyboardLayoutKeyCode.letter("r")
        ]
        let fixture = makeFixture(mode: .files, recorder: recorder, layout: layout)
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let results = fileSection(["a.txt"])
        try XCTUnwrap(recorder.fileSubmissions.last).publish(fixture.palette.launcherRequestGeneration, results)

        XCTAssertFalse(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(defaultReveal)))
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(mappedPreview)))
        XCTAssertTrue(fixture.palette.isLauncherPreviewVisible)

        fixture.palette.searchText = "a"
        XCTAssertTrue(fixture.palette.isLauncherPreviewVisible)
        XCTAssertTrue(fixture.palette.handleKeyDown(try key(kVK_Escape, "\u{1b}")))
        XCTAssertFalse(fixture.palette.isLauncherPreviewVisible)

        try XCTUnwrap(recorder.fileSubmissions.last).publish(fixture.palette.launcherRequestGeneration, results)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(mappedReveal)))
        XCTAssertEqual(recorder.revealed, results.flatMap { $0.items.map(\.fileURL) })
    }
}
