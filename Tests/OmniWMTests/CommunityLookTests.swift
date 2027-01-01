// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import ImageIO
@testable import OmniWM
import OmniWMCatalog
import UniformTypeIdentifiers
import XCTest

extension CommunityCatalogTests {
    private func thing(
        _ name: String, by owner: String = "maker", kind: CatalogKind = .widget, tags: [String] = [],
        pictures: [String] = [], icon: String? = nil, in context: Context
    ) throws -> CommunityListing {
        let base = try XCTUnwrap(URL(string: "https://raw.githubusercontent.com/\(owner)/things/abc/previews"))
        return .catalog(try publish(
            id: "\(owner)/things/\(kind.rawValue)s/\(name)", kind: kind, name: name, version: firstVersion, files: [],
            in: context, tags: tags, repository: CatalogRepository(id: 7, fullName: "\(owner)/things"),
            previews: pictures.map { base.appending(path: $0) }, icon: icon
        ))
    }

    private func png(_ colors: [CGColor], width: Int = 40) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: colors.count, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        for (row, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: colors.count - 1 - row, width: width, height: 1))
        }
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(target, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }

    func testABlockUsesTheMakersSymbolOrOneThatFitsItsKind() async throws {
        let context = try await context()
        let named = try thing("named", icon: "shippingbox", in: context)
        let odd = try thing("odd", icon: "no.such.symbol", in: context), plain = try thing("plain", in: context)
        XCTAssertEqual(CommunityLook(for: named, shade: 0).symbol, "shippingbox")
        XCTAssertEqual(CommunityLook(for: odd, shade: 0).symbol, CommunityLook(for: plain, shade: 0).symbol)
        XCTAssertNotNil(NSImage(
            systemSymbolName: CommunityLook(for: plain, shade: 0).symbol, accessibilityDescription: nil
        ))
    }

    func testThingsByOneMakerDifferInColorAndATagDecides() async throws {
        let context = try await context()
        let things = try ["one", "two", "three", "four", "five"].map { try thing($0, in: context) }
        let recipe = try thing("one", kind: .flex, in: context)
        let green = try thing("green", tags: ["Green"], in: context)
        let shades = CommunityLook.shades(for: things + [recipe, green])
        func look(_ listing: CommunityListing) -> CommunityLook {
            CommunityLook(for: listing, shade: shades[listing.id])
        }
        let colors = things.map { look($0).dark.top }
        XCTAssertEqual(Set(colors).count, things.count)
        XCTAssertEqual(look(recipe).dark, look(things[0]).dark)
        XCTAssertNil(shades[green.id])
        let mint = try thing("green", tags: ["mint"], in: context)
        XCTAssertNotEqual(look(green).dark, look(mint).dark)
    }

    func testOnlyTheThreeNamesMakeABlockPicture() async throws {
        let context = try await context()
        for size in CatalogBlockPicture.allCases {
            let listing = try thing("\(size)", pictures: ["shot.png", size.rawValue], in: context)
            XCTAssertEqual(listing.blockPicture?.size, size)
            XCTAssertEqual(listing.previews.map(\.lastPathComponent), ["shot.png"])
        }
        let other = try thing("other", pictures: ["block.png", "block-huge.png", "Block-large.png"], in: context)
        XCTAssertNil(other.blockPicture)
        XCTAssertEqual(other.previews.count, 3)
    }

    func testThePictureDecidesTheSizeOfTheBlock() async throws {
        let context = try await context()
        func span(_ kind: CatalogKind, _ picture: String?, tags: [String] = []) throws -> [Int] {
            let span = CommunityBoard.span(of: try thing(
                "\(kind)", kind: kind, tags: tags, pictures: [picture].compactMap(\.self), in: context
            ))
            return [span.columns, span.rows]
        }
        XCTAssertEqual(try span(.widget, nil), [1, 1])
        XCTAssertEqual(try span(.widget, CatalogBlockPicture.small.rawValue), [1, 1])
        XCTAssertEqual(try span(.widget, CatalogBlockPicture.medium.rawValue), [2, 1])
        XCTAssertEqual(try span(.flex, CatalogBlockPicture.large.rawValue), [2, 2])
        XCTAssertEqual(try span(.style, nil), [2, 1])
        XCTAssertEqual(try span(.style, nil, tags: ["vertical"]), [1, 2])
        XCTAssertEqual(try span(.style, CatalogBlockPicture.large.rawValue, tags: ["vertical"]), [2, 2])
    }

    func testTheHeaderTakesTheColorOfThePicturesTopEdge() async throws {
        let navy = CGColor(srgbRed: 0, green: 0, blue: 0.4, alpha: 1)
        let cream = CGColor(srgbRed: 1, green: 1, blue: 0.8, alpha: 1), clear = CGColor(gray: 0, alpha: 0)
        let dark = try await CommunityPictures.decode(png([navy, cream, cream]))
        XCTAssertEqual(dark.header, .init(top: 0x000066, bottom: 0x000066))
        let bright = try await CommunityPictures.decode(png([cream, navy, navy]))
        XCTAssertEqual(bright.header?.top, 0xFFFFCC)
        XCTAssertNotEqual(bright.header?.ink, dark.header?.ink)
        let open = try await CommunityPictures.decode(png([clear, navy, navy]))
        XCTAssertNil(open.header)
        do {
            _ = try await CommunityPictures.decode(Data("not a picture".utf8))
            XCTFail("Decoded text")
        } catch {}
    }

    func testTheSameMakerIsTheAccountNotTheRepository() async throws {
        let context = try await context()
        func clock(_ name: String, in repository: CatalogRepository) throws -> CatalogPackage {
            try publish(
                id: "\(repository.fullName)/widgets/\(name)", kind: .widget, name: name, version: firstVersion,
                files: widgetFiles(version: firstVersion), in: context, repository: repository
            )
        }
        let store = try await store([
            clock("one", in: .init(id: 1, fullName: "maker/first")),
            clock("two", in: .init(id: 2, fullName: "Maker/second")),
            clock("three", in: .init(id: 3, fullName: "someone/else"))
        ], in: context)
        let one = try XCTUnwrap(store.catalog.sorted.first { $0.name == "one" })
        XCTAssertEqual(store.catalog.siblings(of: one).map(\.name), ["two"])
    }
}
