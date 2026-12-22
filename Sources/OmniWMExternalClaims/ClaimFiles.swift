// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

package struct ClaimFileError: Error, Equatable, Sendable {
    package let operation: String
    package let path: String
    package let code: Int32
}

package enum ClaimStaleCleanup: Sendable, Equatable {
    case absent
    case removed
    case heldByLiveProvider
    case failed(Int32)
}

package struct ClaimPaths: Sendable {
    package let root: String

    package init(root: URL) {
        self.root = root.standardizedFileURL.path
    }

    package static var live: ClaimPaths {
        ClaimPaths(
            root: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.barut.OmniWM/external-claims")
        )
    }

    package var capability: String {
        root + "/" + ClaimWire.capabilityFile
    }

    package var claims: String {
        root + "/" + ClaimWire.claimsDirectory
    }

    package var acknowledgements: String {
        root + "/" + ClaimWire.acknowledgementsDirectory
    }

    package func acknowledgement(_ id: UUID) -> String {
        acknowledgements + "/" + id.uuidString + ".json"
    }

    var directories: [String] {
        var current = root
        var result = [root]
        for component in ClaimWire.claimsDirectory.split(separator: "/") {
            current += "/" + String(component)
            result.append(current)
        }
        result.append(acknowledgements)
        return result
    }
}

final class ClaimDescriptor: Sendable {
    let raw: Int32

    init(raw: Int32) {
        self.raw = raw
    }

    deinit {
        _ = Darwin.close(raw)
    }
}

struct ClaimFileStamp: Equatable {
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int
}

enum ClaimFile {
    static let directoryMode: mode_t = 0o700
    static let fileMode: mode_t = 0o600
    static let permissionMask: mode_t = 0o777

    static func prepare(_ paths: ClaimPaths) throws -> ClaimDescriptor {
        let parent = (paths.root as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
        try secureDirectory(paths.root)
        let held = try lease(directory: paths.root)
        for directory in paths.directories.dropFirst() {
            try secureDirectory(directory)
        }
        return held
    }

    static func secureDirectory(_ path: String) throws {
        if Darwin.mkdir(path, directoryMode) != 0, errno != EEXIST {
            throw ClaimFileError(operation: "mkdir", path: path, code: errno)
        }
        let raw = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard raw >= 0 else { throw ClaimFileError(operation: "open", path: path, code: errno) }
        let descriptor = ClaimDescriptor(raw: raw)
        defer { withExtendedLifetime(descriptor) {} }
        var info = stat()
        guard Darwin.fstat(raw, &info) == 0 else { throw ClaimFileError(operation: "fstat", path: path, code: errno) }
        guard info.st_uid == geteuid() else { throw ClaimFileError(operation: "owner", path: path, code: EPERM) }
        if info.st_mode & permissionMask != directoryMode, Darwin.fchmod(raw, directoryMode) != 0 {
            throw ClaimFileError(operation: "fchmod", path: path, code: errno)
        }
    }

    static func lease(directory: String) throws -> ClaimDescriptor {
        let raw = Darwin.open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard raw >= 0 else { throw ClaimFileError(operation: "open", path: directory, code: errno) }
        let descriptor = ClaimDescriptor(raw: raw)
        let lock: (Int32, Int32) -> Int32 = flock
        guard lock(raw, LOCK_EX | LOCK_NB) == 0 else {
            throw ClaimFileError(operation: "flock", path: directory, code: errno)
        }
        return descriptor
    }

    static func watch(directory: String) throws -> ClaimDescriptor {
        let raw = Darwin.open(directory, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard raw >= 0 else { throw ClaimFileError(operation: "watch", path: directory, code: errno) }
        return ClaimDescriptor(raw: raw)
    }

    static func names(in directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    static func stamp(_ path: String) -> ClaimFileStamp? {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0 else { return nil }
        return ClaimFileStamp(
            inode: UInt64(info.st_ino),
            size: Int64(info.st_size),
            seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec
        )
    }

    static func load(_ path: String) -> Data? {
        let raw = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard raw >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: raw, closeOnDealloc: true)
        var info = stat()
        guard Darwin.fstat(raw, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(),
              info.st_mode & permissionMask == fileMode,
              info.st_size <= off_t(ClaimWire.maximumFileBytes),
              let data = try? handle.read(upToCount: ClaimWire.maximumFileBytes + 1),
              data.count <= ClaimWire.maximumFileBytes
        else { return nil }
        return data
    }

    static func store(_ data: Data, directory: String, name: String) throws {
        let temporary = directory + "/." + name + "." + UUID().uuidString
        let raw = Darwin.open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, fileMode)
        guard raw >= 0 else { throw ClaimFileError(operation: "create", path: temporary, code: errno) }
        let handle = FileHandle(fileDescriptor: raw, closeOnDealloc: true)
        do {
            guard Darwin.fchmod(raw, fileMode) == 0 else {
                throw ClaimFileError(operation: "fchmod", path: temporary, code: errno)
            }
            try handle.write(contentsOf: data)
            try handle.close()
            let destination = directory + "/" + name
            guard Darwin.rename(temporary, destination) == 0 else {
                throw ClaimFileError(operation: "rename", path: destination, code: errno)
            }
        } catch {
            discard(temporary)
            throw error
        }
    }

    static func discard(_ path: String) {
        _ = Darwin.unlink(path)
    }

    private static func isAcknowledgement(_ name: String) -> Bool {
        if ClaimWire.producerID(fileName: name) != nil { return true }
        guard name.first == ".", let split = name.lastIndex(of: "."), split != name.startIndex,
              ClaimWire.canonicalUUID(String(name[name.index(after: split)...])) != nil else { return false }
        return ClaimWire.producerID(fileName: String(name[..<split].dropFirst())) != nil
    }

    static func discardOwnedFiles(in directory: String) {
        for name in names(in: directory) where isAcknowledgement(name) {
            let path = directory + "/" + name
            var info = stat()
            guard Darwin.lstat(path, &info) == 0,
                  info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid()
            else { continue }
            discard(path)
        }
    }

    static func discardStaleCapability(_ paths: ClaimPaths) -> ClaimStaleCleanup {
        var info = stat()
        guard Darwin.lstat(paths.capability, &info) == 0 else {
            return errno == ENOENT ? .absent : .failed(errno)
        }
        let held: ClaimDescriptor
        do {
            held = try lease(directory: paths.root)
        } catch let error as ClaimFileError {
            return error.code == EWOULDBLOCK ? .heldByLiveProvider : .failed(error.code)
        } catch {
            return .failed(EIO)
        }
        defer { withExtendedLifetime(held) {} }
        guard Darwin.lstat(paths.capability, &info) == 0 else {
            return errno == ENOENT ? .absent : .failed(errno)
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else { return .failed(EPERM) }
        return Darwin.unlink(paths.capability) == 0 ? .removed : .failed(errno)
    }
}
