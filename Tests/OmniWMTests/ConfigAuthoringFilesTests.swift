// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class ConfigAuthoringFilesTests: XCTestCase {
    func testInstallWritesTheBundledSettingsDefinitionsAndReplacesAStaleCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundled = try Data(contentsOf: XCTUnwrap(ConfigAuthoringFiles.definitionsURL))
        XCTAssertTrue(String(decoding: bundled, as: UTF8.self).contains("export type OmniWMSettings"))
        let installed = directory.appendingPathComponent(ConfigAuthoringFiles.definitionsFileName)

        ConfigAuthoringFiles.install(in: directory)
        XCTAssertEqual(try Data(contentsOf: installed), bundled)

        try Data("stale".utf8).write(to: installed)
        ConfigAuthoringFiles.install(in: directory)
        XCTAssertEqual(try Data(contentsOf: installed), bundled)

        try Data(repeating: UInt8(ascii: "x"), count: bundled.count + 1).write(to: installed)
        ConfigAuthoringFiles.install(in: directory)
        XCTAssertEqual(try Data(contentsOf: installed), bundled)
    }

    func testInstallLeavesAPipeAtTheDestinationWithoutReadingIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let installed = directory.appendingPathComponent(ConfigAuthoringFiles.definitionsFileName)
        XCTAssertEqual(installed.withUnsafeFileSystemRepresentation { Darwin.mkfifo($0, S_IRUSR | S_IWUSR) }, 0)

        ConfigAuthoringFiles.install(in: directory)

        var status = stat()
        XCTAssertEqual(installed.withUnsafeFileSystemRepresentation { Darwin.lstat($0, &status) }, 0)
        XCTAssertEqual(status.st_mode & S_IFMT, S_IFIFO)
    }
}
