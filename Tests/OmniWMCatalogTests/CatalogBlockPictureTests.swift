// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import ImageIO
import OmniWMCatalog
@testable import OmniWMCatalogTool
import UniformTypeIdentifiers
import XCTest

@MainActor
final class CatalogBlockPictureTests: XCTestCase {
    private struct Rejected {
        let paths: [String]
        let pictures: [String: Data]
        let reason: String
    }

    private typealias Fixture = CatalogDiscoveryFixture

    private struct Size {
        let file: String
        let width: Int
        let height: Int
    }

    private let small = Size(file: "block-small.png", width: 360, height: 180)
    private let medium = Size(file: "block-medium.png", width: 760, height: 180)
    private let large = Size(file: "block-large.png", width: 760, height: 500)

    func testAllThreeSizesAllowAScreenshotAndStayOutOfTheDownload() async throws {
        for size in [small, medium, large] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let screenshot = "screen.jpg"
            let revision = Fixture.Revision("a", version: fixture.current)
            try fixture.list([fixture.primary])
            try fixture.head(
                revision, for: fixture.primary, extra: names([screenshot, size.file]),
                pictures: [screenshot: Data("ordinary preview".utf8), size.file: try image(size)]
            )
            let result = try await fixture.discover()
            XCTAssertTrue(result.index.skipped.isEmpty)
            let package = try XCTUnwrap(result.index.packages.first)
            XCTAssertEqual(package.previews.map(\.lastPathComponent), [screenshot, size.file])
            XCTAssertFalse(try result.payload(for: package).files.contains { $0.path.hasPrefix("previews/") })
            let requests = fixture.requestPaths.filter { $0.contains("/previews/") }
            XCTAssertEqual(requests.map { ($0 as NSString).lastPathComponent }, [size.file])
        }
    }

    func testInvalidBlockKeepsLastGoodVersionAndDoesNotBurnTheNextOne() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let original = Fixture.Revision("a", version: fixture.current)
        let update = Fixture.Revision("b", version: fixture.higher)
        let corrected = Fixture.Revision("c", version: fixture.higher)
        try fixture.list([fixture.primary])
        try fixture.head(original, for: fixture.primary)
        let first = try await fixture.discover()
        try fixture.head(
            update, for: fixture.primary, extra: names([small.file]), pictures: [small.file: try image(medium)]
        )
        let invalid = try await fixture.discover(previous: first.folder)
        XCTAssertEqual(invalid.index.packages, first.index.packages)
        XCTAssertTrue(invalid.plan.releases.isEmpty)
        XCTAssertTrue(try XCTUnwrap(invalid.index.skipped.first).reason.contains("360 × 180"))
        try fixture.head(
            corrected, for: fixture.primary, extra: names([small.file]), pictures: [small.file: try image(small)]
        )
        let fixed = try await fixture.discover(previous: invalid.folder)
        XCTAssertEqual(fixed.plan.releases.map(\.commit), [corrected.sha])
    }

    func testRejectsWrongCaseExtensionSizeTypeAndDuplicatePictures() async throws {
        let good = try image(small)
        var corrupt = good
        corrupt[corrupt.index(before: corrupt.endIndex)] ^= 1
        let reason = "still PNG"
        let cases = [
            Rejected(paths: ["Block-Large.PNG"], pictures: ["Block-Large.PNG": try image(large)], reason: "lowercase"),
            Rejected(paths: ["block-small.jpg"], pictures: ["block-small.jpg": good], reason: "lowercase"),
            Rejected(paths: [small.file], pictures: [small.file: try image(small, type: .jpeg)], reason: reason),
            Rejected(paths: [small.file], pictures: [small.file: good.prefix(good.count / 2)], reason: reason),
            Rejected(paths: [small.file], pictures: [small.file: corrupt], reason: reason),
            Rejected(paths: [large.file], pictures: [large.file: try image(medium)], reason: "760 × 500"),
            Rejected(paths: [small.file, small.file], pictures: [small.file: good], reason: "only one"),
            Rejected(
                paths: [small.file, large.file],
                pictures: [small.file: good, large.file: try image(large)],
                reason: "only one"
            )
        ]
        for rejected in cases {
            let fixture = try Fixture()
            defer { fixture.remove() }
            try fixture.list([fixture.primary])
            try fixture.head(
                Fixture.Revision("a", version: fixture.current), for: fixture.primary,
                extra: names(rejected.paths), pictures: rejected.pictures
            )
            let output = try await fixture.discover()
            XCTAssertTrue(output.index.packages.isEmpty, rejected.paths.description)
            let skip = try XCTUnwrap(output.index.skipped.first)
            XCTAssertTrue(skip.reason.contains(rejected.reason), skip.reason)
        }
    }

    private func names(_ names: [String]) -> String {
        let list = names.map { "\"\($0)\"" }.joined(separator: ", ")
        return ", previews = { \(list) }"
    }

    private func image(_ size: Size, type: UTType = .png) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size.width, height: size.height, bitsPerComponent: UInt8.bitWidth, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return bytes as Data
    }
}
