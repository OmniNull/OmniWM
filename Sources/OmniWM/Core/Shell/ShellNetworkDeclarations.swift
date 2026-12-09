// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

enum ShellNetworkDeclarations {
    struct Package {
        let target: URL
        let contents: URL
        let isWidget: Bool

        var isStaged: Bool {
            target != contents
        }

        private var installedPath: URL {
            target.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                .appendingPathComponent(target.lastPathComponent, isDirectory: true)
        }

        private var physicalPath: String {
            isStaged ? contents.resolvingSymlinksInPath().standardizedFileURL.path : installedPath.path
        }

        func contains(_ source: URL) -> Bool {
            let resolved = source.resolvingSymlinksInPath().standardizedFileURL
            if resolved.path.hasPrefix(physicalPath + "/") { return true }
            guard !isStaged else { return false }
            let folder = resolved.deletingLastPathComponent()
            let owner = isWidget ? folder : folder.deletingLastPathComponent().deletingLastPathComponent()
            return ShellStyleInstaller.isSameItem(owner, target)
        }

        func installedURL(for source: URL) -> URL {
            let path = source.resolvingSymlinksInPath().standardizedFileURL.path
            return installedPath.appendingPathComponent(String(path.dropFirst(physicalPath.count + 1)))
        }

        func widgetFolder(_ folder: URL) -> URL {
            guard isWidget, isStaged else { return folder }
            return matchesTarget(folder) ? contents : folder
        }

        func matchesTarget(_ folder: URL) -> Bool {
            let destination = target.standardizedFileURL
            let candidate = folder.standardizedFileURL
            if candidate.path == destination.path || ShellStyleInstaller
                .isSameItem(candidate, destination) { return true }
            let parent = destination.deletingLastPathComponent()
            guard isStaged, candidate.deletingLastPathComponent().path == parent.path,
                  candidate.lastPathComponent.caseInsensitiveCompare(destination.lastPathComponent) == .orderedSame
            else { return false }
            let volume = try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            return volume?.volumeSupportsCaseSensitiveNames == false
        }

        func names() throws -> [String] {
            if isWidget { return [target.lastPathComponent] }
            let directory = contents.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            do {
                return try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
                ).map(\.lastPathComponent).filter(ShellComponentCatalog.validName).sorted()
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return []
            }
        }
    }

    struct PackageHosts {
        let hosts: ShellNetworkHostDelta.Hosts
        let sessions: Set<ShellNetworkSubject>
    }

    static func load(in shell: URL, configuration: ShellConfig) throws -> [ShellNetworkDeclaration] {
        var projection = try Projection(shell: shell)
        let names = Set(configuration.directories.flatMap(ShellConfig.widgetFolders).map(\.lastPathComponent))
        try projection.collect(names.sorted(), in: configuration)
        try projection.identities.validate()
        return projection.declarations.values.filter { !$0.declaredHosts.isEmpty || !$0.overrideHosts.isEmpty }
            .sorted { ShellNetworkHostDelta.ordered($0.principal, $1.principal) }
    }

    static func hosts(for package: Package, in shell: URL) throws -> PackageHosts {
        var projection = try Projection(shell: shell, package: package)
        let names = try package.names()
        for profile in try profiles(for: package, in: shell) {
            let configuration = try config(profile, in: shell, package: package)
            try projection.collect(names, in: configuration)
        }
        try projection.identities.validate()
        return PackageHosts(
            hosts: projection.declarations.mapValues { $0.declaredHosts.union($0.overrideHosts) },
            sessions: projection.sessions
        )
    }

    static func appHosts(target: URL, contents: URL) throws -> PackageHosts {
        let id = target.lastPathComponent
        let receipt = try ShellStyleInstaller.receipt(in: contents)
        let app = try ShellComponentCatalog.load(id, folder: contents, sourceFile: ShellAppDefinition.sourceFile)
        let owned = contents.resolvingSymlinksInPath().standardizedFileURL.path
        let dependencies = try ShellComponentCatalog.resolve(
            app.uses.map { ShellComponentInstance(id: $0, widget: $0) },
            directories: [contents] + [ShellDefaults.bundled].compactMap(\.self)
        ).descriptors.filter { $0.folder.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(owned + "/") }
        var hosts: ShellNetworkHostDelta.Hosts = [:]
        for descriptor in [app] + dependencies {
            let folder = descriptor.folder.resolvingSymlinksInPath().standardizedFileURL.path
            let installed = folder == owned
                ? target : target.appendingPathComponent(String(folder.dropFirst(owned.count + 1)), isDirectory: true)
            let principal = ShellWidgetPrincipal(role: .component, name: descriptor.widget, folder: installed)
            let consent = ShellConsentIdentity(principal: principal, receipt: receipt)
            guard consent.stable else { continue }
            hosts[consent.principal, default: []]
                .formUnion(ShellHTTPPolicy.declaredHosts(descriptor.capabilities.network))
        }
        return PackageHosts(hosts: hosts, sessions: [])
    }

    private static func profiles(for package: Package, in shell: URL) throws -> [String] {
        var profiles = Set(ShellProfiles.names(in: shell))
        if let selected = try ShellProfiles.selected(in: shell) { profiles.insert(selected) }
        if !package.isWidget { profiles.insert(package.target.lastPathComponent) }
        return profiles.filter { name in
            if package.isWidget {
                return name == ShellDefaults.profile || ShellProfiles.problem(selecting: name, in: shell) == nil
            }
            guard ShellProfiles.isStyleName(name) else { return false }
            let directory = shell.appendingPathComponent(name, isDirectory: true)
            return package.matchesTarget(directory)
        }.sorted()
    }

    private static func config(_ profile: String, in shell: URL, package: Package) throws -> ShellConfig {
        var inputs = ShellConfig.SourceFiles()
        var problems: [String] = []
        let stage = package.isStaged && !package.isWidget ? package.contents : nil
        guard let config = ShellConfig.load(
            shell, profile: profile, stagedStyle: stage, problems: &problems, inputs: &inputs
        ), config.profile == profile
        else { throw ShellBarLayout.Unreadable(problem: problems.last ?? profile) }
        return config
    }
}

extension ShellNetworkDeclarations {
    private struct Projection {
        let shell: URL
        let package: Package?
        let stagedReceipt: ShellStyleInstaller.Receipt?
        var identities: ShellConsentIdentity.Preparation
        var declarations: [ShellWidgetPrincipal: ShellNetworkDeclaration] = [:]
        var sessions: Set<ShellNetworkSubject> = []

        init(shell: URL, package: Package? = nil) throws {
            self.shell = shell.resolvingSymlinksInPath().standardizedFileURL
            self.package = package
            stagedReceipt = if let package, package.isStaged {
                try ShellStyleInstaller.receipt(in: package.contents)
            } else { nil }
            identities = ShellConsentIdentity.Preparation(shellDirectory: shell)
        }

        mutating func collect(_ names: [String], in configuration: ShellConfig) throws {
            let configured = configuration.widgetReferences + (configuration.island?.components ?? [])
                .filter(\.enabled).map(\.widget)
            for name in Set(names).union(configured).sorted() where ShellComponentCatalog.validName(name) {
                try root(name, in: configuration)
                if package == nil {
                    try? component(name, in: configuration)
                } else {
                    try component(name, in: configuration)
                }
            }
        }

        private func folder(
            for name: String, containing file: String, in configuration: ShellConfig
        ) -> URL? {
            configuration.directories.lazy.map { layer in
                let folder = layer.appendingPathComponent("widgets/\(name)", isDirectory: true)
                return package?.widgetFolder(folder) ?? folder
            }.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent(file).path) }
        }

        private mutating func root(_ name: String, in configuration: ShellConfig) throws {
            let entry = "init.luau"
            guard let folder = folder(for: name, containing: entry, in: configuration),
                  FileManager.default.fileExists(atPath: folder.appendingPathComponent(ShellRootSettings.fileName).path)
            else { return }
            let source = folder.appendingPathComponent(entry)
            guard package?.contains(source) != false else { return }
            let settings = try ShellRootSettings.load(name, folder: folder)
            let role: ShellWidgetPrincipal.Role = name == configuration.island?.root ? .root : .bar
            guard let principal = try principal(of: source, name: name, role: role) else { return }
            record(ShellNetworkDeclaration(
                principal: principal, title: ShellBarLayout.title(of: name), purpose: settings.purpose,
                declaredHosts: ShellHTTPPolicy.declaredHosts(settings.network), overrideHosts: []
            ))
        }

        private mutating func component(_ name: String, in configuration: ShellConfig) throws {
            guard let folder = folder(for: name, containing: ShellComponentCatalog.manifestName, in: configuration)
            else { return }
            let source = folder.appendingPathComponent(ShellComponentCatalog.sourceName)
            guard package?.contains(source) != false else { return }
            let descriptor = try ShellComponentCatalog.load(name, folder: folder)
            guard let principal = try principal(of: source, name: name, role: .component) else { return }
            let declared = ShellHTTPPolicy.declaredHosts(descriptor.capabilities.network)
            var overrides: Set<String> = []
            for instance in configuration.island?.components ?? [] where instance.enabled && instance.widget == name {
                let instance = try descriptor.validate(instance)
                overrides.formUnion(ShellHTTPPolicy.declaredHosts(instance.capabilities?.network ?? []))
            }
            record(ShellNetworkDeclaration(
                principal: principal, title: descriptor.title, purpose: descriptor.capabilities.purpose,
                declaredHosts: declared, overrideHosts: overrides
            ))
        }

        private mutating func principal(
            of source: URL, name: String, role: ShellWidgetPrincipal.Role
        ) throws -> ShellWidgetPrincipal? {
            if let package, package.isStaged {
                let logical = package.installedURL(for: source)
                let principal = ShellWidgetPrincipal(
                    role: role, name: name, source: logical.deletingLastPathComponent().path
                )
                let receipt = logical.path.hasPrefix(shell.path + "/") ? stagedReceipt : nil
                let consent = ShellConsentIdentity(principal: principal, receipt: receipt)
                return consent.stable ? consent.principal : nil
            }
            let principal = ShellWidgetPrincipal(role: role, name: name, folder: source.deletingLastPathComponent())
            let prepared = try identities.identities(for: source, principal: principal)
            switch prepared.network {
            case let .saved(principal): return principal
            case .session:
                sessions.insert(prepared.network)
                return nil
            }
        }

        private mutating func record(_ declaration: ShellNetworkDeclaration) {
            let principal = declaration.principal
            guard let previous = declarations[principal] else {
                declarations[principal] = declaration
                return
            }
            declarations[principal] = ShellNetworkDeclaration(
                principal: principal, title: previous.title, purpose: previous.purpose,
                declaredHosts: previous.declaredHosts.union(declaration.declaredHosts),
                overrideHosts: previous.overrideHosts.union(declaration.overrideHosts)
            )
        }
    }
}
