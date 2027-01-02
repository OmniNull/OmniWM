// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
import Observation
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteUnifiedSearchTests: XCTestCase {
    private struct FileSubmission {
        let query: String
        let generation: Int
        let publish: @MainActor (Int, [LauncherSection<LauncherFileResult>]) -> Void
    }

    private struct AppSubmission {
        let query: String
        let generation: Int
        let publish: @MainActor (Int, [LauncherSection<LauncherApplicationResult>], [LauncherChip]) -> Void
    }

    private final class Recorder {
        var fileSubmissions: [FileSubmission] = []
        var appSubmissions: [AppSubmission] = []
        var openedFiles: [URL] = []
        var openedApplications: [URL] = []
        var copiedClipboardItems: [UUID] = []
        var onClipboardCopied: (() -> Void)?
        var runningPaths: Set<String> = []
        var runningReads = 0
    }

    func testDisabledModesStayOutOfUnifiedSearchAndPreserveItsConfiguredOrder() throws {
        let searched: [CommandPaletteMode] = [.files, .windows, .applications]
        let disabled = try XCTUnwrap(searched.first)
        let (fixture, _) = makeFixture(searchedModes: searched)
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.disabledModes = [disabled]
        _ = try fixture.show()
        XCTAssertEqual(fixture.palette.unifiedSearchedModes, searched.filter { $0 != disabled })
        fixture.palette.toggle(wmController: fixture.controller, mode: disabled)
        XCTAssertTrue(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.controller.settings.commandPalette.searchedModes, searched)
    }

    func testPlainOpenFallsBackWhenItsOnlyUnifiedSourceIsDisabled() throws {
        let (fixture, _) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPaletteLastMode = .files
        fixture.controller.settings.commandPalette.disabledModes = [.files]
        _ = try fixture.show()
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .windows)
    }

    func testPlainOpenShowsUnifiedSearchWhilePerModeOpenStaysSingle() throws {
        let (fixture, _) = makeFixture()
        defer { fixture.cleanup() }

        _ = try fixture.show()
        XCTAssertTrue(fixture.palette.isUnifiedSearch)

        fixture.palette.toggle(wmController: fixture.controller, mode: .files)
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .files)

        fixture.palette.dismiss(reason: .cancel)
        _ = try fixture.show(mode: .clipboard)
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .clipboard)

        fixture.controller.settings.commandPalette.unifiedSearch = false
        fixture.palette.dismiss(reason: .cancel)
        _ = try fixture.show()
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .clipboard)
    }

    func testACategoryNarrowsTheSearchAndBackspaceWidensIt() throws {
        let (fixture, recorder) = makeFixture()
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let palette = fixture.palette

        palette.searchText = "rep"
        palette.performShellCommand("mode files")
        XCTAssertFalse(palette.isUnifiedSearch)
        XCTAssertEqual(palette.selectedMode, .files)
        XCTAssertEqual(palette.searchText, "rep")

        XCTAssertFalse(palette.handleKeyDown(key(kVK_Delete)))
        XCTAssertFalse(palette.isUnifiedSearch)
        palette.searchText = ""
        XCTAssertTrue(palette.handleKeyDown(key(kVK_Delete)))
        XCTAssertTrue(palette.isUnifiedSearch)
        XCTAssertFalse(palette.handleKeyDown(key(kVK_Delete)))

        palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf"])
        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(palette.selectedItemID, .application(.results, "/Applications/Reporter.app"))
    }

    func testGoingBackToEverythingSearchesForWhatIsInTheField() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .commands)
        fixture.palette.searchText = "rep"
        XCTAssertTrue(recorder.appSubmissions.isEmpty)

        fixture.palette.returnToUnifiedSearch()

        XCTAssertTrue(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(recorder.appSubmissions.map(\.query), ["rep"])
        XCTAssertEqual(recorder.fileSubmissions.map(\.query), ["rep"])
        publishFiles(recorder, ["Report.pdf"])
        publishApplications(recorder, [])
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/Report.pdf"))
    }

    func testGoingBackToEverythingDropsTheFiltersOfACategory() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .applications)
        let palette = fixture.palette
        palette.selectLauncherFilter(.saved)
        palette.selectedApplicationChip = LauncherChip(
            id: "games", title: "Games", filter: .applicationCategory("Games")
        )
        palette.selectedFileChip = palette.fileChips.first

        palette.returnToUnifiedSearch()
        palette.searchText = "cal"
        publishApplications(recorder, [("Calendar", "com.example.Calendar")])

        XCTAssertEqual(palette.selectedItemID, .application(.results, "/Applications/Calendar.app"))
        XCTAssertNil(palette.selectedApplicationChip)
        XCTAssertNil(palette.selectedFileChip)
    }

    func testHoldingBackspaceStopsAtTheEmptyField() throws {
        let (fixture, _) = makeFixture()
        defer { fixture.cleanup() }
        _ = try fixture.show(mode: .commands)
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Delete, isARepeat: true)))
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        fixture.palette.searchText = "b"
        XCTAssertFalse(fixture.palette.handleKeyDown(key(kVK_Delete, isARepeat: true)))
    }

    func testBackspaceStaysInTheCategoryWhenTheSettingIsOff() throws {
        let (fixture, _) = makeFixture()
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.unifiedSearch = false
        _ = try fixture.show(mode: .commands)
        XCTAssertFalse(fixture.palette.handleKeyDown(key(kVK_Delete)))
        fixture.palette.returnToUnifiedSearch()
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .commands)
    }

    func testEmptyQueryListsWindowsOnlyWhenWindowsIsSearched() throws {
        let (fixture, _) = makeFixture()
        defer { fixture.cleanup() }
        let tokens = try addWindows(to: fixture.controller, count: 2)

        _ = try fixture.show()
        XCTAssertEqual(Set(fixture.palette.currentSelectionList()), Set(tokens.map { .window($0) }))
        XCTAssertFalse(fixture.palette.isExpanded)

        fixture.palette.dismiss(reason: .cancel)
        fixture.controller.settings.commandPalette.searchedModes = [.files, .commands]
        _ = try fixture.show()
        XCTAssertEqual(fixture.palette.currentSelectionList(), [])
        XCTAssertFalse(fixture.palette.isExpanded)
    }

    func testEnterCannotOpenAFileAfterItsModeIsDisabledDuringUnifiedSearch() async throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        _ = try fixture.show()
        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf"])
        fixture.palette.highlightUnifiedRow(.file(.results, "/tmp/Report.pdf"))
        XCTAssertNotNil(fixture.palette.resolvedSelectionAction(for: .primary))

        let closed = expectation(description: "Unified search closes after a searched mode is disabled")
        withObservationTracking {
            _ = fixture.palette.isVisible
        } onChange: { closed.fulfill() }

        fixture.controller.settings.commandPalette.disabledModes = [.files]
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        await fulfillment(of: [closed], timeout: failureBound)
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testAppsThatRunHaveTheirDotInTheOneSearchToo() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()
        func rows() -> [ShellCommandPaletteData.Row] {
            fixture.palette.shellData(size: CGSize(
                width: CommandPalettePanel.width, height: CommandPalettePanel.expandedHeight
            )).rows
        }
        recorder.runningPaths = ["/Applications/Reporter.app"]
        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf"])
        XCTAssertFalse(rows().isEmpty)
        XCTAssertEqual(recorder.runningReads, 0)

        publishApplications(
            recorder, [("Reporter", "com.example.Reporter"), ("Repeater", "com.example.Repeater")]
        )
        let drawn = rows()
        XCTAssertEqual(drawn.filter(\.running).map(\.title), ["Reporter"])
        XCTAssertTrue(drawn.contains { $0.title == "Repeater" })
        XCTAssertEqual(recorder.runningReads, 1)
    }

    func testEnterRunsTheSelectedRowsOwnActionAndTeachesTopHits() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf"])
        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(
            fixture.palette.unifiedResults.topHits.first,
            .application(.results, "/Applications/Reporter.app")
        )

        fixture.palette.highlightUnifiedRow(.file(.results, "/tmp/Report.pdf"))
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        XCTAssertEqual(recorder.openedFiles, [URL(fileURLWithPath: "/tmp/Report.pdf")])
        XCTAssertTrue(recorder.openedApplications.isEmpty)
        XCTAssertFalse(fixture.palette.isVisible)

        _ = try fixture.show()
        fixture.palette.searchText = "re"
        publishFiles(recorder, ["Report.pdf"])
        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(fixture.palette.unifiedResults.topHits.first, .file(.results, "/tmp/Report.pdf"))
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/Report.pdf"))
    }

    func testClipboardPicksAreNeverRemembered() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.clipboard])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "alp"
        let selected = try XCTUnwrap(fixture.palette.selectedItemID)
        guard case .clipboard = selected else { return XCTFail("Expected a clipboard row, got \(selected)") }
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        XCTAssertFalse(fixture.palette.isVisible)
        let copied = expectation(description: "Clipboard item copied")
        if recorder.copiedClipboardItems.isEmpty {
            recorder.onClipboardCopied = { copied.fulfill() }
        } else {
            copied.fulfill()
        }
        wait(for: [copied], timeout: failureBound)
        XCTAssertEqual(fixture.controller.settings.unifiedSearchLearnedPicks(for: "a"), [])
    }

    func testShowAllRowOpensThatPaletteModeWithTheSameQuery() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        let shownFiles = UnifiedSearch.topHitLimit + UnifiedSearch.groupRowLimit
        publishFiles(recorder, (1 ... shownFiles + 1).map { "Report \($0).pdf" })
        XCTAssertEqual(fixture.palette.currentSelectionList().last, .showAll(.files))

        fixture.palette.highlightUnifiedRow(.showAll(.files))
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertFalse(fixture.palette.isUnifiedSearch)
        XCTAssertEqual(fixture.palette.selectedMode, .files)
        XCTAssertEqual(fixture.palette.searchText, "rep")
        XCTAssertEqual(recorder.fileSubmissions.last?.query, "rep")
        XCTAssertEqual(fixture.controller.settings.unifiedSearchLearnedPicks(for: "rep"), [])
    }

    func testCommandDigitsOpenTheMatchingTopHit() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        let limit = UnifiedSearch.topHitLimit
        let names = (1 ... limit + 1).map { "Report \($0).pdf" }
        publishFiles(recorder, names)
        let modeOutsideTopHits = CommandPaletteMode.allCases[limit]
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.mode(modeOutsideTopHits))))
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        XCTAssertTrue(fixture.palette.isUnifiedSearch)

        let index = try XCTUnwrap(names.indices.dropFirst().first)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.topHit(index))))
        XCTAssertEqual(recorder.openedFiles, [URL(fileURLWithPath: "/tmp/\(names[index])")])
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testAReboundTopHitReplacesItsDefaultOnlyInUnifiedSearch() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        let index = UnifiedSearch.topHitLimit - 1
        let action = PaletteShortcut.topHit(index)
        let spec = try XCTUnwrap(ActionCatalog.spec(for: .paletteShortcut(action)))
        let replacement = KeyBinding(keyCode: UInt32(kVK_F8), modifiers: spec.defaultBinding.modifiers)
        fixture.controller.settings.updateTrigger(for: spec.id, newTrigger: .chord(replacement))
        _ = try fixture.show()
        fixture.palette.searchText = "rep"
        let names = (1 ... UnifiedSearch.topHitLimit).map { "Report \($0).pdf" }
        publishFiles(recorder, names)

        _ = fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(action))
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        XCTAssertTrue(fixture.palette.isUnifiedSearch)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(replacement)))
        XCTAssertEqual(recorder.openedFiles, [URL(fileURLWithPath: "/tmp/\(names[index])")])
    }

    func testTabJumpsBetweenTopHitsAndGroups() throws {
        let searchedModes: [CommandPaletteMode] = [.applications, .files]
        let (fixture, recorder) = makeFixture(searchedModes: searchedModes)
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        let topHitLimit = UnifiedSearch.topHitLimit
        publishApplications(recorder, (1 ... topHitLimit + 1).map { ("Reporter \($0)", "com.example.r\($0)") })
        publishFiles(recorder, ["Report.pdf", "Reply.txt"])
        let sections = fixture.palette.unifiedResults.sections
        XCTAssertEqual(sections.count, searchedModes.count + 1)
        XCTAssertEqual(fixture.palette.selectedItemID, sections[0].first)

        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.nextGroup)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[1].first)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.nextGroup)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[2].first)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.previousGroup)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[1].first)
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[2].first)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.previousResult)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[1].first)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.nextResult)))
        XCTAssertEqual(fixture.palette.selectedItemID, sections[2].first)
    }

    func testLateResultsKeepTheSelectedRow() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf", "Reply.txt"])
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))
        let selected = fixture.palette.selectedItemID
        XCTAssertEqual(selected, .file(.results, "/tmp/Reply.txt"))

        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(
            fixture.palette.unifiedResults.topHits.first,
            .application(.results, "/Applications/Reporter.app")
        )
        XCTAssertEqual(fixture.palette.selectedItemID, selected)
    }

    func testLateResultsKeepASelectedRowBeyondItsGroupsUsualRows() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        let topHitLimit = UnifiedSearch.topHitLimit
        let shownFiles = topHitLimit + UnifiedSearch.groupRowLimit
        publishFiles(recorder, (1 ... shownFiles).map { "Report \($0).pdf" })
        let selected = CommandPaletteSelectionID.file(.results, "/tmp/Report \(shownFiles).pdf")
        fixture.palette.highlightUnifiedRow(selected)

        publishApplications(recorder, (1 ... topHitLimit).map { ("Reporter \($0)", "com.example.r\($0)") })
        XCTAssertEqual(fixture.palette.selectedItemID, selected)
        XCTAssertTrue(fixture.palette.currentSelectionList().contains(selected))
    }

    func testLateResultsMoveTheHighlightUntilTheUserMovesIt() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf", "Reply.txt"])
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/Report.pdf"))

        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(fixture.palette.selectedItemID, .application(.results, "/Applications/Reporter.app"))
    }

    func testEnterBeforeLateResultsActsOnTheFirstRowOnceTheyArrive() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf"])
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        XCTAssertTrue(fixture.palette.isVisible)

        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertEqual(recorder.openedApplications, [URL(fileURLWithPath: "/Applications/Reporter.app")])
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testDeferredReturnPastesWhenTheFirstResultBecomesAClipboardEntry() async throws {
        let app = NSRunningApplication.current
        let windowID: CGWindowID = 42
        let pasted = expectation(description: "Paste shortcut posted to the captured window")
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .clipboard]) { environment in
            environment.frontmostApplication = { app }
            environment.runningApplication = { $0 == app.processIdentifier ? app : nil }
            environment.ownBundleIdentifier = { "org.example.deferred-clipboard-test" }
            environment.captureFocusTarget = { app in
                CommandPaletteFocusTarget(app: .init(app: app), focusedWindow: nil, focusedWindowID: windowID)
            }
            environment.focusedWindowID = { _ in windowID }
            environment.focusedInputProcessIdentifier = { app.processIdentifier }
            environment.isOwnWindowKey = { false }
            environment.isAccessibilityTrusted = { true }
            environment.isSecureInputActive = { false }
            environment.isLockScreenActive = { _ in false }
            environment.postPasteShortcut = {
                pasted.fulfill()
                return true
            }
        }
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.clipboardPasteOnEnter = true
        _ = try fixture.show()

        fixture.palette.searchText = "alp"
        publishApplications(recorder, [("Alpha", "org.example.Alpha")])
        fixture.palette.searchText = "alph"
        XCTAssertEqual(fixture.palette.selectedItemID, .application(.results, "/Applications/Alpha.app"))
        guard case let .clipboard(id)? = fixture.palette.unifiedSelectionList.first(where: { $0.mode == .clipboard })
        else {
            return XCTFail("Expected a clipboard result while the new application search was pending")
        }
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertTrue(recorder.copiedClipboardItems.isEmpty)
        XCTAssertTrue(fixture.palette.isVisible)

        fixture.palette.clipboardItems.append(clipboardItem("Unrelated"))
        publishApplications(recorder, [])
        await fulfillment(of: [pasted], timeout: failureBound)
        XCTAssertEqual(recorder.copiedClipboardItems, [id])
        XCTAssertTrue(recorder.openedApplications.isEmpty)
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testDeferredReturnDoesNotPasteANewClipboardEntry() throws {
        var observeClipboard: (@MainActor @Sendable ([ClipboardPaletteItem]) -> Void)?
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .clipboard]) { environment in
            environment.observeClipboardItems = { _, callback in observeClipboard = callback }
        }
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.clipboardPasteOnEnter = true
        _ = try fixture.show()
        fixture.palette.searchText = "alp"
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertTrue(fixture.palette.isVisible)

        let replacement = clipboardItem("Alphabet")
        let updateClipboard = try XCTUnwrap(observeClipboard)
        updateClipboard([replacement])
        publishApplications(recorder, [])

        XCTAssertEqual(fixture.palette.selectedItemID, .clipboard(replacement.id))
        XCTAssertTrue(fixture.palette.isVisible, "A new clipboard entry must require a fresh selection")
    }

    func testClipboardChangeDoesNotCancelDeferredApplicationOpen() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .clipboard])
        defer { fixture.cleanup() }
        fixture.controller.settings.commandPalette.clipboardPasteOnEnter = true
        _ = try fixture.show()
        fixture.palette.searchText = "alp"
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        fixture.palette.clipboardItems = [clipboardItem("Alphabet")]
        publishApplications(recorder, [("Alpha", "org.example.Alpha")])

        XCTAssertEqual(recorder.openedApplications, [URL(fileURLWithPath: "/Applications/Alpha.app")])
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testDeferredReturnStillCopiesWhenPasteOnEnterIsOff() async throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .clipboard])
        defer { fixture.cleanup() }
        _ = try fixture.show()
        fixture.palette.searchText = "alp"
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        let replacement = clipboardItem("Alphabet")
        fixture.palette.clipboardItems = [replacement]
        let copied = expectation(description: "Deferred Return copied the clipboard result")
        recorder.onClipboardCopied = { copied.fulfill() }
        publishApplications(recorder, [])

        await fulfillment(of: [copied], timeout: failureBound)
        XCTAssertEqual(recorder.copiedClipboardItems, [replacement.id])
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testMovingTheHighlightCancelsAWaitingTopHit() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        let files = ["Report.pdf", "Reply.txt"]
        let targetIndex = try XCTUnwrap(files.indices.last)
        publishFiles(recorder, files)
        XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.topHit(targetIndex))))
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))

        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        XCTAssertTrue(recorder.openedFiles.isEmpty)
        XCTAssertTrue(recorder.openedApplications.isEmpty)
        XCTAssertTrue(fixture.palette.isVisible)
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/\(files[targetIndex])"))
    }

    func testHighlightReturnsToTheFirstRowWhenTheChosenRowDisappears() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let replay = CommandPaletteSelectionID.application(.results, "/Applications/Replay.app")

        fixture.palette.searchText = "rep"
        publishApplications(recorder, [("Reporter", "com.example.Reporter"), ("Replay", "com.example.Replay")])
        publishFiles(recorder, ["Report.pdf"])
        fixture.palette.searchText = "repl"
        XCTAssertEqual(fixture.palette.selectedItemID, replay)
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))
        XCTAssertEqual(fixture.palette.selectedItemID, .application(.results, "/Applications/Reporter.app"))

        publishApplications(recorder, [("Replay", "com.example.Replay")])
        XCTAssertEqual(fixture.palette.selectedItemID, replay)
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertEqual(recorder.openedApplications, [URL(fileURLWithPath: "/Applications/Replay.app")])
        XCTAssertTrue(recorder.openedFiles.isEmpty)
    }

    func testEnterWaitsForFilesOnlyWhileOneCouldStillComeFirst() throws {
        let report = URL(fileURLWithPath: "/tmp/Report.pdf")
        for (query, app, isLearned, waits) in [
            ("rep", "Reporter", false, false), ("rep", "Crash Reporter", false, false),
            ("rep", "Crash Reporter", true, true), ("rep", "Strepsils", false, true)
        ] {
            let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
            defer { fixture.cleanup() }
            if isLearned { fixture.controller.settings.recordLauncherLaunch(targetID: report.path, query: query) }
            _ = try fixture.show()
            fixture.palette.searchText = query
            XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
            XCTAssertTrue(recorder.openedApplications.isEmpty)

            publishApplications(recorder, [(app, "com.example.App")])
            XCTAssertEqual(recorder.openedApplications.isEmpty, waits, app)
            guard waits else { continue }
            publishFiles(recorder, [report.lastPathComponent])
            XCTAssertEqual(recorder.openedFiles, [report], app)
            XCTAssertTrue(recorder.openedApplications.isEmpty, app)
        }
    }

    func testCommandAndANumberChoosesItsCategoryUntilSomethingIsTyped() throws {
        for mode in CommandPaletteMode.allCases where mode != .menu {
            let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
            defer { fixture.cleanup() }
            _ = try fixture.show()
            XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.mode(mode))))
            XCTAssertFalse(fixture.palette.isUnifiedSearch)
            XCTAssertEqual(fixture.palette.selectedMode, mode)

            fixture.palette.returnToUnifiedSearch()
            fixture.palette.searchText = "rep"
            publishApplications(recorder, [("Reporter", "com.example.Reporter")])
            XCTAssertTrue(fixture.palette.handleKeyDown(try CommandPaletteTestShortcuts.event(.topHit(0))))
            XCTAssertEqual(recorder.openedApplications, [URL(fileURLWithPath: "/Applications/Reporter.app")])
        }
    }

    func testEnterWaitsWhenTheChosenRowDisappearsAndNothingIsLeft() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishApplications(recorder, [])
        publishFiles(recorder, ["Report.pdf"])
        fixture.palette.searchText = "repl"
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))
        XCTAssertEqual(fixture.palette.selectedItemID, .file(.results, "/tmp/Report.pdf"))

        publishFiles(recorder, [])
        XCTAssertNil(fixture.palette.selectedItemID)
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        publishApplications(recorder, [("Replay", "com.example.Replay")])
        XCTAssertEqual(recorder.openedApplications, [URL(fileURLWithPath: "/Applications/Replay.app")])
    }

    func testEnterAfterMovingTheHighlightDoesNotWaitForLateResults() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications, .files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        fixture.palette.searchText = "rep"
        publishFiles(recorder, ["Report.pdf", "Reply.txt"])
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_DownArrow)))
        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))

        XCTAssertEqual(recorder.openedFiles, [URL(fileURLWithPath: "/tmp/Reply.txt")])
        XCTAssertFalse(fixture.palette.isVisible)
    }

    func testAppRowsStayUntilTheNextAppSearchAnswers() throws {
        let (fixture, recorder) = makeFixture(searchedModes: [.applications])
        defer { fixture.cleanup() }
        _ = try fixture.show()
        let reporter = CommandPaletteSelectionID.application(.results, "/Applications/Reporter.app")

        fixture.palette.searchText = "rep"
        publishApplications(recorder, [("Reporter", "com.example.Reporter")])
        fixture.palette.searchText = "repl"
        XCTAssertEqual(fixture.palette.unifiedSelectionList, [reporter])
        XCTAssertFalse(fixture.palette.isUnifiedSearchLoading)

        publishApplications(recorder, [("Replay", "com.example.Replay")])
        XCTAssertEqual(fixture.palette.unifiedSelectionList, [.application(.results, "/Applications/Replay.app")])
    }

    func testEnterBeforeTypingStaysCollapsedWhenWindowsIsNotSearched() throws {
        let (fixture, _) = makeFixture(searchedModes: [.files])
        defer { fixture.cleanup() }
        _ = try fixture.show()

        XCTAssertTrue(fixture.palette.handleKeyDown(key(kVK_Return)))
        XCTAssertFalse(fixture.palette.isExpanded)
    }

    private func makeFixture(
        searchedModes: [CommandPaletteMode] = SettingsExport.CommandPalette.defaultSearchedModes,
        configureEnvironment: ((inout CommandPaletteEnvironment) -> Void)? = nil
    ) -> (CommandPaletteFocusFixture, Recorder) {
        let recorder = Recorder()
        let fixture = CommandPaletteFocusFixture { environment in
            environment.submitFileSearch = { _, query, _, generation, publish in
                recorder.fileSubmissions.append(FileSubmission(query: query, generation: generation, publish: publish))
            }
            environment.submitApplicationSearch = { _, query, _, generation, publish in
                recorder.appSubmissions.append(AppSubmission(query: query, generation: generation, publish: publish))
            }
            environment.stopFileSearch = {}
            environment.stopApplicationSearch = {}
            environment.runningApplicationForResult = { _ in nil }
            environment.runningApplicationPaths = {
                recorder.runningReads += 1
                return recorder.runningPaths
            }
            environment.openFile = { url, completion in
                recorder.openedFiles.append(url)
                MainActor.assumeIsolated { completion(nil) }
            }
            environment.openApplication = { url, completion in
                recorder.openedApplications.append(url)
                MainActor.assumeIsolated { completion(nil) }
            }
            environment.copyClipboardItem = { _, id in
                await MainActor.run {
                    recorder.copiedClipboardItems.append(id)
                    recorder.onClipboardCopied?()
                }
                return NSPasteboard.general.changeCount
            }
            configureEnvironment?(&environment)
        }
        fixture.controller.settings.commandPalette.unifiedSearch = true
        fixture.controller.settings.commandPalette.searchedModes = searchedModes
        return (fixture, recorder)
    }

    private func clipboardItem(_ title: String) -> ClipboardPaletteItem {
        ClipboardPaletteItem(
            id: UUID(), title: title, subtitle: "", kind: .text, sourceBundleIdentifier: nil,
            lastCopiedAt: .distantPast, numberOfCopies: 1, byteCount: title.utf8.count
        )
    }

    private func publishFiles(_ recorder: Recorder, _ names: [String]) {
        guard let submission = recorder.fileSubmissions.last else { return XCTFail("No file search submitted") }
        let items = names.map { LauncherFileResult(fileURL: URL(fileURLWithPath: "/tmp/\($0)"), displayName: $0) }
        submission.publish(submission.generation, [LauncherSection(id: .results, title: "Files", items: items)])
    }

    private func publishApplications(_ recorder: Recorder, _ apps: [(name: String, bundleID: String)]) {
        guard let submission = recorder.appSubmissions.last else { return XCTFail("No app search submitted") }
        let items = apps.map {
            LauncherApplicationResult(
                bundleURL: URL(fileURLWithPath: "/Applications/\($0.name).app"),
                bundleIdentifier: $0.bundleID,
                displayName: $0.name
            )
        }
        submission.publish(submission.generation, [LauncherSection(id: .results, title: "Apps", items: items)], [])
    }

    private func addWindows(to controller: WMController, count: Int) throws -> [WindowToken] {
        let workspaceId = try XCTUnwrap(controller.workspaceManager.workspaceId(for: "1", createIfMissing: true))
        return (0 ..< count).map { index in
            let pid = pid_t(94_001 + index)
            let windowId = 94_101 + index
            return controller.workspaceManager.addWindow(
                AXWindowRef(element: AXUIElementCreateApplication(pid), windowId: windowId),
                pid: pid,
                windowId: windowId,
                to: workspaceId
            )
        }
    }

    private func key(_ keyCode: Int, modifiers: NSEvent.ModifierFlags = [], isARepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: isARepeat,
            keyCode: UInt16(keyCode)
        )!
    }
}
