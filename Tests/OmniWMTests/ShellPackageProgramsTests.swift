// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import OmniWMCatalog
import XCTest

final class ShellPackageProgramsTests: XCTestCase {
    private let tool = "tool"
    private let toolBytes = Data("program".utf8)

    func testAWidgetAndAStylesNestedWidgetReportTheirDeclaredPrograms() throws {
        let widget = payload([
            manifest(command: [tool, "--serve"]),
            file(ShellComponentCatalog.sourceName),
            file(tool, toolBytes, executable: true)
        ])
        XCTAssertEqual(try ShellPackagePrograms.validate(widget, kind: .widget), [
            CatalogProgram(path: tool, argv: [tool, "--serve"], sha256: ShellStyleInstaller.digest(toolBytes))
        ])
        let nested = "widgets/probe"
        let style = payload([
            manifest(command: [tool], in: nested),
            file("\(nested)/\(ShellComponentCatalog.sourceName)"),
            file("\(nested)/\(tool)", toolBytes, executable: true)
        ])
        XCTAssertEqual(try ShellPackagePrograms.validate(style, kind: .style), [
            CatalogProgram(path: "\(nested)/\(tool)", argv: [tool], sha256: ShellStyleInstaller.digest(toolBytes))
        ])
    }

    func testAnUndeclaredExecutableAndADeclaredFileWithoutTheBitAreRefused() {
        let undeclared = payload([
            manifest(command: nil), file(ShellComponentCatalog.sourceName), file(tool, toolBytes, executable: true)
        ])
        XCTAssertThrowsError(try ShellPackagePrograms.validate(undeclared, kind: .widget))
        let plain = payload([
            manifest(command: [tool]), file(ShellComponentCatalog.sourceName), file(tool, toolBytes, executable: false)
        ])
        XCTAssertThrowsError(try ShellPackagePrograms.validate(plain, kind: .widget))
        let escaping = payload([manifest(command: ["../\(tool)"]), file(ShellComponentCatalog.sourceName)])
        XCTAssertThrowsError(try ShellPackagePrograms.validate(escaping, kind: .widget))
        let unknownKey = payload([
            file(ShellComponentCatalog.manifestName, Data(
                "return { views = { 'bar' }, provider = { command = { '\(tool)' }, shell = true } }".utf8
            )),
            file(ShellComponentCatalog.sourceName), file(tool, toolBytes, executable: true)
        ])
        XCTAssertThrowsError(try ShellPackagePrograms.validate(unknownKey, kind: .widget))
    }

    func testThePayloadIdentityFollowsBytesAndTheExecutableBit() {
        let base = [file(tool, toolBytes, executable: true), file(ShellComponentCatalog.sourceName)]
        let identity = ShellPackagePrograms.identity(of: base)
        XCTAssertEqual(identity, ShellPackagePrograms.identity(of: base.reversed()))
        XCTAssertNotEqual(
            identity, ShellPackagePrograms.identity(of: [file(tool, toolBytes), file(ShellComponentCatalog.sourceName)])
        )
        XCTAssertNotEqual(identity, ShellPackagePrograms.identity(of: [
            file(tool, Data("changed".utf8), executable: true), file(ShellComponentCatalog.sourceName)
        ]))
    }

    private func payload(_ files: [ShellStyleFile]) -> ShellStylePayload {
        ShellStylePayload(name: "probe", source: "github:example/probe@main", files: files)
    }

    private func manifest(command: [String]?, in folder: String? = nil) -> ShellStyleFile {
        let provider = command.map { argv in
            ", provider = { command = { \(argv.map(SettingsLuauValue.quoted).joined(separator: ", ")) } }"
        } ?? ""
        let path = folder.map { "\($0)/\(ShellComponentCatalog.manifestName)" } ?? ShellComponentCatalog.manifestName
        return file(path, Data("return { views = { 'bar' }\(provider) }".utf8))
    }

    private func file(
        _ path: String,
        _ data: Data = Data("return {}".utf8),
        executable: Bool = false
    ) -> ShellStyleFile {
        ShellStyleFile(path: path, data: data, executable: executable)
    }
}
