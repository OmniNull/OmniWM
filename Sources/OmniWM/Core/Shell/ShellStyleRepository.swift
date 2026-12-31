// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellStyleFile: Equatable, Sendable {
    let path: String
    let data: Data
    let executable: Bool
}

struct ShellStylePayload: Equatable, Sendable {
    let name: String
    let source: String
    let files: [ShellStyleFile]
    let origin: ShellStyleInstaller.Origin?

    init(name: String, source: String, files: [ShellStyleFile], origin: ShellStyleInstaller.Origin? = nil) {
        self.name = name
        self.source = source
        self.files = files
        self.origin = origin
    }
}

struct ShellStyleListing: Equatable, Sendable, Identifiable {
    let name: String
    let manifest: ShellStyleManifest
    let revision: String?
    let previews: [URL]
    let pictures: URL
    var programs: [String]?

    init(
        name: String, manifest: ShellStyleManifest, folder: URL, revision: String? = nil, programs: [String]? = nil
    ) throws {
        guard manifest.name == name else {
            throw ShellStyleInstaller.Failure("\(name): the manifest name must match its folder")
        }
        self.name = name
        self.manifest = manifest
        self.revision = revision
        self.programs = programs
        pictures = folder.appending(path: ShellStyleRepository.previewsFolder)
        previews = manifest.previews.map { folder.appending(path: "\(ShellStyleRepository.previewsFolder)/\($0)") }
    }

    func blockPicture(dark: Bool) -> URL {
        pictures.appending(path: dark ? "block-dark.heic" : "block-light.heic")
    }

    var id: String {
        name
    }
}

struct ShellStyleRepository: Equatable, ShellStyleSource {
    static let previewsFolder = "previews"
    static let current = checkout()

    let folder: URL

    var source: String {
        "checkout:" + folder.path
    }

    static func checkout(executable: URL? = Bundle.main.executableURL) -> Self? {
        guard let executable, executable.standardizedFileURL.path.contains("/.build/") else { return nil }
        var directory = executable.standardizedFileURL.deletingLastPathComponent()
        while directory.pathComponents.count > 1 {
            let styles = directory.appendingPathComponent("styles", isDirectory: true)
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path),
               FileManager.default.fileExists(atPath: styles.path)
            {
                return Self(folder: styles)
            }
            directory.deleteLastPathComponent()
        }
        return nil
    }

    func styles() throws -> [ShellStyleListing] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        .map { style in
            guard let manifest = try ShellStyleManifest.load(in: style) else {
                throw ShellStyleInstaller.Failure("\(style.lastPathComponent) has no \(ShellStyleManifest.fileName)")
            }
            return try ShellStyleListing(
                name: style.lastPathComponent, manifest: manifest, folder: style,
                programs: try? programs(of: style.lastPathComponent)
            )
        }
    }

    func payload(for listing: ShellStyleListing) throws -> ShellStylePayload {
        ShellStylePayload(name: listing.name, source: source, files: try files(of: listing.name))
    }

    func files(of name: String) throws -> [ShellStyleFile] {
        var files: [ShellStyleFile] = []
        try walk(name) { path, url, executable in
            try files.append(ShellStyleFile(path: path, data: Data(contentsOf: url), executable: executable))
        }
        return files.sorted { $0.path < $1.path }
    }

    func programs(of name: String) throws -> [String] {
        var programs: [String] = []
        try walk(name) { path, _, executable in
            if executable { programs.append(path) }
        }
        return programs.sorted()
    }

    private func walk(_ name: String, _ visit: (String, URL, Bool) throws -> Void) throws {
        let root = folder.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        var unreadable: (any Error)?
        guard let entries = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [], options: [.skipsHiddenFiles],
            errorHandler: { _, error in
                unreadable = error
                return false
            }
        ) else { throw ShellStyleInstaller.Failure("\(name) cannot be read") }
        for case let url as URL in entries {
            let path = String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                throw ShellStyleInstaller.Failure("\(name)/\(path) cannot be read")
            }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                if path == Self.previewsFolder { entries.skipDescendants() }
            case S_IFREG:
                guard info.st_mode & (S_ISUID | S_ISGID) == 0 else {
                    throw ShellStyleInstaller.Failure("\(name)/\(path) is setuid or setgid")
                }
                try visit(path, url, info.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH) != 0)
            default:
                throw ShellStyleInstaller.Failure("\(name)/\(path) is not a regular file")
            }
        }
        if let unreadable {
            throw ShellStyleInstaller.Failure("\(name) cannot be read: \(unreadable.localizedDescription)")
        }
    }
}
