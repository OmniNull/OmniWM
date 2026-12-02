// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ConfigScriptEventFilterDeclarationTests: XCTestCase {
    private enum Field: String, CaseIterable {
        case bundleId
        case workspace
        case monitor

        var events: Set<ConfigScriptEventKind> {
            switch self {
            case .bundleId: [
                    .appActivated, .appDeactivated, .appHidden, .appShown, .appLaunched, .appQuit,
                    .windowActive, .windowOpen, .windowClose, .windowMoveToWorkspace,
                    .windowTitle, .windowMinimize, .windowFullscreen, .windowUpdateState, .windowMoved, .windowResized
                ]
            case .workspace: [
                    .workspaceActive, .workspaceCreated, .workspaceRemoved, .workspaceMoveToMonitor,
                    .windowOpen, .windowClose, .windowMoveToWorkspace
                ]
            case .monitor: [
                    .monitorFocused, .monitorAdded, .monitorRemoved, .monitorLayoutChanged, .workspaceMoveToMonitor
                ]
            }
        }
    }

    private let loader = ConfigScriptLoader()
    private let preface = "local callback = function() end"

    private func evaluate(_ declaration: String) async throws -> ConfigScriptEvaluation {
        try await loader.evaluate(
            Data([preface, declaration].joined(separator: "\n").utf8),
            hyperMask: HyperKeyModifiers.default.carbonMask
        )
    }

    private var declarationLine: Int {
        preface.split(separator: "\n").count + 1
    }

    func testEveryEventAcceptsExactlyItsSupportedFilterFields() async throws {
        for kind in ConfigScriptEventKind.allCases {
            for field in Field.allCases {
                let declaration =
                    "omniwm.on('\(kind.rawValue)', callback, { filter = { \(field.rawValue) = 'fixture' } })"
                do {
                    let loaded = try await evaluate(declaration)
                    XCTAssertTrue(field.events.contains(kind), declaration)
                    XCTAssertEqual(loaded.events.map(\.kind), [kind])
                    XCTAssertNotNil(loaded.events.first?.filter)
                } catch let failure as ConfigScriptError {
                    XCTAssertFalse(field.events.contains(kind), failure.message)
                    XCTAssertEqual(failure.line, declarationLine)
                    XCTAssertTrue(failure.message.contains(kind.rawValue), failure.message)
                    XCTAssertTrue(failure.message.contains(field.rawValue), failure.message)
                }
            }
        }
    }

    func testNormalizedFilterValuesKeepTheirBytesAndReads() async throws {
        let bundleIDs = ["test.BundleA", "test.Café"]
        let workspace = "Workspace"
        let literals = bundleIDs.map(\.debugDescription).joined(separator: ", ")
        let loaded = try await evaluate("""
        omniwm.on('window.open', callback, {
            reads = {'workspaceWindows'},
            filter = { bundleId = { \(literals) }, workspace = '\(workspace)' },
        })
        """)
        let event = try XCTUnwrap(loaded.events.first)
        let filter = try XCTUnwrap(event.filter)
        XCTAssertEqual(filter, ConfigScriptEventFilter(
            bundleIDs: bundleIDs.map { Array($0.utf8) },
            workspaces: [Array(workspace.utf8)]
        ))
        XCTAssertEqual(event.reads, .workspaceWindows)

        let unfiltered = try await evaluate("omniwm.on('system.theme', callback, { filter = {} })")
        XCTAssertNil(unfiltered.events.first?.filter)
    }

    func testWorkspaceFilterComparesExactUTF8Bytes() {
        let name = "Café"
        let decomposed = name.decomposedStringWithCanonicalMapping
        XCTAssertEqual(name, decomposed)
        XCTAssertNotEqual(Array(name.utf8), Array(decomposed.utf8))

        let filter = ConfigScriptEventFilter(workspaces: [Array(name.utf8)])
        XCTAssertTrue(filter.matches(.workspaceActive, event: .init(name: name)))
        XCTAssertFalse(filter.matches(.workspaceActive, event: .init(name: decomposed)))
    }

    func testMalformedFiltersReportTheDeclarationLine() async throws {
        let options = [
            ("false", "must be a table"),
            ("{ app = 'test.App' }", "unknown event filter field"),
            ("{ bundleId = true }", "string or a nonempty list"),
            ("{ bundleId = {} }", "must not be empty"),
            ("{ bundleId = { 'test.App', false } }", "values must be strings"),
            ("{ bundleId = { [1] = 'test.App', [3] = 'test.More' } }", "dense array"),
            ("{ bundleId = { 'test.App', title = 'extra' } }", "dense array")
        ]
        for (filter, message) in options {
            try await reject(
                "omniwm.on('app.activated', callback, { filter = \(filter) })",
                message: message
            )
        }
        try await reject(
            "omniwm.command('Inspect', callback, { filter = { bundleId = 'test.App' } })",
            message: "unknown command option"
        )
    }

    private func reject(_ declaration: String, message: String) async throws {
        do {
            _ = try await evaluate(declaration)
            XCTFail("Accepted \(declaration)")
        } catch let failure as ConfigScriptError {
            XCTAssertEqual(failure.line, declarationLine)
            XCTAssertTrue(failure.message.contains(message), failure.message)
        }
    }
}
