// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
@testable import OmniWMCtl
import OmniWMIPC
import XCTest

final class CLIRendererOutputTests: XCTestCase {
    private func windowResponse(title: String) -> IPCResponse {
        windowResponse(titles: [title])
    }

    private func windowResponse(titles: [String], workspace: IPCWorkspaceRef? = nil) -> IPCResponse {
        return IPCResponse.success(
            id: "1",
            kind: .query,
            result: IPCResult(
                windows: IPCWindowsQueryResult(
                    windows: titles.enumerated().map { index, title in
                        IPCWindowQuerySnapshot(id: "w-\(index)", workspace: workspace, title: title)
                    }
                )
            )
        )
    }

    func testAFailedWriteIsNotTreatedAsALostConnection() throws {
        let readOnly = try XCTUnwrap(FileHandle(forReadingAtPath: "/dev/null"))
        XCTAssertThrowsError(try readOnly.write(contentsOf: Data([0]))) {
            XCTAssertFalse(CLIRuntimeOutput.isTransportError($0))
        }
    }

    func testTSVEscapesNewlineAndTabInWindowTitle() throws {
        let response = windowResponse(title: "Progress\tbar\r\nsecond")
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let body = text.trimmingCharacters(in: .newlines)
        let lines = body.components(separatedBy: "\n")

        XCTAssertEqual(lines.count, 2)

        let dataFields = lines[1].components(separatedBy: "\t")
        XCTAssertEqual(dataFields.count, 10)
        XCTAssertEqual(dataFields[3], "Progress bar  second")
    }

    func testTableKeepsTitleOnSingleRow() throws {
        let response = windowResponse(title: "Progress\tbar\r\nsecond")
        let output = try CLIRenderer.responseOutput(response, format: .table)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let body = text.trimmingCharacters(in: .newlines)
        let lines = body.components(separatedBy: "\n")

        XCTAssertEqual(lines.count, 3)
        XCTAssertFalse(body.contains("\t"))
        XCTAssertFalse(body.contains("\r"))
        XCTAssertTrue(lines[2].contains("Progress bar  second"))
    }

    func testShellWidgetsRenderAsATableAndRoundTrip() throws {
        let result = IPCResult(shellWidgets: IPCShellWidgetsQueryResult(profile: "default", widgets: [
            IPCShellWidget(
                name: "clock",
                source: "/s/default/widgets/clock/init.luau",
                state: "loaded",
                error: nil,
                problems: ["ui.box: \"width\" is not a property."],
                placements: ["trailing", "drawer controls"]
            ),
            IPCShellWidget(
                name: "broken",
                source: "/s/widgets/broken/init.luau",
                state: "failed",
                error: "init.luau:1: oops",
                placements: []
            )
        ], problems: ["shell.luau: unknown key trailling"]))
        let output = try CLIRenderer.responseOutput(.success(id: "1", kind: .query, result: result), format: .tsv)
        let lines = try XCTUnwrap(String(data: output.data, encoding: .utf8)).trimmingCharacters(in: .newlines)
            .components(separatedBy: "\n")
        XCTAssertEqual(lines, [
            "WIDGET\tSTATE\tPLACEMENTS\tSOURCE\tERROR",
            "clock\tloaded\ttrailing, drawer controls\t/s/default/widgets/clock/init.luau\t-",
            "broken\tfailed\t-\t/s/widgets/broken/init.luau\tinit.luau:1: oops"
        ])
        XCTAssertEqual(try JSONDecoder().decode(IPCResult.self, from: JSONEncoder().encode(result)), result)

        let table = try CLIRenderer.responseOutput(.success(id: "1", kind: .query, result: result), format: .table)
        let text = try XCTUnwrap(String(data: table.data, encoding: .utf8)).trimmingCharacters(in: .newlines)
        XCTAssertTrue(text.hasSuffix(
            "\n\nProblems:\n  shell.luau: unknown key trailling\n  clock: ui.box: \"width\" is not a property."
        ))
    }

    func testShellRenderPrintsItsSizeAndOneLinePerMistakeOrItsError() throws {
        let drawn = IPCResponse.success(
            id: "drawn", kind: .shell, status: .executed,
            result: IPCResult(shellRender: IPCShellRenderResult(
                points: IPCSize(width: 57, height: 24), pixels: IPCSize(width: 114, height: 48),
                problems: ["first\nmistake", "second mistake"]
            ))
        )
        let failed = IPCResponse.failure(
            id: "failed", kind: .shell, code: .renderFailed,
            result: IPCResult(shellRender: IPCShellRenderResult(error: "init.luau:2: oops", problems: ["a mistake"]))
        )
        for (response, exitCode, text) in [
            (drawn, CLIExitCode.success, "114x48 pixels\nfirst mistake\nsecond mistake\n"),
            (failed, .rejected, "error: render_failed\ninit.luau:2: oops\na mistake\n")
        ] {
            XCTAssertEqual(CLIRenderer.exitCode(for: response), exitCode)
            let output = try CLIRenderer.responseOutput(response, format: .text)
            XCTAssertEqual(String(decoding: output.data, as: UTF8.self), text)
            let json = try CLIRenderer.responseOutput(response, format: .json)
            XCTAssertEqual(try IPCWire.decodeResponse(from: json.data), response)
        }
    }

    func testPlainTitleIsUnchanged() throws {
        let response = windowResponse(title: "Clean title")
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let dataRow = try XCTUnwrap(text.split(separator: "\n").last)
        let dataFields = dataRow.split(separator: "\t", omittingEmptySubsequences: false)
        XCTAssertEqual(dataFields[3], "Clean title")
    }

    func testHumanReadableFormatsReplaceTerminalControls() throws {
        let title = "NUL\u{0}TAB\tLF\nCR\rESC\u{1B}DEL\u{7F}C1\u{80}NEL\u{85}CSI\u{9B}LS\u{2028}PS\u{2029}END"
        let expectedTitle = "NUL TAB LF CR ESC DEL C1 NEL CSI LS PS END"
        let response = windowResponse(title: title)

        let tsvOutput = try CLIRenderer.responseOutput(response, format: .tsv)
        let tsvText = try XCTUnwrap(String(data: tsvOutput.data, encoding: .utf8))
        let dataRow = try XCTUnwrap(tsvText.split(separator: "\n").last)
        let dataFields = dataRow.split(separator: "\t", omittingEmptySubsequences: false)
        XCTAssertEqual(dataFields[3], Substring(expectedTitle))

        for format in [CLIOutputFormat.table, .text] {
            let output = try CLIRenderer.responseOutput(response, format: format)
            let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
            let dataRow = try XCTUnwrap(text.split(separator: "\n").last)
            XCTAssertTrue(dataRow.contains(expectedTitle))
        }
    }

    func testTSVPreservesUnicodeFormatScalars() throws {
        let title = "Résumé 👩‍💻"
        let response = windowResponse(title: title)
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let dataRow = try XCTUnwrap(text.split(separator: "\n").last)
        let dataFields = dataRow.split(separator: "\t", omittingEmptySubsequences: false)
        XCTAssertEqual(dataFields[3], Substring(title))
    }

    func testJSONPreservesTerminalControls() throws {
        let response = windowResponse(title: "ESC\u{1B}CSI\u{9B}LS\u{2028}PS\u{2029}")
        let output = try CLIRenderer.responseOutput(response, format: .json)
        XCTAssertEqual(try IPCWire.decodeResponse(from: output.data), response)
    }

    func testNDJSONResponseAndEventAreCompactSingleLines() throws {
        let response = IPCResponse.success(
            id: "sub",
            kind: .subscribe,
            status: .subscribed,
            result: IPCResult(subscribed: IPCSubscribeResult(channels: [.focus]))
        )
        let responseOutput = try CLIRenderer.responseOutput(response, format: .ndjson)
        XCTAssertEqual(responseOutput.data, try IPCWire.encodeResponseLine(response, prettyPrinted: false))
        XCTAssertEqual(responseOutput.data.filter { $0 == 0x0A }.count, 1)

        let event = IPCEventEnvelope.success(
            id: "evt",
            channel: .displayChanged,
            result: IPCResult(displays: IPCDisplaysQueryResult(displays: []))
        )
        let eventOutput = try CLIRenderer.eventOutput(event, format: .ndjson)
        XCTAssertEqual(eventOutput.data, try IPCWire.encodeEventLine(event, prettyPrinted: false))
        XCTAssertEqual(eventOutput.data.filter { $0 == 0x0A }.count, 1)
    }

    func testJSONOutputStaysPrettyPrinted() throws {
        let response = IPCResponse.success(
            id: "sub",
            kind: .subscribe,
            status: .subscribed,
            result: IPCResult(subscribed: IPCSubscribeResult(channels: [.focus]))
        )
        XCTAssertEqual(
            try CLIRenderer.responseOutput(response, format: .json).data,
            try IPCWire.encodeResponseLine(response, prettyPrinted: true)
        )
        let event = IPCEventEnvelope.success(
            id: "evt",
            channel: .displayChanged,
            result: IPCResult(displays: IPCDisplaysQueryResult(displays: []))
        )
        XCTAssertEqual(
            try CLIRenderer.eventOutput(event, format: .json).data,
            try IPCWire.encodeEventLine(event, prettyPrinted: true)
        )
    }

    func testWindowIdColumnIsAppendedOnlyWhenPresent() throws {
        let response = IPCResponse.success(
            id: "1",
            kind: .query,
            result: IPCResult(windows: IPCWindowsQueryResult(windows: [IPCWindowQuerySnapshot(
                id: "ow_a",
                windowId: 42
            )]))
        )
        let text = try XCTUnwrap(String(
            data: try CLIRenderer.responseOutput(response, format: .tsv).data,
            encoding: .utf8
        ))
        let lines = text.split(separator: "\n")
        let headers = try XCTUnwrap(lines.first).split(separator: "\t", omittingEmptySubsequences: false)
        let column = try XCTUnwrap(headers.firstIndex(of: "WINDOW ID"))
        XCTAssertEqual(lines[1].split(separator: "\t", omittingEmptySubsequences: false)[column], "42")

        let omitted = IPCResponse.success(
            id: "2",
            kind: .query,
            result: IPCResult(windows: IPCWindowsQueryResult(windows: [IPCWindowQuerySnapshot(id: "ow_a")]))
        )
        let omittedText = try XCTUnwrap(String(
            data: try CLIRenderer.responseOutput(omitted, format: .tsv).data,
            encoding: .utf8
        ))
        XCTAssertFalse(omittedText.contains("WINDOW ID"))
    }

    func testNiriColumnColumnsAreAppendedOnlyWhenPresent() throws {
        let windows = IPCResponse.success(
            id: "1",
            kind: .query,
            result: IPCResult(windows: IPCWindowsQueryResult(windows: [
                IPCWindowQuerySnapshot(id: "ow_a", columnIndex: 2),
                IPCWindowQuerySnapshot(id: "ow_b")
            ]))
        )
        let windowLines = try String(decoding: CLIRenderer.responseOutput(windows, format: .tsv).data, as: UTF8.self)
            .split(separator: "\n")
        let windowHeaders = try XCTUnwrap(windowLines.first).split(separator: "\t", omittingEmptySubsequences: false)
        let windowColumn = try XCTUnwrap(windowHeaders.firstIndex(of: "COLUMN"))
        XCTAssertEqual(windowLines[1].split(separator: "\t", omittingEmptySubsequences: false)[windowColumn], "2")
        XCTAssertEqual(windowLines[2].split(separator: "\t", omittingEmptySubsequences: false)[windowColumn], "-")

        let workspaces = IPCResponse.success(
            id: "2",
            kind: .query,
            result: IPCResult(workspaces: IPCWorkspacesQueryResult(workspaces: [
                IPCWorkspaceQuerySnapshot(id: "niri", columns: [
                    IPCWorkspaceColumn(index: 1, viewport: .before),
                    IPCWorkspaceColumn(index: 2, viewport: .intersecting),
                    IPCWorkspaceColumn(index: 3, viewport: .before)
                ]),
                IPCWorkspaceQuerySnapshot(id: "dwindle")
            ]))
        )
        let workspaceLines = try String(
            decoding: CLIRenderer.responseOutput(workspaces, format: .tsv).data,
            as: UTF8.self
        ).split(separator: "\n")
        let workspaceHeaders = try XCTUnwrap(workspaceLines.first)
            .split(separator: "\t", omittingEmptySubsequences: false)
        let workspaceColumn = try XCTUnwrap(workspaceHeaders.firstIndex(of: "COLUMNS"))
        XCTAssertEqual(
            workspaceLines[1].split(separator: "\t", omittingEmptySubsequences: false)[workspaceColumn],
            "before=2, intersecting=1, after=0"
        )
        XCTAssertEqual(workspaceLines[2].split(separator: "\t", omittingEmptySubsequences: false)[workspaceColumn], "-")

        let omitted = IPCResponse.success(
            id: "3",
            kind: .query,
            result: IPCResult(workspaces: IPCWorkspacesQueryResult(workspaces: [IPCWorkspaceQuerySnapshot(id: "niri")]))
        )
        XCTAssertFalse(
            try String(decoding: CLIRenderer.responseOutput(omitted, format: .tsv).data, as: UTF8.self)
                .contains("COLUMNS")
        )
    }

    func testDisplayFullscreenGapsColumnUsesTrueFalseAndIsOmittedWhenUnrequested() throws {
        let response = IPCResponse.success(
            id: "1",
            kind: .query,
            result: IPCResult(
                displays: IPCDisplaysQueryResult(
                    displays: [
                        IPCDisplayQuerySnapshot(id: "left", fullscreenUsesOuterGaps: true),
                        IPCDisplayQuerySnapshot(id: "right", fullscreenUsesOuterGaps: false)
                    ]
                )
            )
        )
        let output = try CLIRenderer.responseOutput(response, format: .tsv)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let lines = text.split(separator: "\n")
        let headers = try XCTUnwrap(lines.first).split(separator: "\t", omittingEmptySubsequences: false)
        let column = try XCTUnwrap(headers.firstIndex(of: "FULLSCREEN GAPS"))

        XCTAssertEqual(lines[1].split(separator: "\t", omittingEmptySubsequences: false)[column], "true")
        XCTAssertEqual(lines[2].split(separator: "\t", omittingEmptySubsequences: false)[column], "false")

        let omittedResponse = IPCResponse.success(
            id: "2",
            kind: .query,
            result: IPCResult(
                displays: IPCDisplaysQueryResult(
                    displays: [IPCDisplayQuerySnapshot(id: "left")]
                )
            )
        )
        let omittedOutput = try CLIRenderer.responseOutput(omittedResponse, format: .tsv)
        let omittedText = try XCTUnwrap(String(data: omittedOutput.data, encoding: .utf8))
        XCTAssertFalse(omittedText.contains("FULLSCREEN GAPS"))
    }

    func testTablePreservesAndAlignsUnicodeTitles() throws {
        let titles = [
            "abcdefgh",
            "abc🚀xyz",
            "界e\u{301}abcde",
            "👩🏽‍💻🇨🇦1️⃣ab"
        ]
        let workspace = IPCWorkspaceRef(id: "workspace", rawName: "next", displayName: "NEXT", number: nil)
        let response = windowResponse(titles: titles, workspace: workspace)
        let output = try CLIRenderer.responseOutput(response, format: .table)
        let text = try XCTUnwrap(String(data: output.data, encoding: .utf8))
        let rows = text.split(separator: "\n").dropFirst(2)

        XCTAssertEqual(rows.count, titles.count)

        let markerColumns = try zip(rows, titles).map { row, title in
            XCTAssertTrue(row.contains(title))
            let marker = try XCTUnwrap(row.range(of: "NEXT"))
            return TerminalCellWidth.measure(row[..<marker.lowerBound])
        }

        XCTAssertEqual(Set(markerColumns).count, 1)
    }

    func testRulesReportShortcutPassThroughOnlyWhenSpecified() throws {
        let chords = ["Option+H", "Option+L"]
        let rules = [
            AppRule(bundleId: "com.example.terminal", passThrough: try AppRuleShortcutPassThrough(chords)),
            AppRule(bundleId: "com.example.regular", layout: .float),
            AppRule(bundleId: "com.example.empty", layout: .float, passThrough: try AppRuleShortcutPassThrough([]))
        ]
        let snapshots = rules.enumerated().map { index, rule in
            IPCRuleProjection.snapshot(from: rule, position: index + 1, invalidRegexMessagesByRuleId: [:])
        }
        let response = IPCResponse.success(
            id: "rules",
            kind: .query,
            result: IPCResult(rules: IPCRulesQueryResult(rules: snapshots))
        )
        let decoded = try IPCWire.decodeResponse(from: IPCWire.encodeResponseLine(response))
        XCTAssertEqual(decoded, response)

        for format in [CLIOutputFormat.json, .ndjson] {
            let output = try CLIRenderer.responseOutput(decoded, format: format)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: output.data) as? [String: Any])
            let result = try XCTUnwrap(object["result"] as? [String: Any])
            let payload = try XCTUnwrap(result["payload"] as? [String: Any])
            let rows = try XCTUnwrap(payload["rules"] as? [[String: Any]])
            XCTAssertEqual(rows.count, rules.count)
            XCTAssertEqual(rows[0]["passThrough"] as? [String], chords)
            XCTAssertNil(rows[1]["passThrough"])
            XCTAssertEqual(rows[2]["passThrough"] as? [String], [])
        }
    }

    func testRuleApplyRendersSuppressedLayoutsInHumanAndJSONOutput() throws {
        let rule = AppRule(bundleId: "com.example.terminal", layout: .tile)
        let snapshot = IPCRuleProjection.snapshot(from: rule, position: 1, invalidRegexMessagesByRuleId: [:])
        let plain = IPCRulesQueryResult(rules: [snapshot])
        let suppressions = [
            IPCRuleLayoutSuppression(windowId: "first-window", manualOverride: .forceFloat),
            IPCRuleLayoutSuppression(windowId: "second-window", manualOverride: .forceTile)
        ]
        let payload = IPCRulesQueryResult(rules: plain.rules, suppressedLayouts: suppressions)
        let response = IPCResponse.success(id: "apply", kind: .rule, result: IPCResult(rules: payload))

        for format in [CLIOutputFormat.text, .table] {
            let output = try String(decoding: CLIRenderer.responseOutput(response, format: format).data, as: UTF8.self)
            XCTAssertTrue(output.contains(rule.bundleId))
            for suppression in suppressions {
                XCTAssertTrue(output.contains(
                    "Manual override \(suppression.manualOverride.rawValue) suppresses the rule layout for \(suppression.windowId)."
                ))
            }
        }
        for format in [CLIOutputFormat.json, .ndjson] {
            let output = try CLIRenderer.responseOutput(response, format: format)
            XCTAssertEqual(try IPCWire.decodeResponse(from: output.data), response)
        }

        let plainResponse = IPCResponse.success(id: response.id, kind: .rule, result: IPCResult(rules: plain))
        XCTAssertEqual(
            try CLIRenderer.responseOutput(response, format: .tsv).data,
            try CLIRenderer.responseOutput(plainResponse, format: .tsv).data
        )
    }

    func testRulesShowScratchpadColumnAfterWorkspace() throws {
        let rules = IPCRulesQueryResult(rules: [
            IPCRuleSnapshot(
                id: "r1",
                position: 1,
                bundleId: "com.example.A",
                layout: .auto,
                scratchpad: 2,
                specificity: 1,
                isValid: true
            ),
            IPCRuleSnapshot(
                id: "r2",
                position: 2,
                bundleId: "com.example.B",
                layout: .float,
                assignToWorkspace: "3",
                specificity: 1,
                isValid: true
            )
        ])
        let response = IPCResponse.success(id: "1", kind: .query, result: IPCResult(rules: rules))
        let text = try String(decoding: CLIRenderer.responseOutput(response, format: .tsv).data, as: UTF8.self)
        let lines = text.trimmingCharacters(in: .newlines).components(separatedBy: "\n").map {
            $0.components(separatedBy: "\t")
        }

        XCTAssertEqual(lines.count, 3)
        let workspace = try XCTUnwrap(lines[0].firstIndex(of: "WORKSPACE"))
        XCTAssertEqual(lines[0][workspace + 1], "SCRATCHPAD")
        XCTAssertEqual(lines[1][workspace + 1], "2")
        XCTAssertEqual(lines[2][workspace], "3")
        XCTAssertEqual(lines[2][workspace + 1], "-")
    }
}
