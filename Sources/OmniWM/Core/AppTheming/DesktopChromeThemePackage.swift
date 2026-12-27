// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

struct DesktopChromeThemePackage: Sendable {
    enum Failure: LocalizedError {
        case changed

        var errorDescription: String? {
            String(localized: "The generated Chrome theme package changed before it could be imported.")
        }
    }

    private struct DirectoryIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
                  info.st_uid == geteuid(), (info.st_mode & 0o077) == 0,
                  AppThemeOutputPolicy.resolve(url).path == url.path
            else { throw Failure.changed }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private static let manifestName = "manifest.json"
    private static let cacheName = "Cached Theme.pak"

    let directory: URL

    var cache: URL {
        directory.appendingPathComponent(Self.cacheName)
    }

    private let manifest: Data
    private let identity: DirectoryIdentity

    init(scheme: AppThemePalette.Scheme, store: URL) throws {
        let bytes = try DesktopChromeTheme.manifest(for: scheme)
        let root = AppThemeOutputPolicy.resolve(store).appendingPathComponent("chrome-packages", isDirectory: true)
        let files = FileManager.default
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: permissions)
        _ = try DirectoryIdentity(root)

        // Chrome retains the directory for the installed theme, including across launches.
        let folder = root.appendingPathComponent(AppThemeFileWriter.digest(bytes), isDirectory: true)
        if mkdir(folder.path, 0o700) != 0, errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        directory = folder
        manifest = bytes
        identity = try DirectoryIdentity(folder)

        let manifestURL = folder.appendingPathComponent(Self.manifestName)
        if try AppThemeFileWriter.read(manifestURL, followsLinks: false) == nil {
            guard try files.contentsOfDirectory(atPath: folder.path).isEmpty else { throw Failure.changed }
            try AppThemeFileWriter.writeAtomically(
                bytes, to: manifestURL, mode: 0o400, replacing: .init(expected: nil, display: Self.manifestName)
            )
        }
        try verify()
    }

    func verify() throws {
        guard try DirectoryIdentity(directory) == identity else { throw Failure.changed }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        guard names.contains(Self.manifestName),
              names.allSatisfy({ $0 == Self.manifestName || $0 == Self.cacheName }),
              try AppThemeFileWriter.read(directory.appendingPathComponent(Self.manifestName), followsLinks: false)
              == manifest
        else { throw Failure.changed }
        if names.contains(Self.cacheName) {
            var info = stat()
            guard lstat(cache.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.changed }
        }
        guard try DirectoryIdentity(directory) == identity else { throw Failure.changed }
    }
}
