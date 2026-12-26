// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellSourceScan: Sendable {
    struct Request: Sendable {
        let shellDirectory: URL
        let config: ShellConfig
        let configuration: Configuration?
        let configVersions: SettingsFileVersions?
        let reloadsConfiguration: Bool
        let trips: [String: ShellWidgetHost.Trip]
        let loaded: [String: Loaded]
        let placesBarComponents: Bool
    }

    struct Configuration: Sendable {
        let config: ShellConfig?
        let problems: [String]
        let versions: SettingsFileVersions?
        var unreadHelpers: Set<URL> = []

        init(_ loaded: ShellConfigurationInputs.Prepared) {
            config = loaded.config
            problems = loaded.problems
            versions = loaded.versions
        }

        init(shellDirectory: URL) {
            var problems: [String] = []
            var inputs = ShellConfig.SourceFiles(versions: [:])
            config = ShellConfig.load(shellDirectory, problems: &problems, inputs: &inputs)
            self.problems = problems
            versions = inputs.versions
            if config == nil { unreadHelpers = inputs.helpers }
        }
    }

    struct Loaded: Sendable {
        let sourceURL: URL
        let fingerprint: [String: SettingsFileAccess.Fingerprint]
    }

    struct Package: Sendable {
        let sourceURL: URL
        let fingerprint: [String: SettingsFileAccess.Fingerprint]
        let source: Result<ShellWidgetSource, any Error>?
    }

    let config: ShellConfig
    let configuration: Configuration?
    private(set) var packages: [String: Package] = [:]
    private(set) var ownWidgets: Set<String> = []
    private(set) var missingWidgets: [String] = []
    private(set) var retriedTrips: [String] = []
    private(set) var watchedPaths: [URL] = []

    init(_ request: Request) {
        var listing = ShellSourceListing()
        configuration = request.configuration
            ?? (request.reloadsConfiguration && request.configVersions?.isCurrent != true
                ? Configuration(shellDirectory: request.shellDirectory) : nil)
        config = configuration?.config ?? request.config
        let changedRoots = config.island == request.config.island
            ? [] : [config.island?.root, request.config.island?.root]
        for (name, source) in discover(request, sharing: &listing).sorted(by: { $0.key < $1.key }) {
            let fingerprint = fingerprint(of: source, in: request.shellDirectory, sharing: &listing)
            let input = config.sourceInput(
                of: source, name: name, settings: config.widgetSettings[name], in: request.shellDirectory
            )
            let loaded = changedRoots.contains(name) ? nil : request.loaded[name]
            let changed = loaded?.sourceURL != source || loaded?.fingerprint != fingerprint
            packages[name] = Package(
                sourceURL: source, fingerprint: fingerprint,
                source: changed && (request.placesBarComponents || !input.isBarComponent)
                    ? Result { try ShellWidgetSourceLoader.build(input, sharing: &listing) } : nil
            )
        }
        watchedPaths += Self.configurationPaths(config) + listing.paths
    }

    private mutating func discover(
        _ request: Request, sharing listing: inout ShellSourceListing
    ) -> [String: URL] {
        var sources: [String: URL] = [:]
        for layer in config.directories {
            for folder in ShellConfig.widgetFolders(in: layer) {
                watchedPaths.append(folder)
                let source = folder.appendingPathComponent("init.luau")
                if layer == request.shellDirectory, FileManager.default.fileExists(atPath: source.path) {
                    sources[folder.lastPathComponent] = source
                    ownWidgets.insert(folder.lastPathComponent)
                }
            }
        }
        for name in config.widgetReferences where sources[name] == nil {
            sources[name] = config.resolvedWidget(name)
            if sources[name] == nil, !missingWidgets.contains(name) { missingWidgets.append(name) }
        }
        for (name, trip) in request.trips {
            guard sources[name] == trip.source,
                  fingerprint(of: trip.source, in: request.shellDirectory, sharing: &listing) == trip.fingerprint
            else {
                retriedTrips.append(name)
                continue
            }
            if let builtIn = config.builtInWidget(name, replacing: trip.source) { sources[name] = builtIn }
        }
        return sources
    }

    private func fingerprint(
        of source: URL, in shellDirectory: URL, sharing listing: inout ShellSourceListing
    ) -> [String: SettingsFileAccess.Fingerprint] {
        ShellWidgetSourceLoader.fingerprint(
            config.sourceInput(
                of: source, name: source.deletingLastPathComponent().lastPathComponent, in: shellDirectory
            ),
            sharing: &listing
        )
    }

    private static func configurationPaths(_ config: ShellConfig) -> [URL] {
        config.directories.flatMap { directory -> [URL] in
            let themes = directory.appendingPathComponent("themes", isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(
                at: themes,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            return [
                directory,
                directory.appendingPathComponent("shell.luau"),
                directory.appendingPathComponent("widgets", isDirectory: true),
                directory.appendingPathComponent("shaders", isDirectory: true),
                directory.appendingPathComponent("fonts", isDirectory: true),
                themes
            ] + files.filter { $0.pathExtension == "luau" }
        }
    }
}

extension ShellConfig {
    func sourceInput(
        of sourceURL: URL, name: String, settings: [UInt8]? = nil, in shellDirectory: URL
    ) -> ShellWidgetSourceLoader.Input {
        ShellWidgetSourceLoader.Input(
            name: name, shellDirectory: shellDirectory, sourceURL: sourceURL,
            directories: directories, profile: profile,
            components: sourceURL.deletingLastPathComponent().lastPathComponent == island?.root
                ? island?.components : nil,
            settings: settings
        )
    }
}
