// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum TrashEmptying {
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    static let unreadableTrash =
        "OmniWM could not read the Home Trash. Check OmniWM's file and folder access in "
            + "System Settings > Privacy & Security, then try again."
    static let remainingItems = "Some items in the Home Trash could not be removed."

    static func empty() -> String? {
        let home = open(FileManager.default.homeDirectoryForCurrentUser.path, directoryFlags)
        guard home >= 0 else { return unreadableTrash }
        defer { close(home) }

        var status = stat()
        guard fstat(home, &status) == 0 else { return unreadableTrash }
        return empty(openat(home, ".Trash", directoryFlags), on: status.st_dev)
    }

    static func empty(in directory: URL) -> String? {
        empty(open(directory.path, directoryFlags))
    }

    private static func empty(_ fd: Int32, on device: dev_t? = nil) -> String? {
        guard fd >= 0 else { return unreadableTrash }
        var status = stat()
        guard fstat(fd, &status) == 0, device == nil || status.st_dev == device else {
            close(fd)
            return unreadableTrash
        }
        var path: [CChar] = []
        return removeContents(of: fd, on: status.st_dev, root: fd, path: &path) ? nil : remainingItems
    }

    static func removeContents(of fd: Int32, on device: dev_t, root: Int32, path: inout [CChar]) -> Bool {
        guard let directory = fdopendir(fd) else {
            close(fd)
            return false
        }
        defer { closedir(directory) }

        var removed = true
        while let entry = nextEntry(in: directory) {
            let capacity = Int(entry.pointee.d_namlen) + 1
            let prefixLength = path.count
            withUnsafePointer(to: &entry.pointee.d_name) { buffer in
                buffer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    path.append(contentsOf: UnsafeBufferPointer(start: $0, count: capacity))
                }
            }
            if !removeEntry(&path, root: root, on: device) { removed = false }
            path.removeLast(path.count - prefixLength)
        }
        guard errno == 0, removed else { return false }
        rewinddir(directory)
        return nextEntry(in: directory) == nil && errno == 0
    }

    private static func nextEntry(in directory: UnsafeMutablePointer<DIR>) -> UnsafeMutablePointer<dirent>? {
        let dot = UInt8(ascii: ".")
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return nil }
            let length = entry.pointee.d_namlen
            let isDotEntry = length <= 2 && withUnsafeBytes(of: &entry.pointee.d_name) {
                $0[0] == dot && (length == 1 || $0[1] == dot)
            }
            if !isDotEntry { return entry }
        }
    }

    private static func removeEntry(_ path: inout [CChar], root: Int32, on device: dev_t) -> Bool {
        // A restored folder keeps its open descriptor. Resolve every deletion from Trash instead.
        let scope = AT_RESOLVE_BENEATH | AT_SYMLINK_NOFOLLOW_ANY
        var entry = stat()
        guard fstatat(root, path, &entry, scope | AT_SYMLINK_NOFOLLOW) == 0, entry.st_dev == device else {
            return false
        }
        guard (entry.st_mode & S_IFMT) == S_IFDIR else { return unlinkat(root, path, scope) == 0 }

        let child = openat(root, path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_RESOLVE_BENEATH | O_NOFOLLOW_ANY)
        guard child >= 0 else { return false }
        var opened = stat()
        guard fstat(child, &opened) == 0, opened.st_dev == device, opened.st_ino == entry.st_ino else {
            close(child)
            return false
        }
        path[path.count - 1] = CChar(UInt8(ascii: "/"))
        let removed = removeContents(of: child, on: device, root: root, path: &path)
        path[path.count - 1] = 0
        return removed && unlinkat(root, path, scope | AT_REMOVEDIR) == 0
    }
}
