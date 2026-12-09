// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog
import XCTest

final class CatalogFormatsTests: XCTestCase {
    func testIndexAndPayloadRoundTrip() throws {
        let payload = Fixture.payload()
        let bytes = try CatalogCodec.encode(payload)
        let package = Fixture.package(bytes: bytes)
        let index = CatalogIndex(
            generatedAt: Fixture.generatedAt,
            packages: [package],
            removed: [CatalogRemoval(id: "local/old", reason: "Withdrawn", critical: false)],
            skipped: [CatalogSkip(source: "local/missing", reason: "Missing manifest")]
        )

        let decoded = try CatalogCodec.decodeIndex(CatalogCodec.encode(index))
        XCTAssertEqual(decoded, index)
        XCTAssertEqual(try CatalogVerification.verify(bytes, against: package), payload)
    }

    func testEncodingIsIndependentOfFileAndPackageOrder() throws {
        let forwardFiles = Fixture.files
        let reverseFiles = Array(forwardFiles.reversed())
        let bytes = try CatalogCodec.encode(Fixture.payload(files: forwardFiles))
        XCTAssertEqual(bytes, try CatalogCodec.encode(Fixture.payload(files: reverseFiles)))

        let first = Fixture.package(bytes: bytes, files: forwardFiles)
        let second = Fixture.package(bytes: bytes, id: "local/theme", files: reverseFiles)
        let reversedFirst = Fixture.package(bytes: bytes, files: reverseFiles)
        let reversedSecond = Fixture.package(bytes: bytes, id: second.id, files: forwardFiles)
        let forward = CatalogIndex(generatedAt: Fixture.generatedAt, packages: [first, second])
        let reverse = CatalogIndex(generatedAt: Fixture.generatedAt, packages: [reversedSecond, reversedFirst])

        XCTAssertEqual(try CatalogCodec.encode(forward), try CatalogCodec.encode(reverse))
    }

    func testUnknownKindDoesNotHideKnownEntries() throws {
        let bytes = try CatalogCodec.encode(Fixture.payload())
        let package = Fixture.package(bytes: bytes)
        let other = Fixture.package(bytes: bytes, id: "local/theme")
        let index = CatalogIndex(generatedAt: Fixture.generatedAt, packages: [package, other])
        let encoded = try CatalogCodec.encode(index)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var entries = try XCTUnwrap(json["packages"] as? [[String: Any]])
        entries.insert(["kind": "future-kind"], at: 1)
        json["packages"] = entries

        let mixedKinds = try JSONSerialization.data(withJSONObject: json)
        XCTAssertEqual(try CatalogCodec.decodeIndex(mixedKinds), index)

        entries.insert(["kind": CatalogKind.widget.rawValue], at: 1)
        json["packages"] = entries
        let malformedKnownKind = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try CatalogCodec.decodeIndex(malformedKnownKind))
    }

    func testUnknownCategoryFallsBackWithoutAcceptingMalformedValues() throws {
        let bytes = try CatalogCodec.encode(Fixture.payload())
        let package = Fixture.package(bytes: bytes)
        let neighbor = Fixture.package(bytes: bytes, id: "local/theme", category: .media)
        let index = CatalogIndex(generatedAt: Fixture.generatedAt, packages: [package, neighbor])
        let encoded = try CatalogCodec.encode(index)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var entries = try XCTUnwrap(json["packages"] as? [[String: Any]])
        let position = try XCTUnwrap(entries.firstIndex { $0["id"] as? String == package.id })
        entries[position]["category"] = "Future Category"
        json["packages"] = entries
        XCTAssertEqual(try CatalogCodec.decodeIndex(JSONSerialization.data(withJSONObject: json)), index)

        entries[position]["category"] = [package.category.rawValue]
        json["packages"] = entries
        let malformed = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try CatalogCodec.decodeIndex(malformed)) { error in
            guard case let DecodingError.typeMismatch(_, context) = error else {
                return XCTFail("Expected a category type mismatch, got \(error)")
            }
            XCTAssertEqual(context.codingPath.last?.stringValue, "category")
        }
    }

    func testRejectsAssetSizeAndDigestMismatchesBeforeDecoding() throws {
        let bytes = Data("Not payload JSON".utf8)
        assertFailure(.assetSize, try CatalogVerification.verify(
            bytes, against: Fixture.package(bytes: bytes, assetSize: bytes.count + 1)
        ))
        assertFailure(.assetHash, try CatalogVerification.verify(
            bytes, against: Fixture.package(bytes: bytes, assetHash: CatalogVerification.sha256(Data()))
        ))
        assertFailure(.malformedPayload, try CatalogVerification.verify(bytes, against: Fixture.package(bytes: bytes)))
    }

    func testRejectsPayloadIdentityMismatches() throws {
        let mismatches = [
            Fixture.payload(id: Fixture.id + "-other"),
            Fixture.payload(kind: .style),
            Fixture.payload(name: Fixture.name + "-other"),
            Fixture.payload(version: Fixture.nextVersion)
        ]

        for payload in mismatches {
            try assertRejected(payload, as: .identityMismatch)
        }
    }

    func testRejectsTamperedExtraAndMissingFiles() throws {
        let original = Fixture.source
        let sameSize = Data(repeating: UInt8.max, count: original.data.count)
        let modified = CatalogPayloadFile(path: original.path, data: sameSize)
        let wrongSize = CatalogPayloadFile(path: original.path, data: original.data + sameSize)
        let extra = CatalogPayloadFile(path: "extra.txt", data: Data())

        try assertRejected(Fixture.payload(files: [modified, Fixture.manifest]), as: .fileHash(original.path))
        try assertRejected(Fixture.payload(files: [wrongSize, Fixture.manifest]), as: .fileSize(original.path))
        try assertRejected(Fixture.payload(files: Fixture.files + [extra]), as: .extraFile(extra.path))
        try assertRejected(Fixture.payload(files: [Fixture.manifest]), as: .missingFile(original.path))
    }

    func testRejectsInvalidAndCollidingPathsAndExecutables() {
        let invalidPaths = ["docs/../LICENSE", "docs\u{0600}/../LICENSE"]
        let directoryChild = "assets/child"
        let executable = CatalogPayloadFile(path: Fixture.source.path, data: Fixture.source.data, executable: true)
        for invalidPath in invalidPaths {
            assertFailure(.invalidPath(invalidPath), try CatalogVerification.validate(Fixture.payload(files: [
                CatalogPayloadFile(path: invalidPath, data: Data())
            ])))
        }
        assertFailure(.duplicatePath("assets"), try CatalogVerification.validate(Fixture.payload(files: [
            CatalogPayloadFile(path: "ASSETS", data: Data()), CatalogPayloadFile(path: "assets", data: Data())
        ])))
        assertFailure(.pathClash("assets"), try CatalogVerification.validate(Fixture.payload(files: [
            CatalogPayloadFile(path: "assets", data: Data()), CatalogPayloadFile(path: directoryChild, data: Data())
        ])))
        assertFailure(
            .executableFile(executable.path),
            try CatalogVerification.validate(Fixture.payload(files: [executable]))
        )
    }

    func testPathsACaseInsensitiveVolumeMergesCollideAndDistinctLettersDoNot() {
        for pair in [["straße", "strasse"], ["aς", "aσ"], ["ﬁle", "file"]] {
            XCTAssertThrowsError(try CatalogVerification.validate(Fixture.payload(files: pair.map {
                CatalogPayloadFile(path: $0, data: Data())
            }))) { error in
                guard case let .duplicatePath(path)? = error as? CatalogVerification.Failure else {
                    return XCTFail("\(error)")
                }
                XCTAssertTrue(pair.contains(path), path)
            }
        }
        XCTAssertNoThrow(try CatalogVerification.validate(Fixture.payload(files: [
            CatalogPayloadFile(path: "ı", data: Data()), CatalogPayloadFile(path: "i", data: Data())
        ])))
    }

    func testRejectsOversizedIndexAndEncodedAssetBeforeDecoding() {
        assertFailure(.indexTooLarge, try CatalogCodec.decodeIndex(Data(count: CatalogLimits.indexBytes + 1)))
        let bytes = Data(count: CatalogLimits.encodedPackageBytes + 1)
        let package = Fixture.package(bytes: bytes, assetHash: "unverified")
        assertFailure(.encodedPackageTooLarge, try CatalogVerification.verify(bytes, against: package))
    }

    func testRejectsPackagesOverFileCountAndDecodedByteLimits() {
        let files = (0 ... CatalogLimits.filesPerPackage).map { index in
            CatalogPayloadFile(path: "file-\(index)", data: Data())
        }
        assertFailure(.tooManyFiles, try CatalogVerification.validate(Fixture.payload(files: files)))

        let large = CatalogPayloadFile(path: "image.jpg", data: Data(count: CatalogLimits.decodedPackageBytes))
        let oversized = [large, Fixture.source]
        assertFailure(.decodedPackageTooLarge, try CatalogVerification.validate(Fixture.payload(files: oversized)))
    }

    func testRejectsLuauFilesOverSourceLimit() {
        let large = CatalogPayloadFile(path: Fixture.source.path, data: Data(count: CatalogLimits.luauSourceBytes + 1))
        assertFailure(
            .luauSourceTooLarge(large.path),
            try CatalogVerification.validate(Fixture.payload(files: [large]))
        )
    }

    private func assertRejected(
        _ payload: CatalogPayload, as expected: CatalogVerification.Failure,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let bytes = try CatalogCodec.encode(payload)
        let package = Fixture.package(bytes: bytes)
        assertFailure(expected, try CatalogVerification.verify(bytes, against: package), file: file, line: line)
    }

    private func assertFailure<Value>(
        _ expected: CatalogVerification.Failure, _ expression: @autoclosure () throws -> Value,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            XCTAssertEqual(error as? CatalogVerification.Failure, expected, file: file, line: line)
        }
    }
}

private enum Fixture {
    static let generatedAt = Date(timeIntervalSinceReferenceDate: 0)
    static let id = "local/clock"
    static let name = "clock"
    static let version = "1.0.0"
    static let nextVersion = "1.1.0"
    static let source = CatalogPayloadFile(path: "component.luau", data: Data("return {}".utf8))
    static let manifest = CatalogPayloadFile(path: "component.manifest.luau", data: Data("return {}".utf8))
    static let files = [source, manifest]

    static func payload(
        id: String = Fixture.id, kind: CatalogKind = .widget, name: String = Fixture.name,
        version: String = Fixture.version, files: [CatalogPayloadFile] = Fixture.files
    ) -> CatalogPayload {
        CatalogPayload(id: id, kind: kind, name: name, version: version, files: files)
    }

    static func package(
        bytes: Data, id: String = Fixture.id, files: [CatalogPayloadFile] = Fixture.files,
        assetSize: Int? = nil, assetHash: String? = nil, category: CatalogCategory = .other
    ) -> CatalogPackage {
        CatalogPackage(
            id: id, kind: .widget, name: name, version: version, category: category, license: "GPL-2.0-only",
            repository: CatalogRepository(id: 0, fullName: "local"), firstListedAt: generatedAt,
            files: files.map { CatalogFile(
                path: $0.path,
                size: $0.data.count,
                sha256: CatalogVerification.sha256($0.data)
            ) },
            asset: CatalogAsset(
                url: "packages/clock-\(version).json",
                size: assetSize ?? bytes.count,
                sha256: assetHash ?? CatalogVerification.sha256(bytes)
            )
        )
    }
}
