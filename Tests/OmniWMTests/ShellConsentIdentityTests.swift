// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

@MainActor
final class ShellConsentIdentityTests: XCTestCase {
    func testCatalogReceiptSuppliesRootOrigin() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let origin = ShellStyleInstaller.Origin(repository: 4_300_000_001, kind: "style", path: "styles/copper")
        let catalog = "\(origin.repository)/\(origin.kind)/\(origin.path)"
        try fixture.writeReceipt(source: "catalog:\(catalog)", origin: origin, catalog: catalog)

        let source = try fixture.build(components: [])
        XCTAssertEqual(source.consent, ShellConsentIdentity(
            role: .root, name: Fixture.widget, key: "origin:\(catalog)", thirdParty: true, stable: true
        ))
        XCTAssertEqual(source.principal?.source, fixture.rootFolder.resolvingSymlinksInPath().path)
    }

    func testDirectGitHubReceiptIsThirdPartyBeforeAndAfterAnOriginIsRecorded() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let repository = "github:example/copper@main"
        try fixture.writeReceipt(source: repository)
        let original = try fixture.build()
        XCTAssertEqual(original.consent, ShellConsentIdentity(
            role: .bar, name: Fixture.widget, key: fixture.rootFolder.resolvingSymlinksInPath().path,
            thirdParty: true, stable: false
        ))

        let origin = ShellStyleInstaller.Origin(repository: 4_300_000_002, kind: "style", path: "")
        try fixture.writeReceipt(source: repository, origin: origin)
        let updated = try fixture.build()
        XCTAssertEqual(updated.consent, ShellConsentIdentity(
            role: .bar, name: Fixture.widget, key: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)",
            thirdParty: true, stable: true
        ))
        XCTAssertEqual(updated.principal, original.principal)
    }

    func testOfficialTagCheckoutAndReceiptlessSourceAreOutsideThirdPartyCoverage() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let origin = ShellStyleInstaller.Origin(
            repository: ShellGitHubStyleSource.officialRepositoryID, kind: "style", path: "styles/copper"
        )
        let repository = ShellGitHubStyleSource.officialRepositoryName
        try fixture.writeReceipt(source: "github:\(repository)@v1.0.0", origin: origin)
        XCTAssertEqual(try fixture.build().consent, ShellConsentIdentity(
            role: .bar, name: Fixture.widget, key: "origin:\(origin.repository)/\(origin.kind)/\(origin.path)",
            thirdParty: false, stable: true
        ))

        let local = ShellConsentIdentity(
            role: .bar, name: Fixture.widget, key: fixture.rootFolder.resolvingSymlinksInPath().path,
            thirdParty: false, stable: true
        )
        try fixture.writeReceipt(source: "checkout:\(fixture.shell.path)")
        XCTAssertEqual(try fixture.build().consent, local)
        try FileManager.default.removeItem(at: fixture.style.appendingPathComponent(ShellStyleInstaller.receiptName))
        XCTAssertEqual(try fixture.build().consent, local)
    }

    func testComponentsUseTheReceiptOfTheSelectedSourcePackage() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let styleOrigin = ShellStyleInstaller.Origin(repository: 4_300_000_003, kind: "style", path: "styles/copper")
        let widgetOrigin = ShellStyleInstaller.Origin(repository: 4_300_000_004, kind: "widget", path: "widgets/clock")
        try fixture.writeReceipt(source: "github:example/copper@main", origin: styleOrigin)
        let bundled = try fixture.component("forecast", in: fixture.style)
        let separate = try fixture.component("clock", in: fixture.shell)
        try fixture.writeReceipt(source: "github:example/clock@main", origin: widgetOrigin, in: separate)
        try fixture.writeReceipt(source: "github:example/unowned@main", origin: widgetOrigin, in: bundled)
        let source = try fixture.build(components: [
            .init(id: "left", widget: bundled.lastPathComponent),
            .init(id: "right", widget: separate.lastPathComponent)
        ])

        let bundledDescriptor = try XCTUnwrap(source.componentDescriptors.first { $0.folder == bundled })
        let separateDescriptor = try XCTUnwrap(source.componentDescriptors.first { $0.folder == separate })
        let rootIdentity = try XCTUnwrap(source.consent)
        XCTAssertEqual(bundledDescriptor.consent, ShellConsentIdentity(
            role: .component, name: bundled.lastPathComponent, key: rootIdentity.key, thirdParty: true, stable: true
        ))
        XCTAssertEqual(separateDescriptor.consent, ShellConsentIdentity(
            role: .component, name: separate.lastPathComponent,
            key: "origin:\(widgetOrigin.repository)/\(widgetOrigin.kind)/\(widgetOrigin.path)",
            thirdParty: true, stable: true
        ))
        XCTAssertEqual(separateDescriptor.principal.source, separate.resolvingSymlinksInPath().path)
    }

    func testReceiptOnlyChangesInvalidatePreparationAndComponentReload() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let widget = "clock"
        let component = try fixture.component(widget, in: fixture.shell)
        let origin = ShellStyleInstaller.Origin(repository: 4_300_000_005, kind: "widget", path: "widgets/\(widget)")
        let repository = "github:example/\(widget)@main"
        try fixture.writeReceipt(source: repository, in: component)
        let input = fixture.input(components: [.init(id: widget, widget: widget)])
        let original = try ShellWidgetSourceLoader.build(input)
        let fingerprints = ShellWidgetSourceLoader.fingerprint(input, components: original.componentDescriptors)
        var preparation = ShellConsentIdentity.Preparation(shellDirectory: fixture.shell)
        _ = try preparation.identity(
            for: component.appendingPathComponent(ShellComponentCatalog.sourceName),
            principal: .init(role: .component, name: widget, folder: component)
        )

        try fixture.writeReceipt(source: repository, origin: origin, in: component)
        XCTAssertThrowsError(try preparation.validate())
        let updated = try ShellWidgetSourceLoader.build(input)
        XCTAssertNotEqual(
            ShellWidgetSourceLoader.fingerprint(input, components: updated.componentDescriptors), fingerprints
        )
        let reload = try XCTUnwrap(ShellComponentReloadPlan.make(
            source: updated,
            loaded: .init(chunk: original.chunk, main: original.main, modules: Set(original.modules.map(\.path))),
            previousDescriptors: original.componentDescriptors,
            matches: { _ in true }
        ))
        XCTAssertEqual(reload.widgets, [widget])
        XCTAssertTrue(reload.modules.isEmpty)
    }

    private struct Fixture {
        static let widget = "bar"
        private static let styleName = "copper"
        private let root: URL
        let shell: URL
        let style: URL
        let rootFolder: URL

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            shell = root.appendingPathComponent("shell", isDirectory: true)
            style = shell.appendingPathComponent(Self.styleName, isDirectory: true)
            rootFolder = style.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
                .appendingPathComponent(Self.widget, isDirectory: true)
            try FileManager.default.createDirectory(at: rootFolder, withIntermediateDirectories: true)
            try Data("function render() end".utf8).write(to: rootFolder.appendingPathComponent("init.luau"))
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }

        func input(components: [ShellComponentInstance]? = nil) -> ShellWidgetSourceLoader.Input {
            ShellWidgetSourceLoader.Input(
                name: Self.widget, shellDirectory: shell, sourceURL: rootFolder.appendingPathComponent("init.luau"),
                directories: [shell, style], profile: Self.styleName, components: components
            )
        }

        func build(components: [ShellComponentInstance]? = nil) throws -> ShellWidgetSource {
            try ShellWidgetSourceLoader.build(input(components: components))
        }

        func component(_ name: String, in layer: URL) throws -> URL {
            let folder = layer.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
                .appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("return {}".utf8).write(to: folder.appendingPathComponent(ShellComponentCatalog.sourceName))
            try Data("return { views = { 'bar' } }".utf8)
                .write(to: folder.appendingPathComponent(ShellComponentCatalog.manifestName))
            return folder
        }

        func writeReceipt(
            source: String, origin: ShellStyleInstaller.Origin? = nil, catalog: String? = nil, in folder: URL? = nil
        ) throws {
            let receipt = ShellStyleInstaller.Receipt(
                source: source, version: "1.0.0", files: [:], catalog: catalog, origin: origin
            )
            try JSONEncoder().encode(receipt)
                .write(to: (folder ?? style).appendingPathComponent(ShellStyleInstaller.receiptName), options: .atomic)
        }
    }
}
