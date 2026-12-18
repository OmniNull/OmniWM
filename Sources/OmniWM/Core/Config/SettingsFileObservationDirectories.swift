// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum SettingsFileObservationDirectories {
    struct LinkEntry: Hashable, Sendable {
        let url: URL
        let target: String?

        var isCurrent: Bool {
            if let target {
                return (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == target
            }
            var status = stat()
            return Darwin.lstat(url.path, &status) != 0 && errno == ENOENT
        }
    }

    static func paths(for fileURL: URL) -> Set<URL> {
        var walk = DirectoryWalk()
        return walk.directories(for: fileURL, linksOnly: false)
    }

    static func linkParents(for fileURLs: some Sequence<URL>) -> Set<URL> {
        Set(linkEntries(for: fileURLs).keys)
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
    private enum Entry {
        case missing
        case directory(URL)
        case link(target: String?)
        case other
    }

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

            switch entry(named: component, in: directory) {
            case .missing:
                return directories
            case let .link(target):
                guard followedLinks < MAXSYMLINKS, let target else { return directories }
                followedLinks += 1
                if target.hasPrefix("/") {
                    directory = URL(fileURLWithPath: "/", isDirectory: true)
                }
                components.append(contentsOf: (target as NSString).pathComponents.reversed())
            case let .directory(url):
                directory = url
                if !linksOnly { directories.insert(directory) }
            case .other:
                return directories
            }
        }

        return directories
    }

    private mutating func entry(named component: String, in directory: URL) -> Entry {
        let key = EntryKey(directory: directory, component: component)
        if let entry = entries[key] { return entry }
        let url = directory.appendingPathComponent(component, isDirectory: false)
        var status = stat()
        let result = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.lstat($0, &status) } ?? -1
        }
        let entry: Entry = switch result == 0 ? status.st_mode & S_IFMT : nil {
        case nil:
            .missing
        case S_IFDIR:
            .directory(directory.appendingPathComponent(component, isDirectory: true))
        case S_IFLNK:
            .link(target: try? FileManager.default.destinationOfSymbolicLink(atPath: url.path))
        default:
            .other
        }
        entries[key] = entry
        switch entry {
        case .missing:
            linkEntries[directory, default: []].insert(.init(url: url, target: nil))
        case let .link(target?):
            linkEntries[directory, default: []].insert(.init(url: url, target: target))
        default:
            break
        }
        return entry
    }
}
