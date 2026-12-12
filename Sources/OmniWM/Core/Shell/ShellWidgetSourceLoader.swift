// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

actor ShellWidgetSourceLoader {
    struct Input: Sendable {
        let name: String
        let shellDirectory: URL
        let sourceURL: URL
        let directories: [URL]
        let profile: String
        var components: [ShellComponentInstance]?
        let settings: [UInt8]?
        private let libraryDirectories: [URL]

        init(
            name: String, shellDirectory: URL, sourceURL: URL, directories: [URL], profile: String,
            components: [ShellComponentInstance]? = nil, settings: [UInt8]? = nil,
            pluginLayers: [ShellPluginDiscovery.Layer] = []
        ) {
            self.name = name
            self.sourceURL = sourceURL
            self.directories = directories + pluginLayers.map(\.directory)
            self.profile = profile
            self.components = components
            self.settings = settings
            if let bundled = ShellDefaults.bundled, sourceURL == ShellConfig.bundledWidget(name) {
                self.shellDirectory = bundled
                self.libraryDirectories = [bundled]
            } else if let pluginRoot = ShellPluginDiscovery.pluginRoot(containing: sourceURL, in: pluginLayers) {
                self.shellDirectory = pluginRoot
                self.libraryDirectories = [pluginRoot] + directories
            } else {
                self.shellDirectory = shellDirectory
                self.libraryDirectories = directories
            }
        }

        var contained: Bool {
            sourceURL.standardizedFileURL.path.hasPrefix(shellDirectory.standardizedFileURL.path + "/")
        }

        var isBarComponent: Bool {
            sourceURL.lastPathComponent == ShellComponentCatalog.sourceName
        }

        var isIslandRoot: Bool {
            components != nil && !isBarComponent
        }

        var componentInstances: [ShellComponentInstance]? {
            isBarComponent ? [ShellComponentInstance(id: name, widget: ShellSlotID.base(name))] : components
        }

        func resolveComponents() throws -> ShellComponentCatalog.Resolution? {
            guard let instances = componentInstances else { return nil }
            let base = ShellSlotID.base(name)
            let resolution = try ShellComponentCatalog.resolve(instances, directories: directories)
            guard isBarComponent else { return resolution }
            let folder = sourceURL.deletingLastPathComponent().path
            for descriptor in resolution.descriptors
                where descriptor.widget == base && descriptor.folder.path == folder && descriptor.views.contains("bar")
            {
                var instance = ShellComponentInstance(id: name, widget: base)
                if let settings {
                    guard let saved = try? ShellServiceValue.decode(settings).fields else {
                        throw ShellComponentCatalog.Failure("\(name): its saved options could not be read")
                    }
                    for (key, value) in saved where descriptor.options[key] != nil {
                        guard let option = value.componentValue else {
                            throw ShellComponentCatalog.Failure("\(name): invalid option \(key) for \(name)")
                        }
                        instance.options[key] = option
                    }
                }
                return .init(instances: [try descriptor.validate(instance)], descriptors: resolution.descriptors)
            }
            throw ShellComponentCatalog.Failure("\(name) no longer has a bar view at its selected source")
        }

        func relativePath(_ url: URL) -> String {
            String(url.standardizedFileURL.path.dropFirst(shellDirectory.standardizedFileURL.path.count + 1))
        }

        var layer: String {
            let folder = sourceURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            return folder.standardizedFileURL == shellDirectory.standardizedFileURL ? "" : relativePath(folder)
        }

        var principal: ShellWidgetPrincipal {
            ShellWidgetPrincipal(
                role: isIslandRoot ? .root : .bar,
                name: ShellSlotID.base(name),
                folder: sourceURL.deletingLastPathComponent()
            )
        }

        var libraryPaths: [URL] {
            libraryDirectories.map { $0.appendingPathComponent("lib", isDirectory: true) }
        }

        var libraries: [URL] {
            libraryPaths.filter {
                (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }
        }
    }

    struct Prepared: Sendable {
        let source: ShellWidgetSource
        let fingerprint: [String: SettingsFileAccess.Fingerprint]
    }

    static let sourceLimit = 1 << 20
    static let moduleLimit = 64
    let queue = DispatchSerialQueue(label: "com.barut.OmniWM.shell.source", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor {
        queue.asUnownedSerialExecutor()
    }

    func prepare(_ input: Input) throws -> Prepared {
        let source = try Self.build(input)
        return Prepared(source: source, fingerprint: Self.fingerprint(input, components: source.componentDescriptors))
    }

    static func build(_ input: Input) throws -> ShellWidgetSource {
        var preparation = ShellConsentIdentity.Preparation(shellDirectory: input.shellDirectory)
        let principal = input.principal
        let identities = try preparation.identities(for: input.sourceURL, principal: principal)
        let main = if input.isBarComponent {
            "function render() return ui.component{ id = \(SettingsLuauValue.quoted(input.name)), view = \"bar\" } end"
        } else {
            try read(input.sourceURL)
        }
        guard input.contained else {
            var source = ShellWidgetSource(chunk: "=\(input.name)", main: main, modules: [])
            setRootMetadata(input, principal: principal, identities: identities, on: &source)
            try preparation.validate()
            return source
        }
        let resolution = try input.resolveComponents()
        let descriptors = try bindConsent(to: resolution?.descriptors ?? [], using: &preparation)
        let files = packageFiles(input, components: descriptors)
        let limit = resolution == nil ? moduleLimit : ShellComponentCatalog.rootModuleLimit
        guard files.count <= limit else {
            throw ShellScriptFailure(
                kind: .compile,
                message: "\(input.name) has \(files.count) Luau files; the limit is \(limit)"
            )
        }
        let modules = try files
            .filter { input.isBarComponent || $0.url.standardizedFileURL != input.sourceURL.standardizedFileURL }
            .map { ShellWidgetSource.Module(path: $0.path, source: try read($0.url)) }
        var source = ShellWidgetSource(chunk: "@" + input.relativePath(input.sourceURL), main: main, modules: modules)
        setRootMetadata(input, principal: principal, identities: identities, on: &source)
        source.moduleLimit = limit
        source.components = resolution?.instances ?? []
        source.componentDescriptors = descriptors
        source.assetPackages = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.widget, $0.folder) })
        let baseName = ShellSlotID.base(input.name)
        source.assetPackages[input.name] = input.sourceURL.deletingLastPathComponent()
        source.assetPackages[baseName] = input.sourceURL.deletingLastPathComponent()
        if !input.isBarComponent {
            let settings = try? ShellRootSettings.load(baseName, folder: input.sourceURL.deletingLastPathComponent())
            source.network = settings?.network ?? []
            source.purpose = settings?.purpose
        }
        try preparation.validate()
        return source
    }

    private static func setRootMetadata(
        _ input: Input, principal: ShellWidgetPrincipal,
        identities: (consent: ShellConsentIdentity, network: ShellNetworkSubject),
        on source: inout ShellWidgetSource
    ) {
        source.isIslandRoot = input.isIslandRoot
        source.profile = input.profile
        source.principal = principal
        source.consent = identities.consent
        source.networkSubject = identities.network
        source.fontFolders = ShellFontLibrary.folders(input.directories)
    }

    private static func bindConsent(
        to descriptors: consuming [ShellComponentDescriptor], using preparation: inout ShellConsentIdentity.Preparation
    ) throws -> [ShellComponentDescriptor] {
        var descriptors = descriptors
        for index in descriptors.indices {
            descriptors[index] = try preparation.bind(descriptors[index])
        }
        return descriptors
    }

    static func packageFiles(_ input: Input, components: [ShellComponentDescriptor] = []) -> [(
        url: URL,
        path: String
    )] {
        guard input.contained else { return [(input.sourceURL, input.sourceURL.lastPathComponent)] }
        let own = entries(in: input.sourceURL.deletingLastPathComponent(), directories: false)
            .map { ($0, input.relativePath($0)) }
        let layer = input.layer
        let prefix = layer.isEmpty ? "lib/" : layer + "/lib/"
        var shared: Set<String> = []
        let library = input.libraries.flatMap { library in
            entries(in: library, directories: false, sharedLibrary: true).compactMap { file -> (URL, String)? in
                let name = String(file.standardizedFileURL.path.dropFirst(library.standardizedFileURL.path.count + 1))
                return shared.insert(name).inserted ? (file, prefix + name) : nil
            }
        }
        let componentFiles = components.flatMap { component in
            let prefix = (layer.isEmpty ? "" : layer + "/") + "widgets/" + component.widget + "/"
            return entries(in: component.folder, directories: false).map { file in
                let name = String(
                    file.standardizedFileURL.path
                        .dropFirst(component.folder.standardizedFileURL.path.count + 1)
                )
                return (file, prefix + name)
            }
        }
        var paths: Set<String> = []
        return (own + library + componentFiles).filter { paths.insert($0.1).inserted }
    }

    static func packageDirectories(_ input: Input, components: [ShellComponentDescriptor] = []) -> [URL] {
        guard input.contained else { return [] }
        return entries(in: input.sourceURL.deletingLastPathComponent(), directories: true)
            + input.libraryPaths.flatMap { [$0] + entries(in: $0, directories: true) }
            + components.flatMap { [$0.folder] + entries(in: $0.folder, directories: true) }
    }

    static func fingerprint(
        _ input: Input,
        components: [ShellComponentDescriptor] = []
    ) -> [String: SettingsFileAccess.Fingerprint] {
        var result: [String: SettingsFileAccess.Fingerprint] = [:]
        for file in packageFiles(input, components: components) {
            result[file.path] = SettingsFileAccess.currentFingerprint(at: file.url)
        }
        if input.contained {
            let url = input.sourceURL.deletingLastPathComponent().appendingPathComponent(ShellRootSettings.fileName)
            result[url.path] = SettingsFileAccess.currentFingerprint(at: url)
        }
        for url in ShellFontLibrary.folders(input.directories).flatMap(ShellFontLibrary.files(in:)) {
            result[url.path] = SettingsFileAccess.currentFingerprint(at: url)
        }
        if let instances = input.componentInstances {
            let names = Set(instances.map(\.widget) + components.map(\.widget))
            for name in names {
                for directory in input.directories {
                    let url = directory.appendingPathComponent("widgets/\(name)/\(ShellComponentCatalog.manifestName)")
                    result[url.path] = SettingsFileAccess.currentFingerprint(at: url)
                }
            }
        }
        for url in receiptFiles(input, components: components) {
            result[url.path] = SettingsFileAccess.currentFingerprint(at: url)
        }
        return result
    }

    private static func receiptFiles(_ input: Input, components: [ShellComponentDescriptor]) -> Set<URL> {
        let shell = input.shellDirectory.resolvingSymlinksInPath().standardizedFileURL
        var receipts: Set<URL> = []
        if let url = ShellConsentIdentity.receiptURL(for: input.sourceURL, in: shell) { receipts.insert(url) }
        for descriptor in components {
            let source = descriptor.folder.appendingPathComponent(ShellComponentCatalog.sourceName)
            if let url = ShellConsentIdentity.receiptURL(for: source, in: shell) { receipts.insert(url) }
            if let url = ShellConsentIdentity.providerReceiptURL(for: descriptor, in: shell) { receipts.insert(url) }
        }
        return receipts
    }

    static func entries(in folder: URL, directories: Bool, sharedLibrary: Bool = false) -> [URL] {
        let resolved = folder.resolvingSymlinksInPath().standardizedFileURL
        let prefixLength = resolved.path.count + 1
        return FileManager.default.enumerator(
            at: resolved,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )?.compactMap { entry in
            guard let url = entry as? URL else { return nil }
            let relative = url.standardizedFileURL.path.dropFirst(prefixLength)
            if directories {
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
            } else {
                guard url.pathExtension == "luau", sharedLibrary || !isMetadata(relative) else { return nil }
            }
            return folder.appendingPathComponent(String(relative), isDirectory: directories)
        } ?? []
    }

    private static func isMetadata(_ relative: Substring) -> Bool {
        let components = relative.split(separator: "/")
        let path = components.first == "widgets" && components.count > 2 ? components.dropFirst(2) : components[...]
        guard path.count == 1, let name = path.first else { return false }
        return name == ShellComponentCatalog.manifestName || name == ShellRootSettings.fileName ||
            name == ShellStyleManifest.fileName
    }

    static func read(_ url: URL) throws -> String {
        let contents = try SettingsFileAccess.readContents(at: url)
        guard contents.data.count <= sourceLimit else {
            throw ShellScriptFailure(kind: .compile, message: "\(url.lastPathComponent) is larger than 1 MiB")
        }
        return String(decoding: contents.data, as: UTF8.self)
    }
}
