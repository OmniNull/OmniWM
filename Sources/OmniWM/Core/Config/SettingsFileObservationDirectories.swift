// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum SettingsFileObservationDirectories {
    enum LinkKind: Hashable, Sendable {
        case unavailable(Int32)
        case directory
        case link(String?)
        case other
    }

    struct LinkEntry: Hashable, Sendable {
        let url: URL
        let kind: LinkKind

        init(named component: String, in directory: URL) {
            let child = directory.appendingPathComponent(component, isDirectory: false)
            kind = Self.lookup(child)
            if case .directory = kind {
                url = directory.appendingPathComponent(component, isDirectory: true)
            } else {
                url = child
            }
        }

        private static func lookup(_ url: URL) -> LinkKind {
            url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return .unavailable(EINVAL) }
                var status = stat()
                guard Darwin.lstat(path, &status) == 0 else { return .unavailable(errno) }
                switch status.st_mode & S_IFMT {
                case S_IFDIR: return .directory
                case S_IFLNK: return .link(try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
                default: return .other
                }
            }
        }

        var isCurrent: Bool {
            Self.lookup(url) == kind
        }
    }

    static func paths(for fileURL: URL) -> Set<URL> {
        var walk = DirectoryWalk()
        return walk.directories(for: fileURL, linksOnly: false)
    }

    static func linkParents(for fileURLs: some Sequence<URL>) -> Set<URL> {
        Set(linkEntries(for: fileURLs).compactMap { parent, entries in
            entries.contains { $0.kind != .other } ? parent : nil
        })
    }

    static func linkEntries(for fileURLs: some Sequence<URL>) -> [URL: Set<LinkEntry>] {
        var walk = DirectoryWalk()
        for fileURL in fileURLs {
            _ = walk.directories(for: fileURL, linksOnly: true)
        }
        return walk.linkEntries
    }
}

private struct DirectoryWalk {
    private typealias Entry = SettingsFileObservationDirectories.LinkEntry

    private struct EntryKey: Hashable {
        let directory: URL
        let component: String
    }

    private var entries: [EntryKey: Entry] = [:]
    private(set) var linkEntries: [URL: Set<SettingsFileObservationDirectories.LinkEntry>] = [:]

    mutating func directories(for fileURL: URL, linksOnly: Bool) -> Set<URL> {
        var directory = URL(fileURLWithPath: "/", isDirectory: true)
        var directories: Set<URL> = linksOnly ? [] : [directory]
        var components = fileURL.pathComponents.reversed().map { $0 }
        var followedLinks = 0

        while let component = components.popLast() {
            switch component {
            case "/",
                 ".":
                continue
            case "..":
                directory.deleteLastPathComponent()
                continue
            default:
                break
            }

            let entry = entry(named: component, in: directory)
            switch entry.kind {
            case .unavailable:
                if linksOnly { linkEntries[directory, default: []].insert(entry) }
                return directories
            case let .link(target):
                if linksOnly { linkEntries[directory, default: []].insert(entry) }
                guard followedLinks < MAXSYMLINKS, let target else { return directories }
                followedLinks += 1
                if target.hasPrefix("/") {
                    directory = URL(fileURLWithPath: "/", isDirectory: true)
                }
                components.append(contentsOf: (target as NSString).pathComponents.reversed())
            case .directory:
                directory = entry.url
                if !linksOnly { directories.insert(directory) }
            case .other:
                if linksOnly, !components.isEmpty { linkEntries[directory, default: []].insert(entry) }
                return directories
            }
        }

        return directories
    }

    private mutating func entry(named component: String, in directory: URL) -> Entry {
        let key = EntryKey(directory: directory, component: component)
        if let entry = entries[key] { return entry }
        let entry = Entry(named: component, in: directory)
        entries[key] = entry
        return entry
    }
}
