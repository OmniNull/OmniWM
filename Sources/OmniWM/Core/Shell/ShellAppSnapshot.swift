// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

struct ShellAppSnapshot: ~Copyable {
    static let folderName = ".omniwm-app-snapshots"

    let folder: URL

    init(of home: URL, apps: URL) throws {
        let root = Self.root(apps: apps)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = home.resolvingSymlinksInPath().standardizedFileURL
        if clonefile(source.path, folder.path, UInt32(CLONE_NOFOLLOW)) != 0 {
            try FileManager.default.copyItem(at: source, to: folder)
        }
        do {
            try Self.rejectLinks(in: folder, app: home.lastPathComponent)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        self.folder = folder
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    static func root(apps: URL) -> URL {
        apps.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent()
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func removeAll(apps: URL) {
        try? FileManager.default.removeItem(at: root(apps: apps))
    }

    private static func rejectLinks(in folder: URL, app: String) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey]
        guard let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else {
            throw ShellStyleInstaller.Failure("\(app) can't be prepared")
        }
        for case let url as URL in entries where try url.resourceValues(forKeys: keys).isSymbolicLink == true {
            throw ShellStyleInstaller.Failure("\(app) contains a link, \(url.lastPathComponent), so it can't open")
        }
    }
}
