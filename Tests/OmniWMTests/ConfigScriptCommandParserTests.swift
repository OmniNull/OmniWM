// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import OmniWMScriptHost
import XCTest

final class ConfigScriptCommandParserTests: XCTestCase {
    private static let openTokens: [IPCCommandArgumentKind: [String]] = [
        .appID: ["test.app", ""],
        .workspaceNumber: ["1", "3", "0", "-1", "x"],
        .columnIndex: ["1", "2", "0", "x"],
        .windowIndex: ["1", "2", "0", "x"],
        .sizeChange: ["+10%", "50%", "-5", "x", ""],
        .dimmingStrength: dimmingStrengthTokens
    ]

    private static var dimmingStrengthTokens: [String] {
        let range = IPCInactiveDimmingStrength.range
        return [range.lowerBound, range.upperBound, range.lowerBound.nextDown, range.upperBound.nextUp]
            .map { String($0) } + ["nan", "x", ""]
    }

    private static let groupsByWord = Dictionary(
        uniqueKeysWithValues: ConfigScriptCommandParser.inventory().enumerated().map { index, group in (
            group.word,
            index
        ) }
    )

    func testEveryManifestCommandAndArgumentParsesLikeTheCLIParser() throws {
        var checked = 0
        for descriptor in IPCAutomationManifest.commandDescriptors {
            let choices = try descriptor.arguments.map { argument in
                try argument.kind.literalValues.map { $0 + ["not-a-value"] }
                    ?? XCTUnwrap(Self.openTokens[argument.kind], argument.kind.rawValue)
            }
            for arguments in Self.product(choices) {
                assertSameRequest(descriptor.commandWords + arguments, kinds: descriptor.arguments.map(\.kind))
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, IPCAutomationManifest.commandDescriptors.count)
    }

    func testDimmingStrengthTakesOnlyFiniteNumbersFromScripts() throws {
        let group = try XCTUnwrap(Self.groupsByWord["set-inactive-dimming"])
        let range = IPCInactiveDimmingStrength.range
        for number in [range.lowerBound, InactiveWindowDimming.default.strength, range.upperBound] {
            withWords([Array("strength".utf8), []], numbers: [nil, number]) { words in
                XCTAssertEqual(
                    ConfigScriptCommandParser.request(group: group, words),
                    .inactiveDimming(.setStrength(number))
                )
                XCTAssertEqual(
                    ConfigScriptCommandParser.text(group: group, words), "set-inactive-dimming strength \(number)"
                )
            }
        }
        withWords([Array("strength".utf8), Array(String(range.upperBound).utf8)]) { words in
            XCTAssertNil(ConfigScriptCommandParser.request(group: group, words))
        }
        withWords([Array("strength".utf8), []], numbers: [nil, range.upperBound.nextUp]) { words in
            XCTAssertNil(ConfigScriptCommandParser.request(group: group, words))
        }
        let other = try XCTUnwrap(Self.groupsByWord["switch-workspace"])
        withWords([[]], numbers: [range.upperBound]) { words in
            XCTAssertNil(ConfigScriptCommandParser.request(group: other, words))
        }
    }

    func testWrongArityAndBadTextAreRejected() throws {
        for descriptor in IPCAutomationManifest.commandDescriptors {
            assertSameRequest(descriptor.commandWords + descriptor.arguments.map { _ in "1" } + ["extra"])
            if !descriptor.arguments.isEmpty { assertSameRequest(descriptor.commandWords) }
        }
        for words in [["focus-monitor", "sideways"], ["switch-workspace"], ["focus", "left", "up"]] {
            assertSameRequest(words)
        }
        let group = try XCTUnwrap(Self.groupsByWord[IPCCommandName.shellAppOpen.rawValue])
        withWords([[0xFF]]) { words in
            XCTAssertNil(ConfigScriptCommandParser.request(group: group, words))
        }
        withWords([]) { words in
            XCTAssertNil(ConfigScriptCommandParser.request(group: Self.groupsByWord.count, words))
        }
    }

    private func assertSameRequest(
        _ words: [String], kinds: [IPCCommandArgumentKind] = [], file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let word = words.first, let group = Self.groupsByWord[word] else {
            return XCTFail("Expected a command group for \(words)", file: file, line: line)
        }
        let tail = Array(words.dropFirst())
        let firstArgument = tail.count - kinds.count
        let numbers = tail.indices.map { index in
            index >= firstArgument && kinds[index - firstArgument].acceptsConfigNumber ? Double(tail[index]) : nil
        }
        let request = withWords(tail.map { Array($0.utf8) }, numbers: numbers) { buffer in
            ConfigScriptCommandParser.request(group: group, buffer)
        }
        XCTAssertEqual(
            request,
            IPCCommandRequest(commandWords: words)?.command,
            words.joined(separator: " "),
            file: file,
            line: line
        )
    }

    private func withWords<Result>(
        _ words: [[UInt8]],
        numbers: [Double?] = [],
        _ body: (UnsafeBufferPointer<omni_config_word>) -> Result
    ) -> Result {
        withConfigSpans(words) { spans in
            spans.enumerated().map { index, span in
                let number = index < numbers.count ? numbers[index] : nil
                return omni_config_word(text: span, selector: 0, number: number ?? 0, numeric: number != nil)
            }.withUnsafeBufferPointer(body)
        }
    }

    private static func product(_ choices: [[String]]) -> [[String]] {
        choices.reduce([[]]) { partial, options in partial.flatMap { prefix in options.map { prefix + [$0] } } }
    }
}
