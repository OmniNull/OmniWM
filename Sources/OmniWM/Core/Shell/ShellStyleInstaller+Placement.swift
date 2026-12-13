// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Darwin
import Foundation

extension ShellStyleInstaller {
    static let appsFolder = "apps"

    static func appsDirectory(for shell: URL) -> URL {
        shell.deletingLastPathComponent().appendingPathComponent(appsFolder, isDirectory: true)
    }

    @discardableResult
    static func removeApp(
        _ id: String, from shell: URL, expected: Receipt, day: String = ShellDefaults.today
    ) throws -> URL {
        let target = appsDirectory(for: shell).appendingPathComponent(id, isDirectory: true)
        guard ShellComponentCatalog.validName(id), FileManager.default.fileExists(atPath: target.path) else {
            throw Failure("\(id) is not installed")
        }
        try confirm(expected, in: target, name: id)
        let backup = backupURL(for: "\(appsFolder)-\(id)", in: try backupsFolder(in: shell), day: day)
        try rename(target, to: backup, flags: RENAME_EXCL)
        return backup
    }

    static func stageForValidation(_ payload: ShellStylePayload, version: String, in parent: URL) throws -> URL {
        try validatePaths(payload)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        return try stage(payload, version: version, catalog: nil, parent: parent) { _ in }
    }

    static func appDestination(_ payload: ShellStylePayload, in shell: URL) throws -> Destination {
        guard ShellComponentCatalog.validName(payload.name), payload.name != ShellAppWindowManager.exampleID else {
            throw Failure("\(payload.name) is not a valid app id")
        }
        try validatePaths(payload)
        _ = try ShellPackagePrograms.validate(payload, kind: .app)
        return Destination(
            parent: appsDirectory(for: shell), shell: shell, backupName: "\(appsFolder)-\(payload.name)"
        )
    }

    struct NetworkPlacement {
        let payload: ShellStylePayload
        let version: String
        let catalog: Catalog?
        let destination: Destination
        let isWidget: Bool
        var isApp = false

        var target: URL {
            destination.parent.appendingPathComponent(payload.name, isDirectory: true)
        }

        func stage() throws -> URL {
            try ShellStyleInstaller.stage(payload, version: version, catalog: catalog, parent: destination.parent) {
                if isWidget { _ = try ShellComponentCatalog.load(payload.name, folder: $0) }
                if isApp { _ = try ShellAppDefinition.load(id: payload.name, folder: $0) }
            }
        }

        func hosts(at contents: URL) throws -> ShellNetworkDeclarations.PackageHosts {
            if isApp { return try ShellNetworkDeclarations.appHosts(target: target, contents: contents) }
            return try ShellNetworkDeclarations.hosts(
                for: .init(target: target, contents: contents, isWidget: isWidget), in: destination.shell
            )
        }
    }

    static func networkPlacement(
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
        case let .app(payload, version, catalog):
            return NetworkPlacement(
                payload: payload, version: version, catalog: catalog,
                destination: try appDestination(payload, in: shell), isWidget: false, isApp: true
            )
        }
    }
}
