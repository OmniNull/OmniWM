// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum ExternalClaimFileError: Error, Equatable, LocalizedError {
    case notOwnedDirectory(String)
    case invalidFile(String)
    case tooLarge(String)
    case atomicWriteFailed(String)
    case directoryUnavailable(String)

    var errorDescription: String? {
        switch self {
        case let .notOwnedDirectory(path): "External claims path is not an owned directory: \(path)"
        case let .invalidFile(path): "External claim file is not an owned regular file: \(path)"
        case let .tooLarge(path): "External claim file exceeds the size limit: \(path)"
        case let .atomicWriteFailed(path): "Could not write external claim file atomically: \(path)"
        case let .directoryUnavailable(path): "Could not list external claims directory: \(path)"
        }
    }
}

enum ExternalClaimFiles {
    static func isOwnedDirectory(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR && info.st_uid == geteuid()
    }

    static func ensureOwnedDirectory(_ url: URL, create: Bool) throws {
        if isOwnedDirectory(url) { return }
        if create {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            guard isOwnedDirectory(url) else { throw ExternalClaimFileError.notOwnedDirectory(url.path) }
            _ = chmod(url.path, 0o700)
            return
        }
        throw ExternalClaimFileError.notOwnedDirectory(url.path)
    }

    static func verifyOwnedDirectoryChain(_ directories: [URL]) throws {
        for directory in directories {
            guard isOwnedDirectory(directory) else {
                throw ExternalClaimFileError.notOwnedDirectory(directory.path)
            }
        }
    }

    static func readRegularFile(at url: URL, maxBytes: Int) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw ExternalClaimFileError.invalidFile(url.path) }
        defer { close(descriptor) }

        var info = stat()
        guard fstat(descriptor, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid(),
              (info.st_mode & 0o077) == 0
        else {
            throw ExternalClaimFileError.invalidFile(url.path)
        }
        guard info.st_size >= 0, info.st_size <= maxBytes else {
            throw ExternalClaimFileError.tooLarge(url.path)
        }

        var data = Data()
        data.reserveCapacity(Int(info.st_size))
        var buffer = [UInt8](repeating: 0, count: min(65_536, maxBytes + 1))
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                read(descriptor, bytes.baseAddress, bytes.count)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw ExternalClaimFileError.invalidFile(url.path)
            }
            if count == 0 { break }
            data.append(contentsOf: buffer[0 ..< count])
            if data.count > maxBytes { throw ExternalClaimFileError.tooLarge(url.path) }
        }
        return data
    }

    static func writeAtomically(_ data: Data, to destination: URL, mode: Int = 0o600) throws {
        let directory = destination.deletingLastPathComponent()
        let temporaryName = ".\(UUID().uuidString).tmp"
        let temporary = directory.appendingPathComponent(temporaryName)
        let descriptor = open(
            temporary.path,
            O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
            mode_t(mode)
        )
        guard descriptor >= 0 else {
            throw ExternalClaimFileError.atomicWriteFailed(destination.path)
        }

        var shouldRemoveTemporary = true
        defer {
            if shouldRemoveTemporary { unlink(temporary.path) }
        }
        var didWrite = true
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    didWrite = false
                    return
                }
                offset += count
            }
        }
        if didWrite {
            _ = fchmod(descriptor, mode_t(mode))
            didWrite = fsync(descriptor) == 0
        }
        if close(descriptor) != 0 { didWrite = false }
        guard didWrite else {
            throw ExternalClaimFileError.atomicWriteFailed(destination.path)
        }
        guard rename(temporary.path, destination.path) == 0 else {
            throw ExternalClaimFileError.atomicWriteFailed(destination.path)
        }
        shouldRemoveTemporary = false
    }

    static func removeFile(_ url: URL) {
        guard unlink(url.path) != 0, errno != ENOENT else { return }
        _ = errno
    }

    static func regularFileNames(in directory: URL, suffix: String) throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { !$0.hasPrefix(".") && $0.hasSuffix(suffix) }
                .sorted()
        } catch {
            throw ExternalClaimFileError.directoryUnavailable(directory.path)
        }
    }
}
