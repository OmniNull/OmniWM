// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class CommandPaletteCommandSearchTests: XCTestCase {
    func testDisabledPresentationActionsLeaveRunnablePaletteButKeepCatalogBindings() {
        let controller = makeController()
        controller.settings.overview.enabled = false
        controller.settings.quakeTerminal.enabled = false

        let items = CommandPaletteSearch.buildCommandItems(from: controller)

        XCTAssertFalse(items.contains { $0.id == "toggleOverview" })
        XCTAssertFalse(items.contains { $0.id == "toggleQuakeTerminal" })
        XCTAssertNotNil(ActionCatalog.spec(for: "toggleOverview"))
        XCTAssertNotNil(ActionCatalog.spec(for: "toggleQuakeTerminal"))
        XCTAssertTrue(controller.settings.hotkeyBindings.contains { $0.id == "toggleOverview" })
        XCTAssertTrue(controller.settings.hotkeyBindings.contains { $0.id == "toggleQuakeTerminal" })
    }

    func testBuildIncludesRunnableCatalogActionsAndUsesCurrentShortcutBindings() throws {
        let controller = makeController()
        let binding = KeyBinding(keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(controlKey | optionKey))
        controller.settings.updateBinding(for: "openCommandPalette", newBinding: binding)

        let items = CommandPaletteSearch.buildCommandItems(from: controller)
        let catalog = ActionCatalog.allSpecs()
        let localIDs = Set(catalog.filter { $0.command.isPresentationLocal }.map(\.id))
        let doubles = catalog.filter { $0.command.sharedForm != nil }.map(\.id)
        let expectedIDs = Set(catalog.map(\.id)).subtracting(localIDs).subtracting(doubles)
        XCTAssertFalse(localIDs.isEmpty)
        XCTAssertEqual(Set(items.map(\.id)), expectedIDs)
        XCTAssertEqual(items.count, expectedIDs.count)

        let configured = try XCTUnwrap(items.first { $0.id == "openCommandPalette" })
        XCTAssertEqual(configured.shortcut, binding.displayString)
        XCTAssertTrue(configured.shortcutSearchTerms.contains(
            ActionCatalog.normalizedSearchTerm(binding.displayString)
        ))
        XCTAssertTrue(configured.shortcutSearchTerms.contains(
            ActionCatalog.normalizedSearchTerm(binding.humanReadableString)
        ))

        XCTAssertEqual(items.first { $0.id == "rescueOffscreenWindows" }?.shortcut, "Unassigned")
        XCTAssertEqual(items.first { $0.id == "consumeOrExpelWindowLeft" }?.shortcut, "No shortcut")
        XCTAssertFalse(try XCTUnwrap(items.first { $0.id == "rescueOffscreenWindows" }).hasShortcut)
        XCTAssertFalse(try XCTUnwrap(items.first { $0.id == "consumeOrExpelWindowLeft" }).hasShortcut)
        XCTAssertTrue(configured.hasShortcut)
        XCTAssertTrue(configured.isLayoutCompatible)
        XCTAssertFalse(try XCTUnwrap(items.first { $0.id == "swapSplit" }).isLayoutCompatible)
    }

    func testNamesOfDoublesLeadToTheSharedCommand() throws {
        let controller = makeController()
        let items = CommandPaletteSearch.buildCommandItems(from: controller)
        for (id, shared) in [
            ("resizeFocusedWindow.grow", "resizeContainerPrimarySpan.grow"),
            ("resizeFocusedWindow.shrink", "resizeContainerPrimarySpan.shrink"),
            ("resizeWindowPrimarySpan.grow", "resizeContainerPrimarySpan.grow"),
            ("resizeWindowPrimarySpan.shrink", "resizeContainerPrimarySpan.shrink")
        ] {
            let double = try XCTUnwrap(ActionCatalog.spec(for: id))
            XCTAssertEqual(CommandPaletteSearch.filterCommandItems(items, query: double.title).map(\.id), [shared])
            let row = try XCTUnwrap(controller.settings.hotkeyBindings.firstIndex { $0.id == id })
            controller.settings.hotkeyBindings[row].modeKey = KeyBinding(keyCode: UInt32(kVK_ANSI_Z), modifiers: 0)
            XCTAssertTrue(CommandPaletteSearch.buildCommandItems(from: controller).contains { $0.id == id })
        }
    }

    func testEmptyQueryReturnsCategoryAndTitleOrder() {
        let items = CommandPaletteSearch.buildCommandItems(from: makeController())
        let reversed = Array(items.reversed())

        XCTAssertEqual(CommandPaletteSearch.filterCommandItems(reversed, query: "  ").map(\.id), items.map(\.id))

        let literalItems = [
            item(id: "focus-alpha", title: "Alpha", category: .focus),
            item(id: "workspace-beta", title: "Beta"),
            item(id: "workspace-alpha-b", title: "Alpha"),
            item(id: "workspace-alpha-a", title: "Alpha")
        ]
        XCTAssertEqual(
            CommandPaletteSearch.filterCommandItems(literalItems, query: "  ").map(\.id),
            ["workspace-alpha-a", "workspace-alpha-b", "workspace-beta", "focus-alpha"]
        )
    }

    func testSearchFindsCatalogMetadataCategoryLayoutAndConfiguredShortcut() {
        let controller = makeController()
        let binding = KeyBinding(keyCode: UInt32(kVK_ANSI_Z), modifiers: UInt32(controlKey | optionKey))
        controller.settings.updateBinding(for: "openCommandPalette", newBinding: binding)
        let items = CommandPaletteSearch.buildCommandItems(from: controller)

        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: "adjacent monitor")
                .contains { $0.id == "moveWindowToMonitor.left" }
        )
        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: "container and column")
                .contains { $0.id == "moveColumnToFirst" }
        )
        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: "dwindle")
                .contains { $0.id == "swapSplit" }
        )
        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: binding.humanReadableString)
                .contains { $0.id == "openCommandPalette" }
        )
        XCTAssertTrue(CommandPaletteSearch.filterCommandItems(items, query: "not-a-real-command-phrase").isEmpty)
    }

    func testCommandSearchMatchesAbbreviatedTitlesInOrder() {
        let items = CommandPaletteSearch.buildCommandItems(from: makeController())

        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: "Center Column")
                .contains { $0.id == "alignColumn.center" }
        )
        XCTAssertTrue(
            CommandPaletteSearch.filterCommandItems(items, query: "tog flo")
                .contains { $0.id == "toggleFocusedWindowFloating" }
        )
        XCTAssertFalse(
            CommandPaletteSearch.filterCommandItems(items, query: "column focused center")
                .contains { $0.id == "alignColumn.center" }
        )
    }

    func testWithoutSkippedLettersEveryTypedWordStartsAWordOfTheTitle() {
        let items = CommandPaletteSearch.buildCommandItems(from: makeController())
        func found(_ query: String, _ skipsLetters: Bool) -> Set<String> {
            Set(CommandPaletteSearch.filterCommandItems(items, query: query, skipsLetters: skipsLetters).map(\.id))
        }
        for query in ["mail", "word", "spot"] {
            XCTAssertFalse(found(query, true).isEmpty)
            XCTAssertEqual(found(query, false), [], query)
        }
        for (query, id) in [
            ("swap left", "moveColumn.left"), ("center row", "alignColumn.center"), ("balance", "balanceSizes")
        ] {
            XCTAssertTrue(found(query, false).contains(id), query)
        }
        XCTAssertFalse(found("left swap", false).contains("moveColumn.left"))
    }

    func testSearchRanksAbbreviationsAfterTitleMetadataAndShortcutMatches() {
        let items = [
            item(id: "abbreviation", title: "Find Open Custom Settings"),
            item(id: "shortcut", title: "Beta", shortcutSearchTerms: ["focus"]),
            item(id: "keyword", title: "Alpha", keywords: ["focus"]),
            item(id: "substring", title: "Move Focus"),
            item(id: "prefix", title: "Focus Alpha")
        ]

        XCTAssertEqual(
            CommandPaletteSearch.filterCommandItems(items, query: "FOCUS").map(\.id),
            ["prefix", "substring", "keyword", "shortcut", "abbreviation"]
        )
    }

    func testAbbreviationsRespectCharactersAndKeepDirectMatchesFirst() {
        let items = [
            item(id: "abbreviated", title: "Фокус налево"),
            item(id: "direct", title: "ФН"),
            item(id: "reversed", title: "Новый фокус"),
            item(id: "accented", title: "Café Menu")
        ]
        XCTAssertEqual(
            CommandPaletteSearch.filterCommandItems(items, query: "фн").map(\.id),
            ["direct", "abbreviated"]
        )
        XCTAssertEqual(CommandPaletteSearch.filterCommandItems(items, query: "cém").map(\.id), ["accented"])
    }

    func testSearchFoldsCaseInNonASCIITitles() {
        let title = "Фокус налево"
        let unicode = item(id: "unicode", title: title)

        XCTAssertEqual(
            CommandPaletteSearch.filterCommandItems([unicode], query: title.lowercased()).map(\.id), ["unicode"]
        )
        XCTAssertEqual(
            CommandPaletteSearch.filterCommandItems([unicode], query: title.uppercased()).map(\.id), ["unicode"]
        )
    }

    private func item(
        id: String,
        title: String,
        category: HotkeyCategory = .workspace,
        keywords: [String] = [],
        shortcutSearchTerms: [String] = []
    ) -> CommandPaletteCommandItem {
        CommandPaletteCommandItem(
            spec: ActionSpec(
                id: id,
                command: .openCommandPalette,
                title: title,
                keywords: keywords,
                category: category,
                visibility: .normal,
                layoutCompatibility: .shared,
                defaultBinding: .unassigned,
                ipcCommandName: nil
            ),
            shortcut: "Unassigned",
            hasShortcut: false,
            shortcutSearchTerms: shortcutSearchTerms,
            isLayoutCompatible: true
        )
    }

    private func makeController() -> WMController {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMCommandSearchTests-\(UUID().uuidString)", isDirectory: true)
        let settings = SettingsStore(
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
        let controller = WMController(
            settings: settings,
            windowFocusOperations: WindowFocusOperations(
                activateApp: { _ in },
                focusSpecificWindow: { _, _, _ in },
                raiseWindow: { _ in }
            )
        )
        addTeardownBlock { @MainActor in
            controller.hasStartedServices = false
            controller.workspaceBarManager.cleanup()
            controller.layoutRefreshController.resetState()
            controller.mouseEventHandler.cleanup()
            controller.surfaceReconciler.cleanup()
            controller.axManager.cleanup()
            await controller.workspaceBarManager.flushShellForQuit()
            try FileManager.default.removeItem(at: root)
        }
        return controller
    }
}
