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
        return removeContents(of: fd, on: status.st_dev) ? nil : remainingItems
    }

    private static func removeContents(of fd: Int32, on device: dev_t) -> Bool {
        guard let directory = fdopendir(fd) else {
            close(fd)
            return false
        }
        defer { closedir(directory) }

        var removed = true
        while let entry = nextEntry(in: directory) {
            let capacity = Int(entry.pointee.d_namlen) + 1
            let deleted = withUnsafePointer(to: &entry.pointee.d_name) { buffer in
                buffer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                    removeEntry($0, from: fd, on: device)
                }
            }
            if !deleted { removed = false }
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

    private static func removeEntry(_ name: UnsafePointer<CChar>, from parent: Int32, on device: dev_t) -> Bool {
        var entry = stat()
        guard fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0, entry.st_dev == device else { return false }
        guard (entry.st_mode & S_IFMT) == S_IFDIR else { return unlinkat(parent, name, 0) == 0 }

        // Do not descend into a replacement directory or follow a symlink after inspecting the entry.
        let child = openat(parent, name, directoryFlags)
        guard child >= 0 else { return false }
        var opened = stat()
        guard fstat(child, &opened) == 0, opened.st_dev == device, opened.st_ino == entry.st_ino else {
            close(child)
            return false
        }
        return removeContents(of: child, on: device) && unlinkat(parent, name, AT_REMOVEDIR) == 0
    }
}
