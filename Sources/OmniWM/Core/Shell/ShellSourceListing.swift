// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellSourceListing {
    struct File {
        let url: URL
        let name: String
        let fingerprint: SettingsFileAccess.Fingerprint?

        init(url: URL, name: String) {
            self.url = url
            self.name = name
            fingerprint = SettingsFileAccess.currentFingerprint(at: url)
        }

        var isMetadata: Bool {
            let components = name.split(separator: "/")
            let path = components.first == "widgets" && components.count > 2 ? components.dropFirst(2) : components[...]
            guard path.count == 1, let name = path.first else { return false }
            return name == ShellComponentCatalog.manifestName || name == ShellRootSettings.fileName ||
                name == ShellStyleManifest.fileName
        }
    }

    struct Folder {
        private(set) var files: [File] = []
        private(set) var directories: [URL] = []

        init(at folder: URL) {
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
            let prefixLength = resolved.path.count + 1
            guard let entries = FileManager.default.enumerator(
                at: resolved,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for case let entry as URL in entries {
                let isSource = entry.pathExtension == "luau"
                let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                guard isSource || isDirectory else { continue }
                let name = String(entry.standardizedFileURL.path.dropFirst(prefixLength))
                if isSource {
                    files.append(File(url: folder.appendingPathComponent(name, isDirectory: false), name: name))
                }
                if isDirectory { directories.append(folder.appendingPathComponent(name, isDirectory: true)) }
            }
        }
    }

    private(set) var paths: [URL] = []
    private var folders: [URL: Folder] = [:]
    private var fonts: [URL: [File]] = [:]
    private var sources: [URL: String] = [:]

    mutating func folder(_ url: URL) -> Folder {
        if let folder = folders[url] { return folder }
        let folder = Folder(at: url)
        folders[url] = folder
        paths.append(url)
        paths += folder.files.lazy.map(\.url)
        paths += folder.directories
        return folder
    }

    mutating func file(at url: URL) -> File {
        paths.append(url)
        return File(url: url, name: url.lastPathComponent)
    }

    mutating func fonts(in folder: URL) -> [File] {
        if let files = fonts[folder] { return files }
        let files = ShellFontLibrary.files(in: folder).map { File(url: $0, name: $0.lastPathComponent) }
        fonts[folder] = files
        return files
    }

    mutating func source(at url: URL) throws -> String {
        if let source = sources[url] { return source }
        let source = try ShellWidgetSourceLoader.read(url)
        sources[url] = source
        return source
    }
}
