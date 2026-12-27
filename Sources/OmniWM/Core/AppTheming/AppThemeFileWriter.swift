// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CryptoKit
import Darwin
import Foundation

enum AppThemeFileWriter {
    struct Replacement {
        let expected: Data?
        let display: String
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ text: String) -> String {
        digest(Data(text.utf8))
    }

    private static let readChunk = 65536

    static func read(_ url: URL, display: String? = nil, followsLinks: Bool = true) throws -> Data? {
        let name = display ?? url.path
        let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC | (followsLinks ? 0 : O_NOFOLLOW)
        let descriptor = open(url.path, flags)
        guard descriptor >= 0 else {
            let error = errno
            var entry = stat()
            if error == ENOENT, lstat(url.path, &entry) != 0 { return nil }
            if error == ENOENT { throw AppThemeOutputError.notRegularFile(name) }
            throw AppThemeEngineError.unreadable(name, String(cString: strerror(error)))
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw AppThemeEngineError.unreadable(name, String(cString: strerror(errno)))
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw AppThemeOutputError.notRegularFile(name) }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: readChunk)
        while true {
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw AppThemeEngineError.unreadable(name, String(cString: strerror(errno)))
            }
            guard count > 0 else { return data }
            data.append(contentsOf: chunk[0 ..< count])
        }
    }

    static func writeAtomically(
        _ data: Data,
        to url: URL,
        mode requested: mode_t? = nil,
        replacing replacement: Replacement? = nil,
        beforeReplace: () throws -> Void = {}
    ) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var mode: mode_t = 0o644
        var info = stat()
        if lstat(url.path, &info) == 0 {
            mode = info.st_mode & 0o777
        }
        if let requested { mode = requested }
        let temporary = temporaryFile(beside: url)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        do {
            try write(data, to: descriptor)
            guard fchmod(descriptor, mode) == 0, fsync(descriptor) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            close(descriptor)
        } catch {
            close(descriptor)
            unlink(temporary.path)
            throw error
        }
        do {
            try beforeReplace()
        } catch {
            unlink(temporary.path)
            throw error
        }
        if let replacement {
            try install(temporary, at: url, data: data, replacement: replacement)
            return
        }
        guard rename(temporary.path, url.path) == 0 else {
            let failure = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            unlink(temporary.path)
            throw failure
        }
    }

    private static func temporaryFile(beside url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(
            ".\(url.lastPathComponent).omniwm-\(UUID().uuidString).tmp"
        )
    }

    private static func install(_ temporary: URL, at url: URL, data: Data, replacement: Replacement) throws {
        let conflict = AppThemeEngineError.changedOutsideOmniWM([replacement.display])
        let flags = replacement.expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
        guard renamex_np(temporary.path, url.path, flags) == 0 else {
            let error = errno
            unlink(temporary.path)
            if error == EEXIST || error == ENOENT { throw conflict }
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }
        guard let expected = replacement.expected else { return }
        // A swap retains the actual file we displaced, including any save after the last read.
        if (try? read(temporary, followsLinks: false)) == expected {
            unlink(temporary.path)
            return
        }
        if (try? read(url, followsLinks: false)) == data,
           renamex_np(temporary.path, url.path, UInt32(RENAME_SWAP)) == 0,
           (try? read(temporary, followsLinks: false)) == data
        {
            unlink(temporary.path)
            throw conflict
        }
        throw AppThemeEngineError.recoveryCopies([.init(path: replacement.display, copy: temporary.path)])
    }

    static func removeIfUnchanged(_ url: URL, expecting expected: Data, display: String) throws {
        let conflict = AppThemeEngineError.changedOutsideOmniWM([display])
        guard try read(url, display: display, followsLinks: false) == expected else { throw conflict }
        let temporary = temporaryFile(beside: url)
        guard renamex_np(url.path, temporary.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == ENOENT { throw conflict }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        if (try? read(temporary, followsLinks: false)) == expected {
            unlink(temporary.path)
            return
        }
        guard renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            throw AppThemeEngineError.recoveryCopies([.init(path: display, copy: temporary.path)])
        }
        throw conflict
    }

    private static func write(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                offset += written
            }
        }
    }
}
