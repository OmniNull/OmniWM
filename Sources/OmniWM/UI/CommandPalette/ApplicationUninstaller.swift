// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Darwin
import Foundation

@MainActor
struct ApplicationUninstaller {
    @MainActor
    struct Environment {
        let applicationDirectories: [URL]
        let library: URL
        let isRunning: (URL, String) -> Bool
        let trash: (URL) throws -> Void

        static var live: Self {
            let manager = FileManager.default
            return Self(
                applicationDirectories: [
                    URL(fileURLWithPath: "/Applications"),
                    manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
                ],
                library: manager.homeDirectoryForCurrentUser.appendingPathComponent("Library"),
                isRunning: { url, identifier in
                    NSWorkspace.shared.runningApplications.contains {
                        $0.bundleIdentifier == identifier || $0.bundleURL?.standardizedFileURL.path == url.path
                    }
                },
                trash: { url in _ = try manager.trashItem(at: url, resultingItemURL: nil) }
            )
        }
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let mode: mode_t
        let changeSeconds: Int
        let changeNanoseconds: Int
    }

    private struct Snapshot: Equatable {
        let url: URL
        let ancestors: [Identity]
        let identity: Identity
    }

    private struct Application {
        let snapshot: Snapshot
        let plist: Snapshot
        let plistData: Data
        let identifier: String
    }

    enum Failure: LocalizedError {
        case ineligible
        case changed
        case invalidSelection
        case trashApplication(String)
        case trashRelated(String, String)

        var errorDescription: String? {
            switch self {
            case .ineligible: "This application cannot be uninstalled. It may be running or protected, or its bundle may be invalid."
            case .changed: "The application or selected files changed. Nothing further was moved to Trash."
            case .invalidSelection: "The selected files were not offered for removal. Nothing was moved to Trash."
            case let .trashApplication(reason): "Could not move the application to Trash: \(reason)"
            case let .trashRelated(path, reason): "The application was moved to Trash, but could not move \(path): \(reason)"
            }
        }
    }

    static func isEligible(_ item: LauncherApplicationResult) -> Bool {
        application(item, environment: .live) != nil
    }

    static func uninstall(_ item: LauncherApplicationResult, confirm: @MainActor (URL, [URL]) -> Set<URL>?) throws {
        try uninstall(item, environment: .live, confirm: confirm)
    }

    static func isEligible(_ item: LauncherApplicationResult, environment: Environment) -> Bool {
        application(item, environment: environment) != nil
    }

    static func uninstall(
        _ item: LauncherApplicationResult,
        environment: Environment,
        confirm: @MainActor (URL, [URL]) -> Set<URL>?
    ) throws {
        guard let app = application(item, environment: environment) else { throw Failure.ineligible }
        let related = relatedItems(identifier: app.identifier, library: environment.library)
        guard let selection = confirm(app.snapshot.url, related.map(\.url)) else { return }
        let selected = related.filter { selection.contains($0.url) }
        guard selected.count == selection.count else { throw Failure.invalidSelection }
        guard let current = application(item, environment: environment),
              current.snapshot == app.snapshot, current.plist == app.plist, current.plistData == app.plistData,
              selected.allSatisfy({ snapshot($0.url) == $0 }) else { throw Failure.changed }
        do {
            try environment.trash(app.snapshot.url)
        } catch {
            throw Failure.trashApplication(error.localizedDescription)
        }
        for entry in selected {
            guard snapshot(entry.url) == entry else {
                throw Failure.trashRelated(entry.url.path, "The item changed after confirmation.")
            }
            do {
                try environment.trash(entry.url)
            } catch {
                throw Failure.trashRelated(entry.url.path, error.localizedDescription)
            }
        }
    }

    private static func application(_ item: LauncherApplicationResult, environment: Environment) -> Application? {
        let url = item.bundleURL
        guard url.isFileURL, url.path == url.standardized.path, url.pathExtension.lowercased() == "app",
              environment.applicationDirectories.contains(where: { url.deletingLastPathComponent().path == $0.path }),
              let identifier = item.bundleIdentifier, validIdentifier(identifier),
              identifier != Bundle.main.bundleIdentifier, url.path != Bundle.main.bundleURL.standardizedFileURL.path,
              let app = snapshot(url), isDirectory(app.identity),
              let plist = snapshot(url.appendingPathComponent("Contents/Info.plist")), isRegular(plist.identity),
              let data = try? Data(contentsOf: plist.url),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let values = object as? [String: Any],
              values["CFBundleIdentifier"] as? String == identifier,
              values["CFBundlePackageType"] as? String == "APPL",
              !environment.isRunning(url, identifier) else { return nil }
        return Application(snapshot: app, plist: plist, plistData: data, identifier: identifier)
    }

    private static func validIdentifier(_ identifier: String) -> Bool {
        let lower = identifier.lowercased()
        guard lower != "com.apple", !lower.hasPrefix("com.apple."), lower != "com.barut.omniwm",
              !lower.hasPrefix("com.barut.omniwm.") else { return false }
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return parts.count > 1 && parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }

    private static func relatedItems(identifier: String, library: URL) -> [Snapshot] {
        let paths = [
            "Preferences/\(identifier).plist", "Caches/\(identifier)",
            "Application Support/\(identifier)", "Saved Application State/\(identifier).savedState",
            "WebKit/\(identifier)", "HTTPStorages/\(identifier)", "Containers/\(identifier)"
        ]
        return paths.compactMap { path in
            let directory = !path.hasPrefix("Preferences/")
            guard let entry = snapshot(library.appendingPathComponent(path, isDirectory: directory)),
                  directory ? isDirectory(entry.identity) : isRegular(entry.identity) else { return nil }
            return entry
        }
    }

    private static func snapshot(_ url: URL) -> Snapshot? {
        guard url.isFileURL, url.path == url.standardized.path else { return nil }
        let components = url.pathComponents
        var path = ""
        var identities: [Identity] = []
        for (index, component) in components.enumerated().dropFirst() {
            path += "/" + component
            var info = stat()
            guard lstat(path, &info) == 0, (info.st_mode & S_IFMT) != S_IFLNK else { return nil }
            // Unrelated changes in a parent folder must not invalidate the user's selection.
            let leaf = index == components.count - 1
            identities.append(Identity(
                device: info.st_dev, inode: info.st_ino, mode: info.st_mode,
                changeSeconds: leaf ? info.st_ctimespec.tv_sec : 0,
                changeNanoseconds: leaf ? info.st_ctimespec.tv_nsec : 0
            ))
        }
        guard let leaf = identities.popLast() else { return nil }
        return Snapshot(url: url, ancestors: identities, identity: leaf)
    }

    private static func isDirectory(_ identity: Identity) -> Bool {
        identity.mode & S_IFMT == S_IFDIR
    }

    private static func isRegular(_ identity: Identity) -> Bool {
        identity.mode & S_IFMT == S_IFREG
    }
}
