// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import XCTest

@MainActor
final class AlignColumnCommandTests: XCTestCase {
    private let alignments: [(alignment: ColumnAlignment, command: IPCFocusCommand)] = [
        (.left, .alignColumnLeft),
        (.center, .alignColumnCenter),
        (.right, .alignColumnRight)
    ]

    func testTheCLIAcceptsEachAlignmentAndNothingElse() throws {
        XCTAssertEqual(alignments.map(\.alignment), ColumnAlignment.allCases)
        for entry in alignments {
            let word = entry.alignment.rawValue
            let request = IPCCommandRequest(commandWords: ["align-column", word])
            XCTAssertEqual(request, .init(.focus(entry.command)))
            XCTAssertEqual(entry.command.name.rawValue, "align-column-\(word)")
            XCTAssertEqual(
                try JSONDecoder().decode(IPCCommandRequest.self, from: Data(#"{"name":"align-column-\#(word)"}"#.utf8)),
                request
            )
            XCTAssertEqual(
                HotkeyCommand(direct: .focus(entry.command)), .focusNavigation(.alignColumn(entry.alignment))
            )
            let descriptor = try XCTUnwrap(IPCAutomationManifest.commandDescriptor(for: .focus(entry.command.name)))
            XCTAssertEqual(descriptor.commandWords, ["align-column", word])
            XCTAssertEqual(descriptor.arguments.map(\.kind), [])
            XCTAssertEqual(descriptor.layoutCompatibility, .niri)
        }
        for words in [[], ["middle"], ["left", "right"], ["1"]] {
            XCTAssertNil(IPCCommandRequest(commandWords: ["align-column"] + words), "\(words)")
        }
    }

    func testReplacedCommandsAreRejectedByCLIAndIPC() {
        let removedForms = [
            ["center-column"],
            ["set-center-focused-column", "never"],
            ["set-center-focused-column", "always"],
            ["set-center-focused-column", "on-overflow"]
        ]
        for words in removedForms {
            XCTAssertNil(IPCCommandRequest(commandWords: words))
            let name = words.joined(separator: "-")
            let data = Data(#"{"name":"\#(name)"}"#.utf8)
            XCTAssertThrowsError(try JSONDecoder().decode(IPCCommandRequest.self, from: data))
        }
    }

    func testAlignmentActionsShareOneHotkeyFamily() {
        let ids = ColumnAlignment.allCases.map { "alignColumn.\($0.rawValue)" }
        let specs = ActionCatalog.allSpecs().filter { $0.id.hasPrefix("alignColumn.") }
        XCTAssertNil(ActionCatalog.spec(for: "centerColumn"))
        XCTAssertFalse(ActionCatalog.allSpecs().contains { $0.id.hasPrefix("setCenterFocusedColumn.") })
        XCTAssertEqual(specs.map(\.id), ids)
        XCTAssertEqual(specs.map(\.command), ColumnAlignment.allCases.map { .focusNavigation(.alignColumn($0)) })
        XCTAssertEqual(
            specs.map(\.title),
            ["Align Focused Column Left", "Center Focused Column", "Align Focused Column Right"]
        )
        XCTAssertEqual(specs.map(\.ipcCommandName), alignments.map { .focus($0.command.name) })
        for spec in specs {
            XCTAssertEqual(spec.defaultBinding, .unassigned, spec.id)
            XCTAssertEqual(spec.layoutCompatibility, .niri, spec.id)
            XCTAssertEqual(spec.visibility, .advanced, spec.id)
            XCTAssertEqual(spec.category, .layout, spec.id)
            XCTAssertEqual(spec.id == "alignColumn.center", !spec.keywords.contains("edge"), spec.id)
        }
    }

    func testAlignmentCommandsAreCallableFromLuau() async throws {
        let source = alignments.enumerated().map { index, entry in
            "omniwm.keymap.set('Hyper+\(index + 1)', omniwm.cmd.alignColumn('\(entry.alignment.rawValue)'))"
        }.joined(separator: "\n")
        let evaluation = try await ConfigScriptLoader().evaluate(
            Data(source.utf8), hyperMask: HyperKeyModifiers.default.carbonMask
        )
        XCTAssertEqual(
            evaluation.bindings.map(\.command),
            alignments.map { .focusNavigation(.alignColumn($0.alignment)) }
        )
    }

    func testReplacedCommandsAreRejectedByLuau() async throws {
        for (member, arguments) in [("centerColumn", ""), ("setCenterFocusedColumn", "'always'")] {
            let source = "omniwm.cmd.\(member)(\(arguments))"
            do {
                _ = try await ConfigScriptLoader().evaluate(
                    Data(source.utf8), hyperMask: HyperKeyModifiers.default.carbonMask
                )
                XCTFail("Expected \(source) to be rejected")
            } catch let error as ConfigScriptError {
                XCTAssertTrue(error.message.contains("Unknown command member '\(member)'."), error.message)
            }
        }
    }
}
