// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CryptoKit
import Darwin
import Foundation
import OmniWMCatalog

enum ShellStyleInstaller {
    struct Failure: LocalizedError, Equatable {
        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }

    struct Origin: Codable, Equatable, Sendable {
        let repository: Int64
        let kind: String
        let path: String
    }

    struct Catalog: Equatable, Sendable {
        let id: String
        let kind: String
        let commit: String
        let origin: Origin
        let capabilities: CatalogCapabilities?

        init(id: String, kind: String, commit: String, origin: Origin, capabilities: CatalogCapabilities? = nil) {
            self.id = id
            self.kind = kind
            self.commit = commit
            self.origin = origin
            self.capabilities = capabilities
        }
    }

    struct Receipt: Codable, Equatable, Sendable {
        let source: String
        let version: String
        let files: [String: String]
        var catalog: String?
        var kind: String?
        var commit: String?
        var origin: Origin?
        var capabilities: CatalogCapabilities?
    }

    struct Expectation: Sendable {
        let receipt: Receipt
        let confirmedEdits: Bool
    }

    private struct Placement {
        let version: String
        let catalog: Catalog?
        let replacing: Bool
        let expected: Expectation?
    }

    private struct Destination {
        let parent: URL
        let shell: URL
        let backupName: String
    }

    static let receiptName = ".omniwm-style.json"
    static let backupsFolder = ".backups"
    static let widgetsFolder = "widgets"
    static let stagingPrefix = ".install-"

    static func hasChanges(in folder: URL, from receipt: Receipt) throws -> Bool {
        let files = try ShellStyleRepository(folder: folder.deletingLastPathComponent())
            .files(of: folder.lastPathComponent)
        return Dictionary(uniqueKeysWithValues: files.map { ($0.path, digest($0.data)) }) != receipt.files
    }

    static func receipt(in folder: URL) throws -> Receipt? {
        try readReceipt(at: folder.appendingPathComponent(receiptName))
    }

    static func readReceipt(at url: URL) throws -> Receipt? {
        guard let data = try SettingsFileAccess.existingData(at: url) else {
            return nil
        }
        return try JSONDecoder().decode(Receipt.self, from: data)
    }

    @discardableResult
    static func install(
        _ payload: ShellStylePayload, into shell: URL, replacing: Bool, catalog: Catalog? = nil,
        expected: Expectation? = nil, day: String = ShellDefaults.today
    ) throws -> URL? {
        let manifest = try validate(payload)
        return try place(
            payload,
            Placement(version: manifest.version, catalog: catalog, replacing: replacing, expected: expected),
            Destination(parent: shell, shell: shell, backupName: payload.name),
            day: day
        )
    }

    @discardableResult
    static func installWidget(
        _ payload: ShellStylePayload, version: String, into shell: URL, catalog: Catalog,
        expected: Expectation? = nil, day: String = ShellDefaults.today
    ) throws -> URL? {
        let destination = try widgetDestination(payload, in: shell, updating: expected != nil)
        try FileManager.default.createDirectory(at: destination.parent, withIntermediateDirectories: true)
        return try place(
            payload,
            Placement(version: version, catalog: catalog, replacing: expected != nil, expected: expected),
            destination,
            day: day
        ) { staging in
            _ = try ShellComponentCatalog.load(payload.name, folder: staging)
        }
    }

    @discardableResult
    static func remove(
        _ name: String, from shell: URL, expected: Receipt? = nil, day: String = ShellDefaults.today
    ) throws -> URL {
        let target = shell.appendingPathComponent(name, isDirectory: true)
        guard ShellProfiles.isStyleName(name), FileManager.default.fileExists(atPath: target.path) else {
            throw Failure("\(name) is not installed")
        }
        if let expected { try confirm(expected, in: target, name: name) }
        let backup = backupURL(for: name, in: try backupsFolder(in: shell), day: day)
        try rename(target, to: backup, flags: RENAME_EXCL)
        return backup
    }

    @discardableResult
    static func removeWidget(
        _ name: String, from shell: URL, expected: Receipt, day: String = ShellDefaults.today
    ) throws -> URL {
        let target = shell.appendingPathComponent(widgetsFolder, isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        guard ShellComponentCatalog.validName(name), FileManager.default.fileExists(atPath: target.path) else {
            throw Failure("\(name) is not installed")
        }
        try confirm(expected, in: target, name: name)
        let backup = backupURL(for: "\(widgetsFolder)-\(name)", in: try backupsFolder(in: shell), day: day)
        try rename(target, to: backup, flags: RENAME_EXCL)
        return backup
    }

    @discardableResult
    static func validate(_ payload: ShellStylePayload) throws -> ShellStyleManifest {
        let name = payload.name
        guard ShellProfiles.isStyleName(name) else { throw Failure("\(name) is not a valid style name") }
        try validatePaths(payload)
        guard let data = payload.files.first(where: { $0.path == ShellStyleManifest.fileName })?.data else {
            throw Failure("\(name) has no \(ShellStyleManifest.fileName)")
        }
        let manifest = try ShellStyleManifest.parse(data)
        guard manifest.name == name else { throw Failure("\(name): its manifest names \(manifest.name)") }
        return manifest
    }

    private static func validatePaths(_ payload: ShellStylePayload) throws {
        let name = payload.name
        var paths: Set<String> = []
        var folders: Set<String> = []
        for file in payload.files {
            let components = file.path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("\\") }) else {
                throw Failure("\(name) has an invalid path \(file.path)")
            }
            guard paths.insert(CatalogVerification.pathKey(file.path)).inserted else {
                throw Failure("\(name)/\(file.path) appears twice")
            }
            folders.formUnion(
                components.indices.dropLast().map { components[...$0].joined(separator: "/") }
                    .map(CatalogVerification.pathKey)
            )
        }
        if let clash = paths.intersection(folders).first {
            throw Failure("\(name)/\(clash) is both a file and a folder")
        }
    }

    static func confirm(_ expected: Receipt, in folder: URL, name: String) throws {
        guard try receipt(in: folder) == expected else {
            throw Failure("\(name) changed since Community was opened. Reopen it and try again.")
        }
    }

    static func isSameItem(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let left = try? lhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let right = try? rhs.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else { return false }
        return left.isEqual(right)
    }

    static func widgetFolder(_ name: String, in shell: URL, excluding target: URL? = nil) -> URL? {
        let layers = [shell] + ShellProfiles.names(in: shell)
            .map { shell.appendingPathComponent($0, isDirectory: true) }
            + [ShellDefaults.bundled].compactMap(\.self)
        for layer in layers {
            let folder = layer.appendingPathComponent(widgetsFolder, isDirectory: true)
                .appendingPathComponent(name, isDirectory: true)
            guard folder.standardizedFileURL != target?.standardizedFileURL else { continue }
            if FileManager.default.fileExists(atPath: folder.path) { return folder }
        }
        return nil
    }

    private static func place(
        _ payload: ShellStylePayload, _ placement: Placement, _ destination: Destination, day: String,
        check: (URL) throws -> Void = { _ in }
    ) throws -> URL? {
        let parent = destination.parent, expected = placement.expected
        let target = parent.appendingPathComponent(payload.name, isDirectory: true)
        let exists = FileManager.default.fileExists(atPath: target.path)
        guard !exists || placement.replacing else {
            throw Failure("\(payload.name) is already in your shell folder")
        }
        if let expected {
            guard exists else { throw Failure("\(payload.name) is not installed") }
            try confirm(expected.receipt, in: target, name: payload.name)
            if !expected.confirmedEdits, try hasChanges(in: target, from: expected.receipt) {
                throw Failure("You changed \(payload.name)'s files. Update it again to confirm.")
            }
        }
        let backups = exists ? try backupsFolder(in: destination.shell) : nil
        let staging = try stage(
            payload, version: placement.version, catalog: placement.catalog, parent: parent, check: check
        )
        do {
            try rename(staging, to: target, flags: exists ? RENAME_SWAP : RENAME_EXCL)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        guard let backups else { return nil }
        return finishBackup(staging, named: destination.backupName, in: backups, day: day)
    }

    private static func stage(
        _ payload: ShellStylePayload, version: String, catalog: Catalog?, parent: URL, check: (URL) throws -> Void
    ) throws -> URL {
        let staging = parent.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try write(payload, version: version, catalog: catalog, into: staging)
            try check(staging)
            return staging
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func finishBackup(_ staging: URL, named name: String, in backups: URL, day: String) -> URL {
        let backup = backupURL(for: name, in: backups, day: day)
        do {
            try rename(staging, to: backup, flags: RENAME_EXCL)
            return backup
        } catch {
            Log.shell.error("Kept the previous \(name) at \(staging.path): \(error.localizedDescription)")
            return staging
        }
    }

    private static func write(
        _ payload: ShellStylePayload, version: String, catalog: Catalog?, into folder: URL
    ) throws {
        var hashes: [String: String] = [:]
        for file in payload.files {
            let url = folder.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try file.data.write(to: url, options: .withoutOverwriting)
            try FileManager.default.setAttributes(
                [.posixPermissions: file.executable ? 0o755 : 0o644], ofItemAtPath: url.path
            )
            hashes[file.path] = digest(file.data)
        }
        try writeReceipt(
            for: payload, version: version, catalog: catalog, hashes: hashes,
            to: folder.appendingPathComponent(receiptName)
        )
    }

    static func writeReceipt(
        for payload: ShellStylePayload, version: String, catalog: Catalog?, hashes: [String: String], to url: URL
    ) throws {
        let receipt = Receipt(
            source: payload.source, version: version, files: hashes, catalog: catalog?.id, kind: catalog?.kind,
            commit: catalog?.commit, origin: catalog?.origin ?? payload.origin, capabilities: catalog?.capabilities
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(receipt).write(to: url, options: .withoutOverwriting)
    }

    static func backupsFolder(in shell: URL) throws -> URL {
        let backups = shell.appendingPathComponent(backupsFolder, isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        return backups
    }

    static func backupURL(for name: String, in backups: URL, day: String) -> URL {
        var target = backups.appendingPathComponent("\(name)-\(day)", isDirectory: true)
        var copy = 1
        while FileManager.default.fileExists(atPath: target.path) {
            copy += 1
            target = backups.appendingPathComponent("\(name)-\(day)-\(copy)", isDirectory: true)
        }
        return target
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func rename(_ source: URL, to target: URL, flags: Int32) throws {
        guard renamex_np(source.path, target.path, UInt32(flags)) == 0 else {
            throw Failure(
                "\(target.lastPathComponent) could not be moved into place: \(String(cString: strerror(errno)))"
            )
        }
    }
}

extension ShellStyleInstaller {
    private static func widgetDestination(
        _ payload: ShellStylePayload, in shell: URL, updating: Bool
    ) throws -> Destination {
        guard ShellComponentCatalog.validName(payload.name) else {
            throw Failure("\(payload.name) is not a valid widget name")
        }
        try validatePaths(payload)
        let widgets = shell.appendingPathComponent(widgetsFolder, isDirectory: true)
        let target = widgets.appendingPathComponent(payload.name, isDirectory: true)
        if let clash = widgetFolder(payload.name, in: shell, excluding: updating ? target : nil) {
            throw Failure("A widget named \(payload.name) is already in \(clash.path)")
        }
        return Destination(parent: widgets, shell: shell, backupName: "\(widgetsFolder)-\(payload.name)")
    }

    private static func verifyTarget(
        _ target: URL, for request: NetworkPlacementRequest, beforeSwap: Bool = false
    ) throws {
        let exists = FileManager.default.fileExists(atPath: target.path)
        let name = target.lastPathComponent
        switch request {
        case .install:
            guard !exists else { throw Failure("\(name) is already in your shell folder") }
        case let .replace(_, expected):
            guard exists, try ShellStyleInstaller.receipt(in: target) == expected else {
                throw Failure("\(name) changed. Review the replacement again.")
            }
        case let .update(prepared, confirmedEdits):
            guard target == prepared.target else {
                throw Failure("The destination of \(name) changed. Review it again.")
            }
            if beforeSwap, !confirmedEdits, try hasChanges(in: target, from: prepared.expected) {
                throw Failure("You changed \(name)'s files. Update it again to confirm.")
            }
            try confirm(prepared.expected, in: target, name: name)
        }
    }

    struct NetworkSwap: Sendable {
        let target: URL
        let staging: URL
        let backups: URL?
        let backupName: String
        let day: String
        let delta: ShellNetworkHostDelta

        func rollback() throws {
            if backups == nil {
                try ShellStyleInstaller.rename(target, to: staging, flags: RENAME_EXCL)
            } else {
                try ShellStyleInstaller.rename(staging, to: target, flags: RENAME_SWAP)
            }
            try? FileManager.default.removeItem(at: staging)
        }

        func finalize() -> URL? {
            guard let backups else { return nil }
            return ShellStyleInstaller.finishBackup(staging, named: backupName, in: backups, day: day)
        }
    }

    private struct NetworkPlacement {
        let payload: ShellStylePayload
        let version: String
        let catalog: Catalog?
        let destination: Destination
        let isWidget: Bool

        var target: URL {
            destination.parent.appendingPathComponent(payload.name, isDirectory: true)
        }

        func stage() throws -> URL {
            try ShellStyleInstaller.stage(payload, version: version, catalog: catalog, parent: destination.parent) {
                if isWidget { _ = try ShellComponentCatalog.load(payload.name, folder: $0) }
            }
        }

        func hosts(at contents: URL) throws -> ShellNetworkDeclarations.PackageHosts {
            try ShellNetworkDeclarations.hosts(
                for: .init(target: target, contents: contents, isWidget: isWidget), in: destination.shell
            )
        }
    }

    static func prepareNetworkUpdate(
        _ update: ShellPackageNetworkUpdate, expected: Receipt, in shell: URL
    ) throws -> ShellPreparedNetworkUpdate {
        let placement = try networkPlacement(update, in: shell, updating: true)
        let target = placement.target
        try confirm(expected, in: target, name: placement.payload.name)
        let staging = try placement.stage()
        defer { try? FileManager.default.removeItem(at: staging) }
        let before = try placement.hosts(at: target)
        let after = try placement.hosts(at: staging)
        let editedLocally = try hasChanges(in: target, from: expected)
        try confirm(expected, in: target, name: placement.payload.name)
        return ShellPreparedNetworkUpdate(
            delta: .comparing(before.hosts, with: after.hosts, retiredSessions: before.sessions),
            editedLocally: editedLocally, update: update, expected: expected, target: target,
            before: before.hosts, after: after.hosts
        )
    }

    static func swapNetworkPackage(
        _ request: NetworkPlacementRequest, in shell: URL, day: String = ShellDefaults.today
    ) throws -> NetworkSwap {
        let replacing = request.replacesExisting
        let placement = try networkPlacement(request.package, in: shell, updating: replacing)
        let target = placement.target
        try verifyTarget(target, for: request)
        try FileManager.default.createDirectory(at: placement.destination.parent, withIntermediateDirectories: true)
        let staging = try placement.stage()
        do {
            let before = replacing ? try placement.hosts(at: target) : .init(hosts: [:], sessions: [])
            let after = try placement.hosts(at: staging)
            let delta: ShellNetworkHostDelta
            if case let .update(prepared, _) = request {
                guard before.hosts == prepared.before, after.hosts == prepared.after,
                      before.sessions == prepared.delta.retiredSessions
                else {
                    throw Failure(
                        "The network declarations for \(target.lastPathComponent) changed. Review the update again."
                    )
                }
                delta = prepared.delta
            } else {
                delta = .comparing(before.hosts, with: after.hosts, retiredSessions: before.sessions)
            }
            let backups = replacing ? try backupsFolder(in: shell) : nil
            try verifyTarget(target, for: request, beforeSwap: true)
            try rename(staging, to: target, flags: replacing ? RENAME_SWAP : RENAME_EXCL)
            return NetworkSwap(
                target: target, staging: staging, backups: backups, backupName: placement.destination.backupName,
                day: day, delta: delta
            )
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    private static func networkPlacement(
        _ update: ShellPackageNetworkUpdate, in shell: URL, updating: Bool
    ) throws -> NetworkPlacement {
        switch update {
        case let .style(payload, catalog):
            let manifest = try validate(payload)
            return NetworkPlacement(
                payload: payload, version: manifest.version, catalog: catalog,
                destination: Destination(parent: shell, shell: shell, backupName: payload.name), isWidget: false
            )
        case let .widget(payload, version, catalog):
            let destination = try widgetDestination(payload, in: shell, updating: updating)
            return NetworkPlacement(
                payload: payload, version: version, catalog: catalog, destination: destination, isWidget: true
            )
        }
    }
}
