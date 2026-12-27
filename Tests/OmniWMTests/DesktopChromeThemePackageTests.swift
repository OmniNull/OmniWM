// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
@testable import OmniWM
import XCTest

final class DesktopChromeThemePackageTests: XCTestCase {
    func testUsesPrivatePaletteSpecificPackagesAndAcceptsChromeCache() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let dark = AppThemeFixtures.palette.dark
        let light = AppThemeFixtures.palette.light
        let package = try DesktopChromeThemePackage(scheme: dark, store: sandbox.store.directory)
        let same = try DesktopChromeThemePackage(scheme: dark, store: sandbox.store.directory)
        let other = try DesktopChromeThemePackage(scheme: light, store: sandbox.store.directory)
        XCTAssertEqual(package.directory, same.directory)
        XCTAssertNotEqual(package.directory, other.directory)
        let contents = try Data(contentsOf: package.directory.appendingPathComponent("manifest.json"))
        XCTAssertEqual(contents, try DesktopChromeTheme.manifest(for: dark))
        try Data("Chrome cache".utf8).write(to: package.cache)
        XCTAssertNoThrow(try package.verify())
    }

    func testRejectsUnexpectedPackageContentsAndReplacementDirectory() throws {
        let sandbox = try AppThemeSandbox()
        defer { sandbox.remove() }
        let package = try DesktopChromeThemePackage(
            scheme: AppThemeFixtures.palette.dark, store: sandbox.store.directory
        )
        let files = FileManager.default
        let manifest = package.directory.appendingPathComponent("manifest.json")
        let expected = try Data(contentsOf: manifest)
        try Data("changed".utf8).write(to: manifest, options: .atomic)
        XCTAssertThrowsError(try package.verify())
        try expected.write(to: manifest, options: .atomic)

        let extra = package.directory.appendingPathComponent("extra.txt")
        try Data().write(to: extra)
        XCTAssertThrowsError(try package.verify())
        try files.removeItem(at: extra)
        XCTAssertNoThrow(try package.verify())

        let displaced = package.directory.deletingLastPathComponent().appendingPathComponent("displaced")
        try files.moveItem(at: package.directory, to: displaced)
        try files.copyItem(at: displaced, to: package.directory)
        XCTAssertThrowsError(try package.verify())
    }
}
