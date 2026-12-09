// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

enum ShellPackagePrograms {
    static let warnings = [
        "Runs with your full user rights, outside OmniShell's sandbox.",
        "Processes it started, and their effects, can outlast an update or removal.",
        "Network and link permissions don't limit a program."
    ]

    static func validate(_ update: ShellPackageNetworkUpdate) throws -> [CatalogProgram] {
        switch update {
        case let .style(payload, _): try validate(payload, kind: .style)
        case let .widget(payload, _, _): try validate(payload, kind: .widget)
        case let .app(payload, _, _): try validate(payload, kind: .app)
        }
    }

    static func validate(_ payload: ShellStylePayload, kind: CatalogKind) throws -> [CatalogProgram] {
        let files = Dictionary(payload.files.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var declarations: [CatalogPrograms.Declaration] = []
        for folder in CatalogPrograms.componentFolders(in: files.keys, kind: kind) {
            let path = folder.isEmpty ? CatalogPrograms.manifestName : "\(folder)/\(CatalogPrograms.manifestName)"
            guard let manifest = files[path] else { continue }
            let place = "\(payload.name)/\(path)"
            let table = try ShellLiteralMetadata.fields(manifest.data, filename: place)
            guard let node = table["provider"] else { continue }
            guard case let .record(provider) = node
            else { throw ShellStyleInstaller.Failure("\(place): provider must be a table") }
            try ShellComponentCatalog.checkKeys(provider, allowed: ["command"], place: "\(place) provider")
            let argv = try ShellComponentCatalog.strings(provider["command"], fallback: [], place: "\(place) provider")
            declarations.append(.init(folder: folder, argv: argv))
        }
        do {
            return try CatalogPrograms.validate(declarations, files: payload.files.map {
                CatalogPrograms.File(path: $0.path, data: $0.data, executable: $0.executable)
            })
        } catch let failure as CatalogPrograms.Failure {
            throw ShellStyleInstaller.Failure(failure.message)
        }
    }

    static func identity(of files: [ShellStyleFile]) -> String {
        var data = Data()
        for file in files.sorted(by: { $0.path < $1.path }) {
            data.append(contentsOf: Array(file.path.utf8))
            data.append(0)
            data.append(contentsOf: Array(ShellStyleInstaller.digest(file.data).utf8))
            data.append(file.executable ? 1 : 0)
        }
        return ShellStyleInstaller.digest(data)
    }
}
