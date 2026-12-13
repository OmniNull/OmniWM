// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CryptoKit
import Foundation

package enum CatalogVerification {
    package static let licenseFileNames = ["LICENSE", "LICENSE.md", "LICENSE.txt", "COPYING"]

    package enum Failure: LocalizedError, Equatable {
        case unsupportedIndexFormat(Int)
        case unsupportedPayloadFormat(Int)
        case duplicatePackageID(String)
        case indexTooLarge
        case encodedPackageTooLarge
        case decodedPackageTooLarge
        case tooManyFiles
        case luauSourceTooLarge(String)
        case assetSize
        case assetHash
        case malformedPayload
        case identityMismatch
        case invalidPath(String)
        case duplicatePath(String)
        case pathClash(String)
        case executableFile(String)
        case extraFile(String)
        case missingFile(String)
        case fileSize(String)
        case fileHash(String)

        package var errorDescription: String? {
            switch self {
            case let .unsupportedIndexFormat(format): "Unsupported catalog format \(format)"
            case let .unsupportedPayloadFormat(format): "Unsupported package format \(format)"
            case let .duplicatePackageID(id): "Package \(id) appears more than once"
            case .indexTooLarge: "Catalog exceeds \(CatalogLimits.indexBytes) bytes"
            case .encodedPackageTooLarge: "Encoded package exceeds \(CatalogLimits.encodedPackageBytes) bytes"
            case .decodedPackageTooLarge: "Package file contents exceed \(CatalogLimits.decodedPackageBytes) bytes"
            case .tooManyFiles: "Package has more than \(CatalogLimits.filesPerPackage) files"
            case let .luauSourceTooLarge(path): "\(path) exceeds \(CatalogLimits.luauSourceBytes) bytes"
            case .assetSize: "Package size differs from the catalog"
            case .assetHash: "Package SHA-256 differs from the catalog"
            case .malformedPayload: "Package does not contain valid payload JSON"
            case .identityMismatch: "Package identity differs from the catalog"
            case let .invalidPath(path): "Invalid package path \(path)"
            case let .duplicatePath(path): "\(path) appears more than once"
            case let .pathClash(path): "\(path) is both a file and a folder"
            case let .executableFile(path): "\(path) is executable"
            case let .extraFile(path): "\(path) is not in the catalog file list"
            case let .missingFile(path): "Package is missing \(path)"
            case let .fileSize(path): "\(path) has a different size from the catalog"
            case let .fileHash(path): "\(path) has a different SHA-256 from the catalog"
            }
        }
    }

    package static func verify(_ data: Data, against package: CatalogPackage) throws -> CatalogPayload {
        guard data.count <= CatalogLimits.encodedPackageBytes else { throw Failure.encodedPackageTooLarge }
        guard data.count == package.asset.size else { throw Failure.assetSize }
        guard sha256(data) == package.asset.sha256 else { throw Failure.assetHash }
        guard let payload = try? JSONDecoder().decode(CatalogPayload.self, from: data) else {
            throw Failure.malformedPayload
        }
        guard payload.id == package.id, payload.kind == package.kind,
              payload.name == package.name, payload.version == package.version
        else { throw Failure.identityMismatch }
        try validate(payload, programs: Set(package.capabilities.programs.map(\.path)))
        try verifyFiles(payload.files, against: package.files)
        return payload
    }

    package static func validate(_ payload: CatalogPayload, programs: Set<String> = []) throws {
        guard payload.format == CatalogPayload.currentFormat
        else { throw Failure.unsupportedPayloadFormat(payload.format) }
        guard payload.files.count <= CatalogLimits.filesPerPackage else { throw Failure.tooManyFiles }
        var paths = Set<String>()
        var directories = Set<String>()
        var remainingBytes = CatalogLimits.decodedPackageBytes
        for file in payload.files {
            try insertPath(file.path, paths: &paths, directories: &directories)
            guard !file.executable || programs.contains(file.path) else { throw Failure.executableFile(file.path) }
            if file.path.lowercased().hasSuffix(".luau"), file.data.count > CatalogLimits.luauSourceBytes {
                throw Failure.luauSourceTooLarge(file.path)
            }
            guard file.data.count <= remainingBytes else { throw Failure.decodedPackageTooLarge }
            remainingBytes -= file.data.count
        }
    }

    package static func isRelativePath(_ path: String) -> Bool {
        path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.first != UInt8(ascii: ".") && !$0.contains(UInt8(ascii: "\\")) && !$0.contains(0)
        } && !path.isEmpty
    }

    package static func isPackageVersion(_ value: String) -> Bool {
        value.range(of: #"\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z"#, options: .regularExpression) != nil
            && value.split(separator: ".").allSatisfy { Int($0) != nil }
    }

    package static func isFlexPath(_ path: String) -> Bool {
        path.lowercased().hasSuffix(".luau") || path == "README.md" || path.hasPrefix("previews/")
            || licenseFileNames.contains(path)
    }

    package static func pathKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping
            .folding(options: .caseInsensitive, locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    package static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func insertPath(_ path: String, paths: inout Set<String>, directories: inout Set<String>) throws {
        guard isRelativePath(path) else { throw Failure.invalidPath(path) }
        let key = pathKey(path)
        guard paths.insert(key).inserted else { throw Failure.duplicatePath(path) }
        guard !directories.contains(key) else { throw Failure.pathClash(path) }
        let bytes = key.utf8
        for slash in bytes.indices where bytes[slash] == UInt8(ascii: "/") {
            let parent = String(decoding: bytes[..<slash], as: UTF8.self)
            guard !paths.contains(parent) else { throw Failure.pathClash(parent) }
            directories.insert(parent)
        }
    }

    private static func verifyFiles(_ files: [CatalogPayloadFile], against expected: [CatalogFile]) throws {
        guard expected.count <= CatalogLimits.filesPerPackage else { throw Failure.tooManyFiles }
        var entries: [String: CatalogFile] = [:]
        entries.reserveCapacity(expected.count)
        var paths = Set<String>()
        var directories = Set<String>()
        for entry in expected {
            try insertPath(entry.path, paths: &paths, directories: &directories)
            entries[entry.path] = entry
        }
        for file in files {
            guard let entry = entries.removeValue(forKey: file.path) else { throw Failure.extraFile(file.path) }
            guard file.data.count == entry.size else { throw Failure.fileSize(file.path) }
            guard sha256(file.data) == entry.sha256 else { throw Failure.fileHash(file.path) }
        }
        if let missing = entries.keys.min() { throw Failure.missingFile(missing) }
    }
}
