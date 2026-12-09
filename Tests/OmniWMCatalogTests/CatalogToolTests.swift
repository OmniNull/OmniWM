// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class CatalogToolTests: XCTestCase {
    func testBuildsCollectionsAndKeepsLocalIDAcrossRevisions() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let style = "aurora"
        let widget = "clock"
        let styleDir = "styles/\(style)"
        let widgetDir = "widgets/\(widget)"
        let styleID = "\(fixture.id)/\(styleDir)"
        let widgetID = "\(fixture.id)/\(widgetDir)"
        let preview = "desktop.jpg"
        let notice = "LICENSE.txt"
        let widgetPreview = "\(widgetDir)/previews/\(preview)"
        let previewMetadata = ", previews = { \"\(preview)\" }"
        try fixture.writeStyle(at: styleDir, name: style, preview: preview)
        try fixture.write("preview fixture", at: "\(styleDir)/previews/\(preview)")
        try fixture.write("fixture notice", at: "\(styleDir)/\(notice)")
        try fixture.writeWidget(at: widgetDir, version: fixture.version, extra: previewMetadata)
        try fixture.write("widget preview fixture", at: widgetPreview)

        let first = try await fixture.build()
        XCTAssertEqual(Set(first.packages.map(\.id)), Set([styleID, widgetID]))
        XCTAssertTrue(first.skipped.isEmpty)
        let listedStyle = try XCTUnwrap(first.packages.first { $0.id == styleID })
        XCTAssertEqual(listedStyle.category, .other)
        XCTAssertEqual(listedStyle.previews.map(\.lastPathComponent), [preview])
        let stylePayload = try fixture.payload(for: listedStyle)
        XCTAssertEqual(stylePayload.files.map(\.path), [notice, CatalogManifest.styleFile])
        let listedWidget = try XCTUnwrap(first.packages.first { $0.id == widgetID })
        XCTAssertEqual(listedWidget.api, CatalogPackage.defaultAPI)
        XCTAssertEqual(listedWidget.category, .utilities)
        XCTAssertEqual(listedWidget.capabilities.network, [fixture.host])
        XCTAssertTrue(listedWidget.capabilities.files)
        XCTAssertEqual(listedWidget.firstListedAt, fixture.date)
        XCTAssertEqual(
            listedWidget.previews.map(\.standardizedFileURL),
            [fixture.url(widgetPreview).standardizedFileURL]
        )
        let widgetFiles = [CatalogManifest.widgetFile, CatalogManifest.widgetCode].sorted()
        XCTAssertEqual(listedWidget.files.map(\.path), widgetFiles)
        XCTAssertEqual(try fixture.payload(for: listedWidget).files.map(\.path), widgetFiles)

        let before = try fixture.indexBytes()
        _ = try await fixture.build()
        XCTAssertEqual(try fixture.indexBytes(), before)

        let newVersion = "1.1.0"
        try fixture.writeWidget(at: widgetDir, version: newVersion, extra: previewMetadata)
        let updated = try await fixture.build()
        let nextWidget = try XCTUnwrap(updated.packages.first { $0.id == widgetID })
        XCTAssertEqual(nextWidget.version, newVersion)
        XCTAssertEqual(try fixture.payload(for: listedWidget).version, fixture.version)
        XCTAssertEqual(try fixture.payload(for: nextWidget).version, newVersion)
    }

    func testRejectsUnknownAuthoredCategories() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let widget = "widgets/clock"
        let unknown = "Future Category"
        try fixture.writeWidget(at: widget, version: fixture.version, category: unknown)

        let index = try await fixture.build()
        XCTAssertTrue(index.packages.isEmpty)
        XCTAssertEqual(index.skipped, [CatalogSkip(
            source: "\(fixture.id)/\(widget)/", reason: "Invalid widget category \(unknown)"
        )])
    }

    func testStyleListsTheSortedUnionOfItsDeclaredNetworkHosts() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let style = "networked"
        let path = "styles/\(style)"
        let plainRootHost = "root.example.org"
        let rootCapabilityHost = "capability.example.org"
        let instanceHost = "instance.example.org"
        let settingsOnlyHost = "options.example.org"
        try fixture.writeStyle(at: path, name: style)
        try fixture.writeStyle(
            at: "styles/declared", name: "declared", extra: ", capabilities = { network = { \"\(fixture.host)\" } }"
        )
        try fixture.writeWidget(at: "\(path)/widgets/clock", version: fixture.version)
        try fixture.write("""
        return {
            network = { "\(plainRootHost)" },
            capabilities = { network = { "\(rootCapabilityHost)", "\(fixture.host)" } },
            options = { network = { default = { "\(settingsOnlyHost)" } } },
        }
        """, at: "\(path)/widgets/root/\(CatalogManifest.rootWidgetSettingsFile)")
        try fixture.write("""
        return {
            island = { components = {
                { id = "clock", widget = "clock", capabilities = { network = { "\(instanceHost)" } } },
                { id = "other", widget = "clock", capabilities = { network = {} } },
            } },
        }
        """, at: "\(path)/\(CatalogManifest.styleSettingsFile)")

        let index = try await fixture.build()
        XCTAssertEqual(index.skipped.map(\.source), ["\(fixture.id)/styles/declared/"])
        XCTAssertTrue(index.skipped.allSatisfy { $0.reason.contains("Unknown style manifest key capabilities") })
        let package = try XCTUnwrap(index.packages.first)
        XCTAssertEqual(package.kind, .style)
        XCTAssertEqual(
            package.capabilities.network, [fixture.host, plainRootHost, rootCapabilityHost, instanceHost].sorted()
        )
    }

    func testStyleWithComputedSettingsStillListsBundledWidgetHosts() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let style = "computed"
        let path = "styles/\(style)"
        try fixture.writeStyle(at: path, name: style)
        try fixture.writeWidget(at: "\(path)/widgets/clock", version: fixture.version)
        try fixture.write(
            "local theme = 'native'\nreturn { theme = theme }",
            at: "\(path)/\(CatalogManifest.styleSettingsFile)"
        )

        let index = try await fixture.build()
        XCTAssertTrue(index.skipped.isEmpty)
        XCTAssertEqual(try XCTUnwrap(index.packages.first).capabilities.network, [fixture.host])
    }

    func testBuildsPaletteAtSourceRootUsingItsManifestName() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let name = "midnight"
        try fixture.writePalette(name)

        let index = try await fixture.build()
        let package = try XCTUnwrap(index.packages.first)
        XCTAssertTrue(index.skipped.isEmpty)
        XCTAssertEqual(package.id, fixture.id)
        XCTAssertEqual(package.kind, .palette)
        XCTAssertEqual(package.name, name)
        XCTAssertEqual(package.category, .adaptive)
        let payload = try fixture.payload(for: package)
        let source = try XCTUnwrap(payload.files.first { $0.path == CatalogPalette.sourceName })
        XCTAssertEqual(source.data, Data(Fixture.paletteColors.utf8))
    }

    func testBuildsAnOmniFlexRecipeFromACollectionAndFromTheRoot() async throws {
        let name = "focus-keys"
        let collection = try Fixture()
        defer { collection.remove() }
        try collection.writeRecipe(name, at: "flex/\(name)")
        let index = try await collection.build()
        let package = try XCTUnwrap(index.packages.first)
        XCTAssertEqual(index.skipped, [])
        XCTAssertEqual(package.kind, .flex)
        XCTAssertEqual(package.name, name)
        XCTAssertEqual(package.category, .shortcutsAndModes)
        XCTAssertEqual(
            Set(try collection.payload(for: package).files.map(\.path)),
            [CatalogManifest.paletteManifest, CatalogManifest.flexEntry]
        )

        let root = try Fixture()
        defer { root.remove() }
        try root.writeRecipe(name)
        let rootIndex = try await root.build()
        XCTAssertEqual(rootIndex.skipped.map(\.reason), [])
        XCTAssertEqual(rootIndex.packages.map(\.kind), [.flex])
    }

    func testAnOmniFlexRecipeKeepsOnlyItsOwnFilesAndChecksItsKindMarker() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeRecipe("marked", at: "flex/marked")
        let marked = fixture.url("flex/marked/\(CatalogManifest.paletteManifest)")
        try String(contentsOf: marked, encoding: .utf8)
            .replacingOccurrences(of: "title =", with: "kind = \"flex\", title =")
            .write(to: marked, atomically: true, encoding: .utf8)
        let licence = "LICENSE"
        try fixture.write("license", at: "flex/marked/\(licence)")
        try fixture.write("not part of the recipe", at: "flex/marked/docs/COPYING")
        try fixture.write("return {}", at: "flex/marked/lib/keys.luau")
        try fixture.writeRecipe("mislabeled", at: "flex/mislabeled")
        let mislabeled = fixture.url("flex/mislabeled/\(CatalogManifest.paletteManifest)")
        try String(contentsOf: mislabeled, encoding: .utf8)
            .replacingOccurrences(of: "title =", with: "kind = \"palette\", title =")
            .write(to: mislabeled, atomically: true, encoding: .utf8)

        let index = try await fixture.build()

        let package = try XCTUnwrap(index.packages.first)
        XCTAssertEqual(index.packages.map(\.name), ["marked"])
        XCTAssertEqual(
            Set(try fixture.payload(for: package).files.map(\.path)),
            [CatalogManifest.paletteManifest, CatalogManifest.flexEntry, "lib/keys.luau", licence]
        )
        XCTAssertEqual(index.skipped.map(\.source), ["\(fixture.id)/flex/mislabeled/"])
    }

    func testAnOmniFlexRecipeNeedsItsEntryAndCarriesNoProgram() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeRecipe("missing", at: "flex/missing", entry: false)
        try fixture.writeRecipe("program", at: "flex/program")
        try fixture.write("tool", at: "flex/program/tool")
        try FileManager.default.setAttributes(
            [.posixPermissions: S_IRWXU], ofItemAtPath: fixture.url("flex/program/tool").path
        )
        try fixture.writeRecipe("setid", at: "flex/setid")
        try fixture.write("license", at: "flex/setid/LICENSE")
        XCTAssertEqual(chmod(fixture.url("flex/setid/LICENSE").path, S_IRUSR | S_IWUSR | S_ISUID), 0)
        let index = try await fixture.build()
        XCTAssertEqual(index.packages, [])
        let reasons = Dictionary(uniqueKeysWithValues: index.skipped.map { ($0.source, $0.reason) })
        XCTAssertTrue(try XCTUnwrap(reasons["\(fixture.id)/flex/setid/"]).contains("setuid or setgid"))
        XCTAssertTrue(try XCTUnwrap(reasons["\(fixture.id)/flex/missing/"]).contains(CatalogManifest.flexEntry))
        XCTAssertTrue(try XCTUnwrap(reasons["\(fixture.id)/flex/program/"]).contains("no provider declares it"))
    }

    func testPaletteCollectionChecksColorSchemaAndKeepsValidSibling() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let valid = "midnight"
        let invalid = [
            "overrides": #"return { light = {}, dark = {}, workspaceBar = {} }"#,
            "missing-dark": #"return { light = {} }"#,
            "wrong-type": #"return { light = { accent = 1 }, dark = {} }"#,
            "invalid-hex": ##"return { light = { accent = "#zzzzzz" }, dark = {} }"##,
            "computed": ##"return { light = { accent = "#" .. "ffffff" }, dark = {} }"##
        ]
        try fixture.writePalette(valid, at: "palettes/\(valid)")
        for (name, colors) in invalid {
            try fixture.writePalette(name, at: "palettes/\(name)", colors: colors)
        }

        let index = try await fixture.build()
        XCTAssertEqual(index.packages.map(\.id), ["\(fixture.id)/palettes/\(valid)"])
        XCTAssertEqual(Set(index.skipped.map(\.source)), Set(invalid.keys.map { "\(fixture.id)/palettes/\($0)/" }))
        XCTAssertTrue(index.skipped.allSatisfy { $0.reason.contains(CatalogPalette.sourceName) })
    }

    func testRemovedFixtureOmitsThePackageAndItsAsset() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let palette = "palettes/removed"
        let widget = "widgets/clock"
        let removed = CatalogRemoval(id: "\(fixture.id)/\(palette)", reason: "Withdrawn", critical: true)
        try fixture.writePalette("removed", at: palette)
        try fixture.writeWidget(at: widget, version: fixture.version)
        try Data("""
        return { { id = "\(removed.id)", reason = "\(removed.reason)", critical = \(removed.critical) } }
        """.utf8).write(to: fixture.sourcesFile.deletingLastPathComponent().appending(path: CatalogBuilder.removedFile))

        let index = try await fixture.build()
        XCTAssertEqual(index.removed, [removed])
        XCTAssertEqual(index.packages.map(\.id), ["\(fixture.id)/\(widget)"])
        XCTAssertTrue(index.skipped.isEmpty)
        let assets = try FileManager.default.contentsOfDirectory(
            atPath: fixture.output.appending(path: "packages").path
        )
        XCTAssertEqual(assets, index.packages.map { URL(fileURLWithPath: $0.asset.url).lastPathComponent })
        XCTAssertEqual(try CatalogCodec.decodeIndex(fixture.indexBytes()), index)
    }

    func testPackageChecksRecordSkipsAndKeepValidSibling() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let valid = "widgets/valid"
        let native = "widgets/native"
        let nested = "styles/nested"
        let executable = "widgets/executable/run"
        let symlink = "widgets/linked/alias"
        let missingPreview = "missing.jpg"
        let oversized = "widgets/oversized/extra.luau"

        try fixture.writeWidget(at: valid, version: fixture.version)
        try fixture.writeWidget(at: native, version: fixture.version, extra: #", provider = { command = { "run" } }"#)
        try fixture.writeStyle(at: nested, name: "nested")
        try fixture.write("return { provider = {} }", at: "\(nested)/widgets/child/\(CatalogManifest.widgetFile)")
        try fixture.writeWidget(at: "widgets/executable", version: fixture.version)
        try fixture.write("native fixture", at: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.url(executable).path)
        try fixture.writeWidget(at: "widgets/linked", version: fixture.version)
        try FileManager.default.createSymbolicLink(
            at: fixture.url(symlink),
            withDestinationURL: fixture.url(executable)
        )
        try fixture.writeStyle(at: "styles/preview", name: "preview", preview: missingPreview)
        try fixture.writeWidget(at: "widgets/oversized", version: fixture.version)
        try fixture.write(String(repeating: " ", count: CatalogLimits.luauSourceBytes + 1), at: oversized)

        let index = try await fixture.build()
        XCTAssertEqual(index.packages.map(\.id), ["\(fixture.id)/\(valid)"])
        let expectedSkips = [
            native: "declares run, which isn't an executable file",
            nested: "widgets/child provider command must name a program",
            "widgets/executable": "run is executable, but no provider declares it",
            "widgets/linked": "alias is a symlink",
            "styles/preview": missingPreview,
            "widgets/oversized": "extra.luau exceeds the Luau source limit"
        ]
        XCTAssertEqual(index.skipped.count, expectedSkips.count)
        for (path, reason) in expectedSkips {
            let skip = try XCTUnwrap(index.skipped.first { $0.source == "\(fixture.id)/\(path)/" })
            XCTAssertTrue(skip.reason.contains(reason), skip.reason)
        }
    }

    func testBuildsAppsFromTheirFolderAndKeepsThemOutOfWidgets() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let app = "apps/notes"
        try fixture.writeApp(at: app)
        try fixture.writeApp(at: "widgets/windowed")
        try fixture.writeApp(at: "apps/headless", window: false)
        try fixture.writeApp(at: "apps/sourceless", code: false)

        let index = try await fixture.build()
        let package = try XCTUnwrap(index.packages.first)
        XCTAssertEqual(index.packages.map(\.id), ["\(fixture.id)/\(app)"])
        XCTAssertEqual(package.kind, .app)
        XCTAssertEqual(package.name, "notes")
        XCTAssertEqual(package.category, .productivity)
        let expectedSkips = [
            "widgets/windowed": "An app belongs in apps/",
            "apps/headless": "An app requires a window",
            "apps/sourceless": "Missing \(CatalogManifest.appCode)"
        ]
        XCTAssertEqual(index.skipped.count, expectedSkips.count)
        for (path, reason) in expectedSkips {
            let skip = try XCTUnwrap(index.skipped.first { $0.source == "\(fixture.id)/\(path)/" })
            XCTAssertTrue(skip.reason.contains(reason), skip.reason)
        }
    }

    func testAnAppListsItsDependencyHostsAndADependencyProgramIsRefused() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeApp(at: "apps/notes")
        try fixture.write(
            "return { views = { 'bar' }, capabilities = { network = { \"\(fixture.host)\" } } }",
            at: "apps/notes/widgets/feed/\(CatalogManifest.widgetFile)"
        )
        try fixture.write("return {}", at: "apps/notes/widgets/feed/\(CatalogManifest.widgetCode)")
        try fixture.writeApp(at: "apps/runner")
        try fixture.write(
            "return { views = { 'bar' }, provider = { command = { 'run' } } }",
            at: "apps/runner/widgets/tool/\(CatalogManifest.widgetFile)"
        )

        let index = try await fixture.build()

        XCTAssertEqual(index.packages.map(\.id), ["\(fixture.id)/apps/notes"])
        XCTAssertEqual(index.packages.first?.capabilities.network, [fixture.host])
        let skip = try XCTUnwrap(index.skipped.first { $0.source == "\(fixture.id)/apps/runner/" })
        XCTAssertEqual(index.skipped.count, 1)
        XCTAssertTrue(skip.reason.contains("declares run"), skip.reason)
    }

    func testAProgramPackageIsSkippedWithoutAFloorAndListedWithItsMetadataWithOne() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let widget = "widgets/uptime"
        let program = "run"
        let bytes = Data("program bytes".utf8)
        try fixture.writeWidget(
            at: widget,
            version: fixture.version,
            extra: ", provider = { command = { \"\(program)\", \"--fast\" } }"
        )
        try fixture.write(String(decoding: bytes, as: UTF8.self), at: "\(widget)/\(program)")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: fixture.url("\(widget)/\(program)").path
        )

        let refused = try await fixture.build()
        XCTAssertEqual(refused.packages, [])
        XCTAssertTrue(try XCTUnwrap(refused.skipped.first).reason.contains("once an OmniWM release supports them"))

        let floor = "9.1.0"
        let listed = try await fixture.build(programsFloor: floor)
        let package = try XCTUnwrap(listed.packages.first)
        XCTAssertEqual(package.capabilities.programs, [
            CatalogProgram(path: program, argv: [program, "--fast"], sha256: CatalogVerification.sha256(bytes))
        ])
        XCTAssertEqual(package.minOmniWM, floor)
        XCTAssertEqual(try fixture.payload(for: package).files.first { $0.path == program }?.executable, true)
    }

    func testBuildsAWindowedComponentAtTheSourceRootAsAnApp() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try fixture.writeApp(at: "")

        let index = try await fixture.build()
        XCTAssertEqual(index.packages.map(\.id), [fixture.id])
        XCTAssertEqual(index.packages.first?.kind, .app)
        let payload = try fixture.payload(for: XCTUnwrap(index.packages.first))
        XCTAssertEqual(
            Set(payload.files.map(\.path)), [CatalogManifest.widgetFile, CatalogManifest.appCode]
        )
    }

    func testConflictingVersionPreservesPublishedBytes() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let widget = "widgets/clock"
        try fixture.writeWidget(at: widget, version: fixture.version)
        let index = try await fixture.build()
        let package = try XCTUnwrap(index.packages.first)
        let indexBefore = try fixture.indexBytes()
        let assetURL = fixture.output.appending(path: package.asset.url)
        let assetBefore = try Data(contentsOf: assetURL)

        try fixture.write("return { changed = true }", at: "\(widget)/\(CatalogManifest.widgetCode)")
        do {
            _ = try await fixture.build()
            XCTFail("A published version must not change")
        } catch let failure as CatalogToolFailure {
            XCTAssertTrue(failure.message.contains(package.asset.url), failure.message)
        }
        XCTAssertEqual(try fixture.indexBytes(), indexBefore)
        XCTAssertEqual(try Data(contentsOf: assetURL), assetBefore)
    }
}

extension CatalogToolTests {
    private struct Fixture {
        static let paletteColors = ##"return { light = { accent = "#ffeedd" }, dark = { accent = "#001122ff" } }"##

        let root: URL
        let id = "local-test"
        let version = "1.0.0"
        let host = "example.com"
        let date = Date(timeIntervalSince1970: 0)

        init() throws {
            root = FileManager.default.temporaryDirectory.appending(
                path: UUID().uuidString,
                directoryHint: .isDirectory
            )
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try Data("return { { dir = \"\(source.path)\", id = \"\(id)\" } }".utf8).write(to: sourcesFile)
        }

        var source: URL {
            root.appending(path: "fixture", directoryHint: .isDirectory)
        }

        var output: URL {
            root.appending(path: "output", directoryHint: .isDirectory)
        }

        var sourcesFile: URL {
            root.appending(path: "sources.luau")
        }

        func url(_ path: String) -> URL {
            source.appending(path: path)
        }

        func write(_ text: String, at path: String) throws {
            let file = url(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: file, options: .atomic)
        }

        func writeStyle(at path: String, name: String, preview: String? = nil, extra: String = "") throws {
            let previews = preview.map { ", previews = { \"\($0)\" }" } ?? ""
            try write("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(version)",
                     title = "Fixture style", summary = "Test style", license = "GPL-2.0-only"\(previews)\(extra) }
            """, at: "\(path)/\(CatalogManifest.styleFile)")
        }

        func writeWidget(
            at path: String, version: String, category: String = CatalogCategory.utilities.rawValue, extra: String = ""
        ) throws {
            try write("""
            return { version = "\(version)", views = { "bar" }, license = "GPL-2.0-only",
                     category = "\(category)", capabilities = { network = { "\(host)" }, files = true }\(extra) }
            """, at: "\(path)/\(CatalogManifest.widgetFile)")
            try write("return {}", at: "\(path)/\(CatalogManifest.widgetCode)")
        }

        func writeApp(at path: String, window: Bool = true, code: Bool = true) throws {
            let prefix = path.isEmpty ? "" : path + "/"
            let declaration = window ? ", window = { width = 320, height = 240 }" : ""
            try write("""
            return { version = "\(version)", views = { "window" }, license = "GPL-2.0-only",
                     category = "\(CatalogCategory.productivity.rawValue)"\(declaration) }
            """, at: prefix + CatalogManifest.widgetFile)
            if code { try write("return {}", at: prefix + CatalogManifest.appCode) }
        }

        func writePalette(_ name: String, at path: String? = nil, colors: String = Self.paletteColors) throws {
            let prefix = path.map { $0 + "/" } ?? ""
            try write("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(version)",
                     title = "Fixture palette", license = "GPL-2.0-only", category = "\(CatalogCategory.adaptive.rawValue)" }
            """, at: prefix + CatalogManifest.paletteManifest)
            try write(colors, at: prefix + CatalogPalette.sourceName)
        }

        func writeRecipe(_ name: String, at path: String? = nil, entry: Bool = true) throws {
            let prefix = path.map { $0 + "/" } ?? ""
            try write("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", version = "\(version)",
                     title = "Fixture recipe", license = "GPL-2.0-only",
                     category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
            """, at: prefix + CatalogManifest.paletteManifest)
            if entry { try write("return {}", at: prefix + CatalogManifest.flexEntry) }
        }

        func indexBytes() throws -> Data {
            try Data(contentsOf: output.appending(path: "index.json"))
        }

        func payload(for package: CatalogPackage) throws -> CatalogPayload {
            try CatalogVerification.verify(
                Data(contentsOf: output.appending(path: package.asset.url)),
                against: package
            )
        }

        func build(programsFloor: String? = nil) async throws -> CatalogIndex {
            try await CatalogBuilder(generatedAt: date, programsFloor: programsFloor).build(
                sourcesFile: sourcesFile,
                output: output
            )
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
