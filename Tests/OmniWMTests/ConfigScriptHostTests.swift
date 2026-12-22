// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import OmniWMScriptHost
import XCTest

final class ConfigScriptHostTests: XCTestCase {
    private func evaluate(_ text: String, hyperMask: UInt32 = HyperKeyModifiers.default.carbonMask) async throws
        -> ConfigScriptEvaluation
    {
        try await ConfigScriptLoader().evaluate(Data(text.utf8), hyperMask: hyperMask)
    }

    private func rejection(_ text: String) async throws -> ConfigScriptError {
        var failure: ConfigScriptError?
        do {
            _ = try await evaluate(text)
        } catch let error as ConfigScriptError {
            failure = error
        }
        return try XCTUnwrap(failure, "Expected the complete configuration to be rejected: \(text)")
    }

    func testConstructsTypedNativeActionsAndReportsDeclarationLines() async throws {
        let fine = 4
        let wide = 12
        let source = [
            "local wm = omniwm",
            "local fine = wm.cmd.setContainerPrimarySpan('+\(fine)%')",
            "wm.keymap.set('Control+Option+J', fine)",
            "wm.keymap.set('Control+Option+K', wm.cmd.setContainerPrimarySpan('+\(wide)%'))",
            "wm.keymap.set('Hyper+F', wm.cmd.focus('previous'))"
        ]
        let mask = UInt32(cmdKey | optionKey)
        let result = try await evaluate(source.joined(separator: "\n"), hyperMask: mask)
        XCTAssertEqual(result.bindings.map(\.command), [
            .sizing(.setContainerPrimarySpan(.adjustProportion(Double(fine)))),
            .sizing(.setContainerPrimarySpan(.adjustProportion(Double(wide)))),
            .focusNavigation(.previous)
        ])
        XCTAssertEqual(
            result.bindings.map(\.line),
            source.indices.filter { source[$0].hasPrefix("wm.keymap") }.map { $0 + 1 }
        )
        XCTAssertEqual(result.bindings.last?.chord, KeyBinding(keyCode: UInt32(kVK_ANSI_F), modifiers: mask))
        #if DEBUG || OMNIWM_LIVE_CHECKS
            XCTAssertGreaterThan(result.peakBytes, 0)
            XCTAssertLessThanOrEqual(result.peakBytes, ConfigScriptLoader.heapLimit)
        #else
            XCTAssertEqual(result.peakBytes, 0)
        #endif
    }

    func testNativeParserAndBindingValidationReportTheFailingLineEvenWhenCaught() async throws {
        let prefix = ["local wm = omniwm", "local action = wm.cmd.openCommandPalette()"]
        let cases = [
            ("wm.cmd.setContainerPrimarySpam('+4%')", "Unknown command member 'setContainerPrimarySpam'."),
            ("wm.cmd.setContainerPrimarySpan('wide')", "Invalid arguments"),
            ("wm.cmd.switchWorkspace('slot', '0')", "Invalid arguments"),
            ("wm.cmd.switchWorkspace()", "Invalid arguments"),
            ("wm.cmd.switchWorkspace('2', 'slot')", "Invalid arguments"),
            ("wm.cmd.openCommandPalette('commands', 'extra')", "Invalid arguments"),
            ("wm.cmd.switchWorkspace(true)", "expected a string token"),
            ("wm.keymap.set('Unassigned', action)", "Invalid keyboard chord"),
            ("wm.keymap.set('Control+UnknownKey', action)", "Invalid keyboard chord"),
            ("wm.cmd[string.char(255)]()", "UTF-8"),
            ("wm.cmd.appOpen(string.char(255))", "UTF-8")
        ]
        for (statement, expected) in cases {
            let failure = try await rejection((prefix + ["pcall(function() \(statement) end)"]).joined(separator: "\n"))
            XCTAssertEqual(failure.line, prefix.count + 1, statement)
            XCTAssertTrue(failure.message.contains(expected), failure.message)
        }
        let forged = try await rejection((prefix + ["pcall(wm.keymap.set, 'Option+J', {})"]).joined(separator: "\n"))
        XCTAssertEqual(forged.line, prefix.count + 1)
    }

    func testNativeEffectsValidateArgumentShapePathsAndByteBounds() async throws {
        let wordLimit = Int(OMNI_CONFIG_ARG_BYTE_LIMIT)
        let word = "string.rep('x', \(wordLimit))"
        let wordsAtLimit = Int(OMNI_CONFIG_ARGV_BYTE_LIMIT) / wordLimit
        let valid = [
            "wm.act.openApp(string.rep('a', \(OMNI_CONFIG_BUNDLE_BYTE_LIMIT)))",
            "wm.act.notify(string.rep('a', \(OMNI_CONFIG_NOTICE_BYTE_LIMIT)))",
            "wm.act.launch(table.create(\(OMNI_CONFIG_ARGC_LIMIT), 'x'))",
            "wm.act.launch(table.create(\(wordsAtLimit), \(word)))"
        ]
        _ = try await evaluate((["local wm = omniwm"] + valid).joined(separator: "\n"))
        let invalid = [
            "wm.act.openApp('')", "wm.act.openApp('Not an app ID')", "wm.act.notify('')",
            "wm.act.openApp(string.rep('a', \(OMNI_CONFIG_BUNDLE_BYTE_LIMIT + 1)))",
            "wm.act.notify(string.rep('a', \(OMNI_CONFIG_NOTICE_BYTE_LIMIT + 1)))", "wm.act.notify(string.char(255))",
            "wm.act.launch('one string')", "wm.act.launch({})", "wm.act.launch({ '' })",
            "wm.act.launch({ 'relative/program' })",
            "wm.act.launch({ [1] = 'program', [3] = 'hole' })", "wm.act.launch({ 'program', named = 'extra' })",
            "wm.act.launch({ 'program', true })", "wm.act.launch({ 'program', string.char(0) })",
            "wm.act.launch(table.create(\(OMNI_CONFIG_ARGC_LIMIT + 1), 'x'))",
            "wm.act.launch({ 'program', string.rep('x', \(wordLimit + 1)) })",
            "wm.act.launch(table.create(\(wordsAtLimit + 1), \(word)))"
        ]
        for call in invalid {
            let script = ["local wm = omniwm", call]
            let failure = try await rejection(script.joined(separator: "\n"))
            XCTAssertEqual(failure.line, script.count, call)
            XCTAssertFalse(failure.message.isEmpty, call)
        }
    }

    func testEveryManifestCommandCanBeConstructedInLuau() async throws {
        let inventory = ConfigScriptCommandParser.inventory()
        let forms = inventory.flatMap { group in group.forms.map { (group.member, $0) } }
        let prefixes = ["Control", "Option", "Command", "Control+Option", "Control+Command"]
        let chords = prefixes.flatMap { prefix in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { "\(prefix)+\($0)" } }
        XCTAssertGreaterThanOrEqual(chords.count, forms.count)
        let cases = try zip(chords, forms).map { chord, form in
            let (member, descriptor) = form
            let firstPositiveIndex = "1"
            let arguments = descriptor.arguments.map { $0.literalValues?.first ?? firstPositiveIndex }
            let words = descriptor.commandWords + arguments
            let request = try XCTUnwrap(IPCCommandRequest(commandWords: words), descriptor.sortKey)
            XCTAssertEqual(request.name, descriptor.name, descriptor.sortKey)
            let command = try XCTUnwrap(HotkeyCommand(direct: request.command), descriptor.sortKey)
            let literals = descriptor.commandWords.dropFirst().map(\.debugDescription)
                + zip(descriptor.arguments, arguments).map { $0.acceptsConfigNumber ? $1 : $1.debugDescription }
            let parameters = literals.joined(separator: ", ")
            return ("omniwm.keymap.set('\(chord)', omniwm.cmd.\(member)(\(parameters)))", command)
        }
        let result = try await evaluate(cases.map(\.0).joined(separator: "\n"))
        XCTAssertEqual(result.bindings.map(\.command), cases.map(\.1))
    }

    func testNumericSelectorsConstructTheSameActionsAsTheCLIWords() async throws {
        var source: [String] = []
        var expected: [HotkeyCommand] = []
        let scratchpads = IPCScratchpadSlots.range
        let workspaces = [1, Int(OMNI_CONFIG_MAX_SAFE_INTEGER)]
        let chords = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        for group in ConfigScriptCommandParser.inventory() {
            for descriptor in group.forms {
                let kinds = descriptor.arguments
                guard let selector = kinds.firstIndex(where: {
                    [.workspaceNumber, .columnIndex, .windowIndex, .scratchpadIndex].contains($0)
                }) else { continue }
                let indices = kinds[selector] == .scratchpadIndex
                    ? [scratchpads.lowerBound, scratchpads.upperBound] : workspaces
                for index in indices {
                    var arguments = kinds.map { $0.literalValues?.first ?? "" }
                    arguments[selector] = String(index)
                    let words = descriptor.commandWords + arguments
                    let request = try XCTUnwrap(IPCCommandRequest(commandWords: words), descriptor.sortKey)
                    expected.append(try XCTUnwrap(HotkeyCommand(direct: request.command), descriptor.sortKey))
                    let literals = descriptor.commandWords.dropFirst().map(\.debugDescription)
                    let parameters = literals + arguments.enumerated().map { offset, word in
                        offset == selector ? word : word.debugDescription
                    }
                    let chord = chords[chords.index(chords.startIndex, offsetBy: source.count)]
                    source
                        .append(
                            "omniwm.keymap.set('Option+\(chord)', omniwm.cmd.\(group.member)(\(parameters.joined(separator: ", "))))"
                        )
                }
            }
        }
        XCTAssertFalse(expected.isEmpty)
        let result = try await evaluate(source.joined(separator: "\n"))
        XCTAssertEqual(result.bindings.map(\.command), expected)
    }

    func testInvalidNumericSelectorsAreRejectedAtTheirCallSites() async throws {
        let bound = OMNI_CONFIG_MAX_SAFE_INTEGER
        let unsafeNumbers = ["0", "-1", "1 / 2", "0 / 0", "math.huge", "-math.huge", "\(bound) + 1"]
        let badSelectors = unsafeNumbers.map { ("switchWorkspace(\($0))", "positive safe integer") }
        let pastScratchpads = IPCScratchpadSlots.range.upperBound + 1
        let wrongKinds = [
            "scratchpad('toggle', \(pastScratchpads))", "switchWorkspace(1, 'slot')",
            "setContainerPrimarySpan(1)", "appOpen(1)", "focus(1)", "setVisibleContainers(1)"
        ].map { ($0, "Invalid arguments") }
        let prefix = "local cmd = omniwm.cmd"
        for (call, diagnostic) in badSelectors + wrongKinds {
            let source = [prefix, "pcall(function() cmd.\(call) end)"]
            let failure = try await rejection(source.joined(separator: "\n"))
            XCTAssertEqual(failure.line, source.count, call)
            XCTAssertTrue(failure.message.contains(diagnostic), failure.message)
        }
    }

    func testOverlappingSidedChordReportsTheOriginalDeclaration() async throws {
        let original = ["local wm = omniwm", "wm.keymap.set('Option+J', wm.cmd.openCommandPalette())"]
        let overlapping = "wm.keymap.set('Left Option+J', wm.cmd.focus('previous'))"
        let failure = try await rejection((original + [overlapping]).joined(separator: "\n"))
        XCTAssertEqual(failure.line, original.count + 1)
        XCTAssertTrue(failure.message.contains("init.luau:\(original.count)"), failure.message)
    }

    func testHostExposesOnlyConfigServicesAndFreezesItsTables() async throws {
        let result = try await evaluate("""
        assert(ui == nil and type(require) == "function" and io == nil and package == nil)
        assert(omniwm.data == nil and type(omniwm.dispatch) == "function" and type(omniwm.log) == "function")
        assert(type(omniwm.openApp) == "function" and type(omniwm.launch) == "function" and type(omniwm.notify) == "function")
        assert(wm == nil and table.isfrozen(omniwm.cmd))
        assert(not pcall(function() omniwm.cmd = nil end))
        assert(not pcall(function() omniwm.cmd.openCommandPalette = nil end))
        assert(not pcall(function() omniwm.keymap.set = nil end))
        assert(table.isfrozen(omniwm.act) and not pcall(function() omniwm.act.notify = nil end))
        local action = omniwm.cmd.openCommandPalette()
        omniwm.keymap.set(string.upper("j"), action)
        """)
        XCTAssertEqual(result.bindings.map(\.command), [.openCommandPalette])
    }

    func testCompileAndRuntimeDiagnosticsKeepTheSourceLine() async throws {
        let prefix = ["local wm = omniwm"]
        for invalid in ["local broken = )", "error('runtime failure')"] {
            let failure = try await rejection((prefix + [invalid]).joined(separator: "\n"))
            XCTAssertEqual(failure.line, prefix.count + 1, failure.message)
        }
    }

    func testExecutionHeapAndAggregateStringBytesAreBounded() async throws {
        let timeout = try await rejection("pcall(function() while true do end end)")
        XCTAssertTrue(timeout.message.localizedCaseInsensitiveContains("budget"), timeout.message)
        let heap = try await rejection("return string.rep('a', \(ConfigScriptLoader.heapLimit))")
        XCTAssertTrue(heap.message.localizedCaseInsensitiveContains("memory"), heap.message)
        let bytes = try await rejection("""
        local action = omniwm.cmd.openCommandPalette()
        omniwm.keymap.set(string.rep("a", \(ConfigScriptLoader.sourceLimit)), action)
        """)
        XCTAssertTrue(bytes.message.localizedCaseInsensitiveContains("byte limit"), bytes.message)
    }

    func testRulesValidateRawScalarFieldsAndRetainOnlyAcceptedNativeValues() async throws {
        let identifier = UUID()
        let fields = [
            "id = '\(identifier.uuidString)'", "bundleId = 'com.example.app'", "appNameSubstring = 'Sample'",
            "titleRegex = '^[Ee]ditor'", "axRole = 'AXWindow'", "axSubrole = 'AXStandardWindow'",
            "layout = 'float'", "assignToWorkspace = '2'", "assignToWorkspaceForAllWindows = true",
            "minWidth = 240", "minHeight = 120", "initialContainerPrimarySpan = 0.5"
        ]
        let declaration = "omniwm.rule { " + fields.joined(separator: ", ") + " }"
        let result = try await evaluate(declaration)
        let native = try XCTUnwrap(result.rules.first).rule
        XCTAssertEqual(native, AppRule(
            id: identifier, bundleId: "com.example.app", appNameSubstring: "Sample",
            titleRegex: "^[Ee]ditor", axRole: "AXWindow", axSubrole: "AXStandardWindow", layout: .float,
            assignToWorkspace: "2", assignToWorkspaceForAllWindows: true,
            initialContainerPrimarySpan: 0.5, minWidth: 240, minHeight: 120
        ))
        for (fields, reason) in [
            ("titleRegex = 'editor', titleSubstring = 'edit', layout = 'tile'", "either"),
            ("bundleId = 'app', titleRegex = '[', layout = 'tile'", ""),
            ("bundleId = 'app', scratchpad = 1.5", "type"),
            ("bundleId = 'app', scratchpad = 1, layout = 'tile'", "float"),
            ("bundleId = 'app', minWidth = '123'", "type"),
            ("bundleId = 'app', layout = 'unknown'", "layout"),
            ("bundleId = 'app', id = 'bad', layout = 'tile'", "UUID"),
            ("bundleID = 'app', layout = 'tile'", "Unknown rule field"),
            ("bundleId = 'app', effect = {}", "strings, numbers or booleans")
        ] {
            let failure = try await rejection("pcall(function() omniwm.rule { " + fields + " } end)")
            XCTAssertEqual(failure.line, 1, fields)
            XCTAssertFalse(failure.message.isEmpty)
            if !reason.isEmpty { XCTAssertTrue(failure.message.contains(reason), failure.message) }
        }
    }

    func testImplicitRuleIDsAreStableAcrossLineMovesAndDuplicateExplicitIDsFail() async throws {
        let declaration = "omniwm.rule { bundleId = 'app', layout = 'tile' }"
        let first = try await evaluate(declaration)
        let moved = try await evaluate("\n" + declaration)
        XCTAssertEqual(first.rules.first?.rule, moved.rules.first?.rule)
        XCTAssertNotEqual(first.rules.first?.line, moved.rules.first?.line)
        let id = UUID().uuidString
        let explicit = "omniwm.rule{ id='\(id)', bundleId='app', layout='float' }"
        let duplicate = try await rejection(explicit + "\n" + explicit)
        XCTAssertEqual(duplicate.line, 2)
        XCTAssertTrue(duplicate.message.contains("init.luau:1"), duplicate.message)
    }

    func testTruncatedMessagesEndOnScalars() async throws {
        let unexpected = String(repeating: "🧪", count: Int(OMNI_CONFIG_ERROR_CAPACITY))
        for code in ["omniwm.cmd['\(unexpected)']()", "error('\(unexpected)')"] {
            let error = try await rejection(code)
            XCTAssertTrue(error.message.contains("🧪"))
            XCTAssertFalse(error.message.contains("�"))
        }
    }

    func testHostCapsBoundActionAndBindingCountsBeforeNativeStaging() {
        let limit = Int(OMNI_CONFIG_DECLARATION_LIMIT)
        let loops = [
            "omniwm.cmd.openCommandPalette()",
            "omniwm.keymap.set('Option+J', action)",
            "omniwm.on('workspace.active', function() end)"
        ]
        for statement in loops {
            for count in [limit, limit + 1] {
                let firstAction = statement.contains("keymap") ? "local action = omniwm.cmd.openCommandPalette()" : ""
                let script = "\(firstAction)\nfor i = 1, \(count) do \(statement) end"
                var callbacks = omni_config_callbacks(
                    resolve: { _, _, _, _, _, actionID, _, _ in
                        actionID?.pointee = 0
                        return omni_config_live_vm_count() > 0
                    },
                    bind: { _, _, _, _, _, _, _ in true }, read_module: nil, rule: nil,
                    bind_function: nil, dispatch: nil, log: nil,
                    named_function: { _, event, _, _, _, _, _, _ in event },
                    effect: nil, window: nil, mark: nil, workspace: nil, rule_apply: nil, shell_control: nil,
                    dwindle: nil, mode: nil,
                    store: omni_config_store_callbacks(), launch_capture: nil, batch: nil, placement: nil, focus: nil
                )
                var stats = omni_config_stats()
                var message = [CChar](repeating: 0, count: 256)
                let status = script.withCString { pointer in
                    omni_config_evaluate(
                        "@init.luau", omni_config_span(data: pointer, length: script.utf8.count),
                        ConfigScriptLoader.heapLimit, ConfigScriptLoader.cpuBudget, &callbacks, nil,
                        &stats, &message, message.count
                    )
                }
                XCTAssertEqual(status == OMNI_OK, count == limit, "\(statement), \(count)")
            }
        }
    }
}

func assertConfigVMEntries(
    _ expected: UInt64,
    since start: UInt64,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    #if DEBUG || OMNIWM_LIVE_CHECKS
        XCTAssertEqual(omni_config_vm_entry_count() - start, expected, file: file, line: line)
    #else
        XCTAssertEqual(omni_config_vm_entry_count(), 0, file: file, line: line)
    #endif
}
