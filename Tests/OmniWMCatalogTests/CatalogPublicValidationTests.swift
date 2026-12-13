// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

final class CatalogPublicValidationTests: XCTestCase {
    func testAllowsSPDXExpressionsOfRedistributableLicences() throws {
        try CatalogLicense.validate("mit OR (Apache-2.0 AND CC-BY-4.0)")
        try CatalogLicense.validate("(GPL-2.0+ or CC0-1.0)AND 0BSD")
        try CatalogLicense.validate("OFL-1.1")
    }

    func testRefusesInvalidExpressionsAndUnapprovedTerms() {
        for expression in [
            "MIT OR",
            "MIT ()",
            "(MIT",
            "MIT Apache-2.0",
            "MIT+OR Apache-2.0",
            "MIT +",
            "MIT++",
            "MIT And Apache-2.0",
            "MIT OR LicenseRef-Private",
            "CC-BY-NC-4.0",
            "GPL-2.0-only WITH unknown-exception"
        ] {
            XCTAssertThrowsError(try CatalogLicense.validate(expression), expression)
        }
    }

    func testChecksLicenceOnlyForAPublicBuild() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        let license = "CC-BY-NC-4.0"
        try fixture.writeRecipe(license: license)
        let local = try await fixture.build(publicCatalog: false)
        XCTAssertEqual(local.package.license, license)
        do {
            _ = try await fixture.build()
            XCTFail("Expected a licence refusal")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("SPDX"))
        }
    }

    func testCompilesShippedLuauWithoutRunningIt() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        let source = #"error("This file only compiles")"#
        try fixture.writeRecipe(entry: source)
        let built = try await fixture.build()
        let payload = try CatalogVerification.verify(built.data, against: built.package)
        XCTAssertEqual(payload.files.first { $0.path == CatalogManifest.flexEntry }?.data, Data(source.utf8))
    }

    func testCompilerReportsTheShippedModuleAndItsLine() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        try fixture.writeRecipe()
        let module = "lib/keys.luau"
        let lines = ["local keys = {}", "return )"]
        try fixture.write(lines.joined(separator: "\n"), at: fixture.packagePath(module))
        do {
            _ = try await fixture.build()
            XCTFail("Expected a compilation failure")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.hasPrefix("\(module):\(lines.count): "),
                error.localizedDescription
            )
        }
    }

    func testInheritsTheRootLicenceUntilThePackageSuppliesItsOwn() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        try fixture.writeRecipe()
        let rootNotice = "Repository notice"
        try fixture.write(rootNotice, at: "LICENSE.md")
        let inherited = try await fixture.build()
        let inheritedPayload = try CatalogVerification.verify(inherited.data, against: inherited.package)
        let inheritedFile = try XCTUnwrap(inheritedPayload.files.first { $0.path == "LICENSE" })
        XCTAssertEqual(inheritedFile.data, Data(rootNotice.utf8))
        XCTAssertFalse(inheritedFile.executable)

        let ownPath = "COPYING"
        let ownNotice = "Package notice"
        try fixture.write(ownNotice, at: fixture.packagePath(ownPath))
        let local = try await fixture.build()
        let localPayload = try CatalogVerification.verify(local.data, against: local.package)
        let licenceFiles = localPayload.files.filter { CatalogVerification.licenseFileNames.contains($0.path) }
        XCTAssertEqual(licenceFiles, [CatalogPayloadFile(path: ownPath, data: Data(ownNotice.utf8), executable: false)])
    }

    func testTheInheritedLicenceCountsAgainstThePackageSize() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        try fixture.writeRecipe()
        let rootPath = "LICENSE"
        let rootLicence = fixture.root.appending(path: rootPath)
        try fixture.write("", at: rootPath)
        let handle = try FileHandle(forWritingTo: rootLicence)
        try handle.truncate(atOffset: UInt64(CatalogLimits.decodedPackageBytes))
        try handle.close()
        do {
            _ = try await fixture.build()
            XCTFail("Expected a package size refusal")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("decoded size limit"))
        }
    }

    func testRefusesAnExecutableInheritedLicence() async throws {
        let fixture = RecipeFixture()
        defer { fixture.remove() }
        try fixture.writeRecipe()
        let rootPath = "LICENSE.md"
        try fixture.write("Repository notice", at: rootPath)
        try FileManager.default.setAttributes(
            [.posixPermissions: S_IRUSR | S_IXUSR], ofItemAtPath: fixture.root.appending(path: rootPath).path
        )
        do {
            _ = try await fixture.build()
            XCTFail("Expected an executable licence refusal")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("non-executable licence file"))
        }
    }

    private struct RecipeFixture {
        let root = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString,
            directoryHint: .isDirectory
        )
        private let name = "recipe"

        func packagePath(_ path: String) -> String {
            "flex/\(name)/\(path)"
        }

        func write(_ contents: String, at path: String) throws {
            let file = root.appending(path: path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Data(contents.utf8).write(to: file)
        }

        func writeRecipe(license: String = "MIT", entry: String = "return {}") throws {
            try write("""
            return { format = 1, api = \(CatalogPackage.defaultAPI), name = "\(name)", title = "Fixture recipe",
                version = "1.0.0", license = "\(license)", category = "\(CatalogCategory.shortcutsAndModes.rawValue)" }
            """, at: packagePath(CatalogManifest.paletteManifest))
            try write(entry, at: packagePath(CatalogManifest.flexEntry))
        }

        func build(publicCatalog: Bool = true) async throws -> CatalogCandidate.Built {
            let source = try CatalogSource.directory(root.path, id: "fixture", date: .distantPast)
            let candidate = try XCTUnwrap(CatalogCandidate.discover(in: source).first)
            return try await candidate.build(from: source, publicCatalog: publicCatalog)
        }

        func remove() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
