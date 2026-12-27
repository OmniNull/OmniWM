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

    enum Checkpoint: Equatable, Sendable {
        case beforeRename
        case beforeRecovery
    }

    static func read(_ url: URL, display: String? = nil, followsLinks: Bool = true) throws -> Data? {
        try read(url.path, in: AT_FDCWD, display: display ?? url.path, followsLinks: followsLinks)
    }

    private static func read(_ path: String, in directory: Int32, display: String, followsLinks: Bool) throws -> Data? {
        let flags = O_RDONLY | O_NONBLOCK | O_CLOEXEC | (followsLinks ? 0 : O_NOFOLLOW)
        let descriptor = openat(directory, path, flags)
        guard descriptor >= 0 else {
            let error = errno
            var entry = stat()
            if error == ENOENT, fstatat(directory, path, &entry, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT {
                return nil
            }
            if error == ENOENT || error == ELOOP { throw AppThemeOutputError.notRegularFile(display) }
            throw AppThemeEngineError.unreadable(display, String(cString: strerror(error)))
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            throw AppThemeEngineError.unreadable(display, String(cString: strerror(errno)))
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw AppThemeOutputError.notRegularFile(display) }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: readChunk)
        while true {
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0 {
                if errno == EINTR { continue }
                throw AppThemeEngineError.unreadable(display, String(cString: strerror(errno)))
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
        strictParents: Bool = false,
        beforeReplace: () throws -> Void = {},
        checkpoint: (Checkpoint) -> Void = { _ in }
    ) throws {
        let folder = try Directory(url.deletingLastPathComponent(), strict: strictParents, create: true)
        let name = url.lastPathComponent
        let temporary = temporaryName(beside: name)
        let mode = requested ?? folder.mode(of: name)
        let file = openat(folder.descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard file >= 0 else { throw posixError() }
        do {
            defer { close(file) }
            try write(data, to: file)
            guard fchmod(file, mode) == 0, fsync(file) == 0 else { throw posixError() }
        } catch {
            folder.remove(temporary)
            throw error
        }
        do {
            try beforeReplace()
            if let replacement, try folder.read(name, display: replacement.display) != replacement.expected {
                throw AppThemeEngineError.changedOutsideOmniWM([replacement.display])
            }
            checkpoint(.beforeRename)
            try folder.checkIdentity(display: replacement?.display ?? url.path)
        } catch {
            folder.remove(temporary)
            throw error
        }
        if let replacement {
            try folder.install(temporary, as: name, data: data, replacement: replacement, checkpoint: checkpoint)
        } else if renameat(folder.descriptor, temporary, folder.descriptor, name) != 0 {
            let failure = posixError()
            folder.remove(temporary)
            throw failure
        }
    }

    private static func temporaryName(beside name: String) -> String {
        ".\(name).omniwm-\(UUID().uuidString).tmp"
    }

    static func removeIfUnchanged(
        _ url: URL, expecting expected: Data, display: String, strictParents: Bool = false,
        checkpoint: (Checkpoint) -> Void = { _ in }
    ) throws {
        let conflict = AppThemeEngineError.changedOutsideOmniWM([display])
        let folder: Directory
        do { folder = try Directory(url.deletingLastPathComponent(), strict: strictParents, create: false) }
        catch let error as POSIXError where error.code == .ENOENT { throw conflict }
        let name = url.lastPathComponent
        guard try folder.read(name, display: display) == expected else { throw conflict }
        checkpoint(.beforeRename)
        try folder.checkIdentity(display: display)
        let temporary = temporaryName(beside: name)
        guard folder.rename(name, to: temporary, flags: UInt32(RENAME_EXCL)) else {
            if errno == ENOENT { throw conflict }
            throw posixError()
        }
        if (try? folder.read(temporary, display: display)) == expected {
            folder.remove(temporary)
            return
        }
        checkpoint(.beforeRecovery)
        guard folder.rename(temporary, to: name, flags: UInt32(RENAME_EXCL)) else {
            throw folder.recoveryCopy(temporary, display: display)
        }
        throw conflict
    }

    private struct Directory: ~Copyable {
        let descriptor: Int32
        let url: URL
        let strict: Bool

        init(_ url: URL, strict: Bool, create: Bool) throws {
            self.url = url
            self.strict = strict
            descriptor = try Self.openPath(url, strict: strict, create: create)
        }

        deinit { close(descriptor) }

        private static func openPath(_ url: URL, strict: Bool, create: Bool) throws -> Int32 {
            let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC
            if !strict {
                if create { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
                let parent = open(url.path, flags)
                guard parent >= 0 else { throw posixError() }
                return parent
            }
            var parent = open("/", flags)
            guard parent >= 0 else { throw posixError() }
            for part in url.path.split(separator: "/") {
                let name = String(part)
                let next: Int32
                do { next = try openChild(name, in: parent, flags: flags | O_NOFOLLOW, create: create) }
                catch {
                    close(parent)
                    throw error
                }
                close(parent)
                parent = next
            }
            return parent
        }

        private static func openChild(_ name: String, in parent: Int32, flags: Int32, create: Bool) throws -> Int32 {
            var next = openat(parent, name, flags)
            if next < 0, errno == ENOENT, create {
                if mkdirat(parent, name, 0o755) != 0, errno != EEXIST { throw posixError() }
                next = openat(parent, name, flags)
            }
            guard next >= 0 else { throw posixError() }
            return next
        }

        func checkIdentity(display: String) throws {
            guard strict else { return }
            let conflict = AppThemeEngineError.changedOutsideOmniWM([display])
            guard let current = try? Self.openPath(url, strict: true, create: false) else { throw conflict }
            defer { close(current) }
            var recorded = stat()
            var actual = stat()
            guard fstat(descriptor, &recorded) == 0, fstat(current, &actual) == 0,
                  recorded.st_dev == actual.st_dev, recorded.st_ino == actual.st_ino
            else { throw conflict }
        }

        func mode(of name: String) -> mode_t {
            var info = stat()
            return fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 ? info.st_mode & 0o777 : 0o644
        }

        func read(_ name: String, display: String) throws -> Data? {
            try AppThemeFileWriter.read(name, in: descriptor, display: display, followsLinks: false)
        }

        func remove(_ name: String) {
            unlinkat(descriptor, name, 0)
        }

        func rename(_ name: String, to destination: String, flags: UInt32) -> Bool {
            renameatx_np(descriptor, name, descriptor, destination, flags) == 0
        }

        func install(
            _ temporary: String, as name: String, data: Data, replacement: Replacement,
            checkpoint: (Checkpoint) -> Void
        ) throws {
            let conflict = AppThemeEngineError.changedOutsideOmniWM([replacement.display])
            let flags = replacement.expected == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
            guard rename(temporary, to: name, flags: flags) else {
                let error = posixError()
                remove(temporary)
                if error.code == .EEXIST || error.code == .ENOENT { throw conflict }
                throw error
            }
            guard let expected = replacement.expected else { return }
            // A swap retains the actual file we displaced, including any save after the last read.
            if (try? read(temporary, display: replacement.display)) == expected {
                remove(temporary)
                return
            }
            checkpoint(.beforeRecovery)
            if (try? read(name, display: replacement.display)) == data,
               rename(temporary, to: name, flags: UInt32(RENAME_SWAP)),
               (try? read(temporary, display: replacement.display)) == data
            {
                remove(temporary)
                throw conflict
            }
            throw recoveryCopy(temporary, display: replacement.display)
        }

        func recoveryCopy(_ name: String, display: String) -> AppThemeEngineError {
            var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            let actual = bytes.withUnsafeMutableBufferPointer { buffer -> URL in
                guard let pointer = buffer.baseAddress, fcntl(descriptor, F_GETPATH, pointer) == 0 else { return url }
                return URL(fileURLWithFileSystemRepresentation: pointer, isDirectory: true, relativeTo: nil)
            }
            return .recoveryCopies([.init(path: display, copy: actual.appendingPathComponent(name).path)])
        }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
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
