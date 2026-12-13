// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellAppDefinition: Equatable, Sendable {
    let id: String
    let title: String
    let contentSize: CGSize
    let minimumContentSize: CGSize
    let folder: URL
    var view = "window"
    var component: ShellComponentDescriptor?
    var icon = "app"
    var children: [String: ShellAppChildDefinition] = [:]
    var home: URL?
    var descriptors: [ShellComponentDescriptor] = []

    static var example: Self? {
        example(in: .module)
    }

    static func example(in bundle: Bundle) -> Self? {
        guard let entry = bundle.url(forResource: "init", withExtension: "luau", subdirectory: "ShellApps/example")
        else { return nil }
        return try? load(id: ShellAppWindowManager.exampleID, folder: entry.deletingLastPathComponent())
    }

    static let sourceFile = "init.luau"

    static func load(id: String, folder: URL, home: URL? = nil) throws -> Self {
        var component = try ShellComponentCatalog.load(id, folder: folder, sourceFile: sourceFile)
        guard let window = component.window else {
            throw ShellComponentCatalog.Failure("\(id)/component.manifest.luau: missing window")
        }
        var binder = try ShellAppConsentBinder(folder: folder, home: home)
        component = try binder.bind(component, file: folder.appendingPathComponent(sourceFile))
        try binder.validate()
        var definition = Self(
            id: id, title: component.title, contentSize: window.contentSize,
            minimumContentSize: window.minimumContentSize, folder: folder,
            view: window.view, component: component, icon: component.icon, children: window.children
        )
        definition.home = home
        return definition
    }
}

struct ShellAppConsentBinder {
    private let folder: URL
    private let home: URL?
    private var preparation: ShellConsentIdentity.Preparation
    private let receipt: ShellStyleInstaller.Receipt?
    private let fingerprint: SettingsFileAccess.Fingerprint?

    init(folder: URL, home: URL?) throws {
        self.folder = folder
        self.home = home
        let config = (home ?? folder).deletingLastPathComponent().deletingLastPathComponent()
        preparation = ShellConsentIdentity.Preparation(shellDirectory: ShellWidgetHost.shellDirectory(in: config))
        guard home != nil else {
            receipt = nil
            fingerprint = nil
            return
        }
        let url = folder.appendingPathComponent(ShellStyleInstaller.receiptName)
        fingerprint = SettingsFileAccess.currentFingerprint(at: url)
        receipt = try ShellStyleInstaller.readReceipt(at: url)
    }

    func principal(role: ShellWidgetPrincipal.Role, name: String, folder content: URL) -> ShellWidgetPrincipal {
        guard let home else { return ShellWidgetPrincipal(role: role, name: name, folder: content) }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let path = content.resolvingSymlinksInPath().standardizedFileURL.path
        let mapped = if path == base {
            home
        } else if path.hasPrefix(base + "/") {
            home.appendingPathComponent(String(path.dropFirst(base.count + 1)), isDirectory: true)
        } else {
            content
        }
        return ShellWidgetPrincipal(role: role, name: name, folder: mapped)
    }

    mutating func identities(
        file: URL, principal: ShellWidgetPrincipal
    ) throws -> (consent: ShellConsentIdentity, network: ShellNetworkSubject) {
        guard home != nil, contains(file) else {
            return try preparation.identities(for: file, principal: principal)
        }
        let consent = ShellConsentIdentity(principal: principal, receipt: receipt)
        if consent.stable { return (consent, .saved(consent.principal)) }
        guard let fingerprint else {
            throw ShellScriptFailure(kind: .compile, message: "The receipt in \(folder.path) can't be read")
        }
        return (consent, .session(consent.principal, fingerprint))
    }

    mutating func bind(_ descriptor: consuming ShellComponentDescriptor, file: URL) throws -> ShellComponentDescriptor {
        guard let home, contains(file) else { return try preparation.bind(descriptor, file: file) }
        var descriptor = descriptor
        let identities = try identities(
            file: file, principal: principal(role: .component, name: descriptor.widget, folder: descriptor.folder)
        )
        descriptor.consent = identities.consent
        descriptor.networkSubject = identities.network
        descriptor.bindProviderApproval(subject: identities.network, receipt: receipt, package: home)
        return descriptor
    }

    func validate() throws {
        try preparation.validate()
    }

    private func contains(_ file: URL) -> Bool {
        let root = ShellWidgetPrincipal.source(of: folder)
        return ShellWidgetPrincipal.source(of: file).hasPrefix(root + "/")
    }
}

struct ShellAppChildDefinition: Equatable, Sendable {
    enum Kind: String, Sendable {
        case sheet
        case utility
    }

    let id: String
    let view: String
    let title: String
    var kind = Kind.sheet
    let contentSize: CGSize
    let minimumContentSize: CGSize
}
