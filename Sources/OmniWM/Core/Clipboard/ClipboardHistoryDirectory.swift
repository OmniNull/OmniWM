// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

struct ClipboardHistoryDirectory: ~Copyable {
    private let descriptor: Int32

    init(_ directory: URL) throws {
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw Self.ioError() }
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    func read(_ id: UUID, expectedSize: Int?) throws -> Data {
        let file = openat(descriptor, id.uuidString, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw Self.ioError() }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { throw Self.ioError() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              let size = Int(exactly: info.st_size), expectedSize == nil || expectedSize == size
        else { throw CocoaError(.fileReadCorruptFile) }
        var data = Data(count: size)
        try data.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress else { throw CocoaError(.fileReadCorruptFile) }
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.read(file, base.advanced(by: offset), buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count >= 0 else { throw Self.ioError() }
                guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
                offset += count
            }
        }
        return data
    }

    func replace(_ name: String, with data: Data) throws {
        let temporary = UUID().uuidString
        let file = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard file >= 0 else { throw Self.ioError() }
        do {
            do {
                try Self.write(data, to: file)
            } catch {
                close(file)
                throw error
            }
            guard close(file) == 0, renameat(descriptor, temporary, descriptor, name) == 0 else {
                throw Self.ioError()
            }
        } catch {
            remove(temporary)
            throw error
        }
    }

    private static func write(_ data: Data, to file: Int32) throws {
        try data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { throw CocoaError(.fileWriteUnknown) }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(file, base.advanced(by: offset), buffer.count - offset)
                if written < 0, errno == EINTR { continue }
                guard written >= 0 else { throw ioError() }
                guard written > 0 else { throw POSIXError(.EIO) }
                offset += written
            }
        }
    }

    func removeUnreferenced(keeping ids: borrowing Set<UUID>) throws {
        let copy = dup(descriptor)
        guard copy >= 0 else { throw Self.ioError() }
        guard let stream = fdopendir(copy) else {
            let error = Self.ioError()
            close(copy)
            throw error
        }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw Self.ioError() }
                return
            }
            let length = Int(entry.pointee.d_namlen)
            guard length == MemoryLayout<uuid_string_t>.size - 1 else { continue }
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix(length), as: UTF8.self)
            }
            guard let id = UUID(uuidString: name), !ids.contains(id), id.uuidString == name else { continue }
            remove(name)
        }
    }

    func remove(_ name: String) {
        if unlinkat(descriptor, name, 0) != 0, errno != ENOENT {
            Log.config.error("Failed to remove clipboard data: \(Self.ioError().localizedDescription)")
        }
    }

    private static func ioError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
