// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

enum SettingsFileObservationDirectories {
    static func paths(for fileURL: URL) -> Set<URL> {
        var walk = DirectoryWalk()
        return walk.directories(for: fileURL, linksOnly: false)
    }

    static func linkParents(for fileURLs: some Sequence<URL>) -> Set<URL> {
        var walk = DirectoryWalk()
        var parents: Set<URL> = []
        for fileURL in fileURLs {
            parents.formUnion(walk.directories(for: fileURL, linksOnly: true))
        }
        return parents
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
                if linksOnly { directories.insert(directory) }
                return directories
            case let .link(target):
                guard followedLinks < MAXSYMLINKS, let target else { return directories }
                if linksOnly { directories.insert(directory) }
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
        return entry
    }
}
