// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
@testable import OmniWM
import XCTest

final class ClipboardHistoryCaptureTests: XCTestCase {
    func testRetainsNativeRepresentationsAndItemGrouping() throws {
        let first = NSPasteboardItem()
        first.setData(Data("plain".utf8), forType: .string)
        first.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("com.adobe.pdf"))
        let second = NSPasteboardItem()
        second.setData(Data([4, 5, 6]), forType: NSPasteboard.PasteboardType("public.jpeg"))
        let third = NSPasteboardItem()
        third.setData(Data([7, 8, 9]), forType: NSPasteboard.PasteboardType("public.heic"))

        let capture = try XCTUnwrap(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [first, second, third],
            configuration: configuration()
        ))

        XCTAssertEqual(capture.contents.count, 4)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "com.adobe.pdf" })?.kind, .other)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "com.adobe.pdf" })?.itemIndex, 0)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "public.jpeg" })?.kind, .image)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "public.jpeg" })?.itemIndex, 1)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "public.heic" })?.kind, .image)
        XCTAssertEqual(capture.contents.first(where: { $0.type == "public.heic" })?.itemIndex, 2)
    }

    func testConfiguredIgnoredTypeRejectsEntireCopy() {
        let item = NSPasteboardItem()
        item.setData(Data("secret".utf8), forType: .string)
        item.setData(Data([1]), forType: NSPasteboard.PasteboardType("org.example.private"))

        XCTAssertNil(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [item],
            configuration: configuration(ignoredTypes: ["org.example.private"])
        ))
    }

    func testConcealedTypeRejectsEntireCopy() {
        let ordinary = NSPasteboardItem()
        ordinary.setData(Data("ordinary".utf8), forType: .string)
        let concealed = NSPasteboardItem()
        concealed.setData(Data([1]), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))

        XCTAssertNil(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [ordinary, concealed],
            configuration: configuration()
        ))
    }

    func testRichOnlyContentHasDerivedSearchText() throws {
        let item = NSPasteboardItem()
        item.setData(Data("<html><body><p>Readable rich content</p></body></html>".utf8), forType: .html)

        let capture = try XCTUnwrap(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [item],
            configuration: configuration()
        ))

        XCTAssertTrue(capture.derivedText?.contains("Readable rich content") == true)
    }

    func testRTFOnlyContentHasDerivedSearchText() throws {
        let attributed = NSAttributedString(string: "Readable RTF content")
        let data = try XCTUnwrap(attributed.rtf(from: NSRange(location: 0, length: attributed.length)))
        let item = NSPasteboardItem()
        item.setData(data, forType: .rtf)

        let capture = try XCTUnwrap(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [item],
            configuration: configuration()
        ))

        XCTAssertEqual(capture.derivedText, "Readable RTF content")
    }

    func testUnknownOnlyContentIsSkipped() {
        let item = NSPasteboardItem()
        item.setData(Data([1, 2, 3]), forType: NSPasteboard.PasteboardType("org.example.opaque"))

        XCTAssertNil(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [item],
            configuration: configuration()
        ))
    }

    func testOversizeNativeRepresentationFallsBackToText() throws {
        let item = NSPasteboardItem()
        item.setData(Data("small".utf8), forType: .string)
        item.setData(Data(repeating: 0x42, count: 32), forType: NSPasteboard.PasteboardType("com.adobe.pdf"))

        let capture = try XCTUnwrap(ClipboardHistoryPasteboard.capture(
            pasteboardItems: [item],
            configuration: configuration(maxItemBytes: 16)
        ))

        XCTAssertEqual(capture.contents.map(\.kind), [.text])
    }

    @MainActor
    func testAWriteIsKnownByItsCountUntilSomeoneElseWrites() throws {
        let name = NSPasteboard.Name(UUID().uuidString)
        let board = NSPasteboard(name: name)
        defer { board.releaseGlobally() }
        let files = ["/tmp/first.txt", "/tmp/second.txt"].map { URL(fileURLWithPath: $0) }
        let texts = ["first", "second"]
        let type = NSPasteboard.PasteboardType.self
        let items = [
            item(texts.map { Data($0.utf8) }, kind: .text, type: type.string),
            item(files.map(\.dataRepresentation), kind: .fileURL, type: type.fileURL)
        ]

        for item in items {
            let count = try XCTUnwrap(ClipboardHistoryPasteboard.write(item, to: board))
            XCTAssertEqual(board.changeCount, count)
            XCTAssertEqual(board.pasteboardItems?.count, item.contents.count)
            XCTAssertNotNil(board.string(forType: ClipboardHistoryPasteboard.markerType))
            let other = NSPasteboard(name: name)
            other.clearContents()
            XCTAssertNotEqual(board.changeCount, count)
        }
        XCTAssertEqual(ClipboardHistoryPasteboard.write(item([], kind: .text, type: type.string), to: board), nil)

        let count = try XCTUnwrap(ClipboardHistoryPasteboard.write(items[1], to: board))
        XCTAssertEqual(board.readObjects(forClasses: [NSURL.self]) as? [URL], files)
        XCTAssertEqual(board.changeCount, count)
        let plain = try XCTUnwrap(ClipboardHistoryPasteboard.writePlainText(texts[0], from: items[0], to: board))
        XCTAssertEqual(board.changeCount, plain)
        XCTAssertEqual(board.string(forType: .string), texts[0])
    }

    private func item(
        _ parts: [Data], kind: ClipboardContentKind, type: NSPasteboard.PasteboardType
    ) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: UUID(),
            contents: parts.enumerated().map { index, data in
                ClipboardHistoryContent(itemIndex: index, type: type.rawValue, kind: kind, data: data)
            },
            title: "", sourceBundleIdentifier: "org.example.source", firstCopiedAt: .distantPast,
            lastCopiedAt: .distantPast, numberOfCopies: 1, digest: "", byteCount: 0, kind: kind
        )
    }

    private func configuration(
        maxItemBytes: Int = 1_024,
        ignoredTypes: Set<String> = []
    ) -> ClipboardPasteboardCaptureConfiguration {
        ClipboardPasteboardCaptureConfiguration(
            maxItemBytes: maxItemBytes,
            sourceBundleIdentifier: "org.example.source",
            capturedAt: Date(timeIntervalSince1970: 1),
            ignoredTypes: ignoredTypes
        )
    }
}
