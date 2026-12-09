// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

extension CommunityCatalogTests {
    private var app: String {
        "catalog-test-notes"
    }

    func testAnAppUpdateMissingADeclaredViewIsRefusedThroughCommunity() async throws {
        let context = try await context()
        let first = try publish(kind: .app, name: app, version: firstVersion, files: appFiles(), in: context)
        var catalog = try await load([first], in: context)
        await catalog.install(.catalog(first))
        let installed = ShellStyleInstaller.appsDirectory(for: context.shell).appendingPathComponent(app)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: installed)?.version, firstVersion)
        let second = try publish(
            kind: .app, name: app, version: secondVersion, files: appFiles(declaresMissingView: true), in: context
        )
        catalog = try await load([second], in: context)

        await catalog.requestUpdate(.catalog(second))

        XCTAssertNil(catalog.pendingUpdate)
        XCTAssertNotNil(catalog.notice)
        XCTAssertEqual(try ShellStyleInstaller.receipt(in: installed)?.version, firstVersion)
    }

    func testAnAppThatDeclaresAProgramIsRefusedThroughCommunity() async throws {
        let context = try await context()
        let package = try publish(
            kind: .app,
            name: app,
            version: firstVersion,
            files: appFiles(program: true),
            in: context
        )
        let catalog = try await load([package], in: context)

        await catalog.install(.catalog(package))

        XCTAssertTrue(catalog.notice?.contains("program") == true)
        let installed = ShellStyleInstaller.appsDirectory(for: context.shell).appendingPathComponent(app)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.path))
    }

    private func appFiles(declaresMissingView: Bool = false, program: Bool = false) -> [CatalogPayloadFile] {
        let views = declaresMissingView ? #"{ "window", "history" }"# : #"{ "window" }"#
        let provider = program ? #", provider = { command = { "tool" } }"# : ""
        return [
            CatalogPayloadFile(path: ShellComponentCatalog.manifestName, data: Data("""
            return { title = "Notes", views = \(views), license = "MIT",
                     window = { width = 320, height = 240, minWidth = 200, minHeight = 160 }\(provider) }
            """.utf8)),
            CatalogPayloadFile(path: ShellAppDefinition.sourceFile, data: Data("""
            return { views = { window = function(ctx) return ui.text{ text = "Notes" } end } }
            """.utf8))
        ]
    }
}
