// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import XCTest

@MainActor
final class AlignColumnCommandTests: XCTestCase {
    private let alignments: [(alignment: ColumnAlignment, command: IPCFocusCommand, name: IPCFocusCommandName)] = [
        (.left, .alignColumnLeft, .alignColumnLeft),
        (.center, .alignColumnCenter, .alignColumnCenter),
        (.right, .alignColumnRight, .alignColumnRight)
    ]

    private let modes: [(mode: CenterFocusedColumn, word: String, command: IPCSizingCommand)] = [
        (.never, "never", .setCenterFocusedColumnNever),
        (.always, "always", .setCenterFocusedColumnAlways),
        (.onOverflow, "on-overflow", .setCenterFocusedColumnOnOverflow)
    ]

    func testTheCLIAcceptsEachAlignmentAndNothingElse() throws {
        XCTAssertEqual(alignments.map(\.alignment), ColumnAlignment.allCases)
        for entry in alignments {
            let word = entry.alignment.rawValue
            let request = IPCCommandRequest(commandWords: ["align-column", word])
            XCTAssertEqual(request, .init(.focus(entry.command)))
            XCTAssertEqual(entry.name.rawValue, "align-column-\(word)")
            XCTAssertEqual(
                try JSONDecoder().decode(IPCCommandRequest.self, from: Data(#"{"name":"align-column-\#(word)"}"#.utf8)),
                request
            )
            XCTAssertEqual(
                HotkeyCommand(direct: .focus(entry.command)), .focusNavigation(.alignColumn(entry.alignment))
            )
            let descriptor = try XCTUnwrap(IPCAutomationManifest.commandDescriptor(for: .focus(entry.name)))
            XCTAssertEqual(descriptor.commandWords, ["align-column", word])
            XCTAssertEqual(descriptor.arguments.map(\.kind), [])
            XCTAssertEqual(descriptor.layoutCompatibility, .niri)
        }
        for words in [[], ["middle"], ["left", "right"], ["1"]] {
            XCTAssertNil(IPCCommandRequest(commandWords: ["align-column"] + words), "\(words)")
        }
    }

    func testCenterColumnStaysAsADeprecatedFormOfAlignColumnCenter() throws {
        XCTAssertEqual(IPCCommandRequest(commandWords: ["center-column"]), .init(.focus(.centerColumn)))
        XCTAssertEqual(HotkeyCommand(direct: .focus(.centerColumn)), .focusNavigation(.alignColumn(.center)))
        let descriptor = try XCTUnwrap(IPCAutomationManifest.commandDescriptor(for: .focus(.centerColumn)))
        XCTAssertEqual(descriptor.summary, "Deprecated: use align-column center.")
        XCTAssertEqual(descriptor.layoutCompatibility, .niri)
    }

    func testAlignmentActionsKeepTheCenterColumnIdAndAddTheTwoEdges() {
        let ids = ["alignColumn.left", "centerColumn", "alignColumn.right"]
        let specs = ActionCatalog.allSpecs().filter { ids.contains($0.id) }
        XCTAssertEqual(specs.map(\.id), ids)
        XCTAssertEqual(specs.map(\.command), ColumnAlignment.allCases.map { .focusNavigation(.alignColumn($0)) })
        XCTAssertEqual(
            specs.map(\.localizedTitle),
            ["Align Focused Column Left", "Center Focused Column", "Align Focused Column Right"]
        )
        XCTAssertEqual(specs.map(\.ipcCommandName), alignments.map { .focus($0.name) })
        for spec in specs {
            XCTAssertEqual(spec.defaultBinding, .unassigned, spec.id)
            XCTAssertEqual(spec.layoutCompatibility, .niri, spec.id)
            XCTAssertEqual(spec.visibility, .advanced, spec.id)
            XCTAssertEqual(spec.category, .layout, spec.id)
            XCTAssertEqual(spec.id == "centerColumn", !spec.keywords.contains("edge"), spec.id)
        }
    }

    func testTheCLIAcceptsEachCenterModeAndNothingElse() throws {
        XCTAssertEqual(modes.map(\.mode), CenterFocusedColumn.allCases)
        for entry in modes {
            let request = IPCCommandRequest(commandWords: ["set-center-focused-column", entry.word])
            XCTAssertEqual(request, .init(.sizing(entry.command)))
            XCTAssertEqual(entry.command.name.rawValue, "set-center-focused-column-\(entry.word)")
            XCTAssertEqual(HotkeyCommand(direct: .sizing(entry.command)), .sizing(.setCenterFocusedColumn(entry.mode)))
            let descriptor = try XCTUnwrap(IPCAutomationManifest.commandDescriptor(for: .sizing(entry.command.name)))
            XCTAssertEqual(descriptor.commandWords, ["set-center-focused-column", entry.word])
            XCTAssertEqual(descriptor.arguments.map(\.kind), [])
            XCTAssertEqual(descriptor.layoutCompatibility, .shared)
        }
        for words in [[], ["sometimes"], ["onOverflow"], ["never", "always"], ["toggle"]] {
            XCTAssertNil(IPCCommandRequest(commandWords: ["set-center-focused-column"] + words), "\(words)")
        }
    }

    func testCenterModeActionsResolveByHotkeyId() {
        let specs = ActionCatalog.allSpecs().filter { $0.id.hasPrefix("setCenterFocusedColumn.") }
        XCTAssertEqual(
            specs.map(\.id),
            ["setCenterFocusedColumn.never", "setCenterFocusedColumn.always", "setCenterFocusedColumn.onOverflow"]
        )
        XCTAssertEqual(specs.map(\.command), modes.map { .sizing(.setCenterFocusedColumn($0.mode)) })
        XCTAssertEqual(specs.map(\.localizedTitle), [
            "Center Focused Column: Never", "Center Focused Column: Always", "Center Focused Column: On Overflow"
        ])
        XCTAssertEqual(specs.map(\.ipcCommandName), modes.map { .sizing($0.command.name) })
        for spec in specs {
            XCTAssertEqual(spec.defaultBinding, .unassigned, spec.id)
            XCTAssertEqual(spec.layoutCompatibility, .shared, spec.id)
            XCTAssertEqual(spec.visibility, .advanced, spec.id)
        }
    }

    func testBothCommandsAreCallableFromLuau() async throws {
        let source = """
        omniwm.keymap.set('Hyper+1', omniwm.cmd.setCenterFocusedColumn('on-overflow'))
        omniwm.keymap.set('Hyper+2', omniwm.cmd.alignColumn('left'))
        omniwm.keymap.set('Hyper+3', omniwm.cmd.alignColumn('right'))
        omniwm.keymap.set('Hyper+4', omniwm.cmd.alignColumn('center'))
        omniwm.keymap.set('Hyper+5', omniwm.cmd.centerColumn())
        omniwm.keymap.set('Hyper+6', omniwm.cmd.setCenterFocusedColumn('always'))
        """
        let evaluation = try await ConfigScriptLoader().evaluate(
            Data(source.utf8), hyperMask: HyperKeyModifiers.default.carbonMask
        )
        XCTAssertEqual(evaluation.bindings.map(\.command), [
            .sizing(.setCenterFocusedColumn(.onOverflow)),
            .focusNavigation(.alignColumn(.left)),
            .focusNavigation(.alignColumn(.right)),
            .focusNavigation(.alignColumn(.center)),
            .focusNavigation(.alignColumn(.center)),
            .sizing(.setCenterFocusedColumn(.always))
        ])
    }

    func testSettingTheCenterModeRewritesOnlyItsValueInTheSettingsFile() throws {
        for (mode, previous) in [(CenterFocusedColumn.never, CenterFocusedColumn.always), (.always, .onOverflow), (
            .onOverflow, .never
        )] {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("AlignColumnCommandTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let storage = SettingsFilePersistence(directory: root, startWatching: false, deferSaves: false)
            let original = """
            -- strip settings
            return {
                gaps = { size = 7 }, -- keep
                niri = { centerFocusedColumn = "\(previous.rawValue)", alwaysCenterSingleColumn = true },
            }

            """
            try Data(original.utf8).write(to: storage.fileURL)
            let settings = SettingsStore(persistence: storage, runtimeState: RuntimeStateStore(directory: root))
            let controller = WMController(
                settings: settings,
                windowFocusOperations: .init(
                    activateApp: { _ in }, focusSpecificWindow: { _, _, _ in }, raiseWindow: { _ in }
                )
            )
            XCTAssertEqual(settings.niri.centerFocusedColumn, previous)

            XCTAssertTrue(controller.setCenterFocusedColumn(mode))
            XCTAssertFalse(controller.setCenterFocusedColumn(mode))
            settings.flushNow()

            XCTAssertEqual(settings.niri.centerFocusedColumn, mode)
            XCTAssertEqual(
                try String(contentsOf: storage.fileURL, encoding: .utf8),
                original.replacingOccurrences(of: "\"\(previous.rawValue)\"", with: "\"\(mode.rawValue)\"")
            )
        }
    }
}
