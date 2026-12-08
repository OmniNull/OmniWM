// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation

enum ShellPluginDiscovery {
    static let pluginsFolderName = "plugins"
    static let bundleRelativeSubpath = "Contents/Resources/OmniShell"

    struct Layer: Equatable, Sendable {
        let name: String
        let directory: URL
    }

    static func discover(
        shellDirectory: URL,
        applicationDirectories: [URL] = defaultApplicationDirectories,
        runningBundleURLs: [URL] = currentRunningBundleURLs()
    ) -> [Layer] {
        var seenDirectories: Set<String> = []
        var layers: [Layer] = []

        func append(name: String, directory: URL) {
            let standardized = directory.standardizedFileURL
            let widgets = standardized.appendingPathComponent("widgets", isDirectory: true)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: widgets.path, isDirectory: &isDir), isDir.boolValue,
                  seenDirectories.insert(standardized.path).inserted
            else { return }
            layers.append(Layer(name: name, directory: standardized))
        }

        let pluginsRoot = shellDirectory.deletingLastPathComponent()
            .appendingPathComponent(pluginsFolderName, isDirectory: true)
        for folder in subdirectories(in: pluginsRoot) {
            append(name: folder.lastPathComponent, directory: folder)
        }

        var appCandidates = runningBundleURLs
        for appsRoot in applicationDirectories {
            appCandidates.append(contentsOf: subdirectories(in: appsRoot).filter { $0.pathExtension == "app" })
        }
        for bundleURL in appCandidates {
            let shellRoot = bundleURL.appendingPathComponent(bundleRelativeSubpath, isDirectory: true)
            let title = bundleDisplayName(at: bundleURL)
            append(name: title, directory: shellRoot)
        }

        return layers.sorted { ($0.name.lowercased(), $0.directory.path) < ($1.name.lowercased(), $1.directory.path) }
    }

    static func pluginRoot(containing sourceURL: URL, in layers: [Layer]) -> URL? {
        let path = sourceURL.standardizedFileURL.path
        return layers.first { layer in
            let prefix = layer.directory.standardizedFileURL.path + "/"
            return path.hasPrefix(prefix)
        }?.directory
    }

    private static var defaultApplicationDirectories: [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    private static func currentRunningBundleURLs() -> [URL] {
        NSWorkspace.shared.runningApplications.compactMap(\.bundleURL)
    }

    private static func subdirectories(in parent: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    private static func bundleDisplayName(at bundleURL: URL) -> String {
        if let bundle = Bundle(url: bundleURL) {
            if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                return display
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
                return name
            }
        }
        return bundleURL.deletingPathExtension().lastPathComponent
    }
}
