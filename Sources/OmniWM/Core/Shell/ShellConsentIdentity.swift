// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct ShellConsentIdentity: Hashable, Sendable {
    let role: ShellWidgetPrincipal.Role
    let name: String
    let key: String
    let thirdParty: Bool
    let stable: Bool
}

extension ShellConsentIdentity {
    var principal: ShellWidgetPrincipal {
        ShellWidgetPrincipal(role: role, name: name, source: key)
    }

    init(principal: ShellWidgetPrincipal, receipt: ShellStyleInstaller.Receipt?) {
        let origin = receipt?.origin
        role = principal.role
        name = principal.name
        key = origin.map(Self.originKey) ?? principal.source
        thirdParty = receipt.map(Self.isThirdParty) ?? false
        stable = !thirdParty || origin != nil
    }

    static func originKey(_ origin: ShellStyleInstaller.Origin) -> String {
        "origin:\(origin.repository)/\(origin.kind)/\(origin.path)"
    }

    static func isThirdParty(_ receipt: ShellStyleInstaller.Receipt) -> Bool {
        if receipt.catalog != nil { return true }
        guard receipt.source.hasPrefix("github:") else { return false }
        guard let repository = ShellGitHubStyleSource.Repository(source: receipt.source),
              repository.id.caseInsensitiveCompare(ShellGitHubStyleSource.officialRepositoryName) == .orderedSame
        else { return true }
        return receipt.origin.map { $0.repository != ShellGitHubStyleSource.officialRepositoryID } ?? false
    }

    static func receiptURL(for source: URL, in resolvedShell: URL) -> URL? {
        receiptURL(forResolvedSource: ShellWidgetPrincipal.source(of: source), in: resolvedShell)
    }

    static func providerReceiptURL(
        for descriptor: borrowing ShellComponentDescriptor, in resolvedShell: URL
    ) -> URL? {
        guard descriptor.providerCommand != nil else { return nil }
        return receiptURL(
            forResolvedSource: descriptor.principal.source + "/" + ShellComponentCatalog.sourceName, in: resolvedShell
        )
    }

    private static func receiptURL(forResolvedSource path: String, in resolvedShell: URL) -> URL? {
        let apps = ShellStyleInstaller.appsDirectory(for: resolvedShell).resolvingSymlinksInPath().standardizedFileURL
        if path.hasPrefix(apps.path + "/") {
            let parts = path.dropFirst(apps.path.count + 1).split(separator: "/")
            guard parts.count >= 2, ShellComponentCatalog.validName(String(parts[0])) else { return nil }
            return apps.appendingPathComponent(String(parts[0]), isDirectory: true)
                .appendingPathComponent(ShellStyleInstaller.receiptName)
        }
        let prefix = resolvedShell.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/")
        guard parts.count >= 3 else { return nil }
        let layer = String(parts[0])
        let folder: URL
        if layer == ShellStyleInstaller.widgetsFolder {
            let widget = String(parts[1])
            guard ShellComponentCatalog.validName(widget) else { return nil }
            folder = resolvedShell.appendingPathComponent(layer).appendingPathComponent(widget)
        } else {
            guard ShellProfiles.isStyleName(layer), parts[1] == ShellStyleInstaller.widgetsFolder else { return nil }
            folder = resolvedShell.appendingPathComponent(layer)
        }
        return folder.appendingPathComponent(ShellStyleInstaller.receiptName)
    }

    private struct ReceiptState {
        let receipt: ShellStyleInstaller.Receipt?
        let fingerprint: SettingsFileAccess.Fingerprint?
    }

    struct Preparation {
        private let shell: URL
        private var receipts: [URL: ReceiptState] = [:]

        init(shellDirectory: URL) {
            shell = shellDirectory.resolvingSymlinksInPath().standardizedFileURL
        }

        mutating func identity(for source: URL, principal: ShellWidgetPrincipal) throws -> ShellConsentIdentity {
            try identities(for: source, principal: principal).consent
        }

        mutating func identities(
            for source: URL, principal: ShellWidgetPrincipal
        ) throws -> (consent: ShellConsentIdentity, network: ShellNetworkSubject) {
            let url = ShellConsentIdentity.receiptURL(for: source, in: shell)
            let state = try url.map { try receiptState(at: $0) }
            return try identities(principal: principal, receiptAt: url, state: state)
        }

        mutating func bind(
            _ descriptor: consuming ShellComponentDescriptor, file: URL? = nil
        ) throws -> ShellComponentDescriptor {
            var descriptor = descriptor
            let source = file ?? descriptor.folder.appendingPathComponent(ShellComponentCatalog.sourceName)
            let url = ShellConsentIdentity.receiptURL(for: source, in: shell)
            let state = try url.map { try receiptState(at: $0) }
            let identities = try identities(principal: descriptor.principal, receiptAt: url, state: state)
            descriptor.consent = identities.consent
            descriptor.networkSubject = identities.network
            if let owner = ShellConsentIdentity.providerReceiptURL(for: descriptor, in: shell) {
                let programState = try receiptState(at: owner)
                let scope = try self.identities(principal: descriptor.principal, receiptAt: owner, state: programState)
                descriptor.bindProviderApproval(
                    subject: scope.network, receipt: programState.receipt, package: owner.deletingLastPathComponent()
                )
            }
            return descriptor
        }

        private func identities(
            principal: ShellWidgetPrincipal, receiptAt url: URL?, state: ReceiptState?
        ) throws -> (consent: ShellConsentIdentity, network: ShellNetworkSubject) {
            let consent = ShellConsentIdentity(principal: principal, receipt: state?.receipt)
            if consent.stable { return (consent, .saved(consent.principal)) }
            guard let fingerprint = state?.fingerprint else {
                throw changedReceipt(at: url)
            }
            return (consent, .session(consent.principal, fingerprint))
        }

        private mutating func receiptState(at url: URL) throws -> ReceiptState {
            if let cached = receipts[url] { return cached }
            let fingerprint = SettingsFileAccess.currentFingerprint(at: url)
            let receipt = try ShellStyleInstaller.readReceipt(at: url)
            let state = ReceiptState(receipt: receipt, fingerprint: fingerprint)
            receipts[url] = state
            return state
        }

        func validate() throws {
            for (url, state) in receipts where SettingsFileAccess.currentFingerprint(at: url) != state.fingerprint {
                throw changedReceipt(at: url)
            }
        }

        private func changedReceipt(at url: URL?) -> ShellScriptFailure {
            ShellScriptFailure(
                kind: .compile,
                message: "The receipt at \(url?.path ?? shell.path) changed while preparing the widget source"
            )
        }
    }
}
