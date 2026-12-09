// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

final class OfficialStylesTests: XCTestCase {
    private let styles = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("styles", isDirectory: true)

    func testOfficialStylesCarryNoProgramsLinksOrSpecialFiles() throws {
        let scan = try Self.scan(styles)
        XCTAssertGreaterThan(scan.manifests, 0)
        XCTAssertEqual(scan.problems, [])
    }

    func testTheScanReadsAManifestWhateverTheCaseOfItsName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let widget = root.appendingPathComponent("probe/widgets/run", isDirectory: true)
        try FileManager.default.createDirectory(at: widget, withIntermediateDirectories: true)
        let name = CatalogPrograms.manifestName.capitalized
        XCTAssertNotEqual(name, CatalogPrograms.manifestName)
        try Data(#"return { provider = { command = { "run" } } }"#.utf8).write(to: widget.appendingPathComponent(name))

        let scan = try Self.scan(root)

        XCTAssertEqual(scan.manifests, 1)
        XCTAssertEqual(scan.problems, ["probe/widgets/run/\(name) declares a provider"])
    }

    func testTheProviderCheckReadsQuotedKeysAndRefusesUnknownFields() throws {
        let path = "widgets/probe/\(CatalogPrograms.manifestName)"
        let quoted = Data(#"return { views = { "bar" }, ["provider"] = { command = { "run" } } }"#.utf8)
        XCTAssertEqual(try CatalogManifest.provider(in: quoted, path: path), ["run"])
        let plain = Data(#"return { views = { "bar" } }"#.utf8)
        XCTAssertNil(try CatalogManifest.provider(in: plain, path: path))
        let unknown = Data(#"return { provider = { command = { "run" }, shell = true } }"#.utf8)
        XCTAssertThrowsError(try CatalogManifest.provider(in: unknown, path: path))
    }

    private static func scan(_ folder: URL) throws -> (problems: [String], manifests: Int) {
        let entries = try XCTUnwrap(FileManager.default.enumerator(atPath: folder.path))
        var problems: [String] = []
        var manifests = 0
        for case let path as String in entries {
            var info = stat()
            XCTAssertEqual(lstat(folder.appendingPathComponent(path).path, &info), 0, path)
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                continue
            case S_IFREG where info.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH | S_ISUID | S_ISGID) == 0:
                guard (path as NSString).lastPathComponent.lowercased() == CatalogPrograms.manifestName else {
                    continue
                }
                manifests += 1
                let data = try Data(contentsOf: folder.appendingPathComponent(path))
                if try CatalogManifest.provider(in: data, path: path) != nil {
                    problems.append("\(path) declares a provider")
                }
            default:
                problems.append("\(path) is not a regular, non-executable file")
            }
        }
        return (problems, manifests)
    }
}
