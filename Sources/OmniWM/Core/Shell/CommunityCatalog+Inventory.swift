// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    func scanInstalled() async throws -> Installed {
        var installed = try await scanShell()
        if let flexRecipes {
            try flexRecipes.load()
            for recipe in flexRecipes.recipes {
                installed.flexReceipts[recipe.name] = recipe.receipt
            }
        }
        return installed
    }

    private func scanShell() async throws -> Installed {
        try await configuration.edit(refreshMetadata: false, scansSources: false) { shell in
            var installed = Installed()
            let layers = [shell] + ShellProfiles.names(in: shell).map { shell.appendingPathComponent($0) }
                + [ShellDefaults.bundled].compactMap(\.self)
            installed.paletteNames = ["native", ShellWallpaperPalette.themeName]
            for layer in layers {
                for folder in ShellConfig.widgetFolders(in: layer) {
                    installed.widgetNames.insert(folder.lastPathComponent)
                }
                for file in ShellProfiles.paletteFiles(in: layer) {
                    let name = file.deletingPathExtension().lastPathComponent
                    installed.paletteNames.insert(name)
                    if layer == shell, let receipt = try? ShellStyleInstaller.paletteReceipt(name, in: shell) {
                        installed.paletteReceipts[name] = receipt
                    }
                }
            }
            for folder in ShellConfig.widgetFolders(in: shell) {
                if let receipt = try? ShellStyleInstaller.receipt(in: folder) {
                    installed.widgetReceipts[folder.lastPathComponent] = receipt
                }
            }
            let apps = try? FileManager.default.contentsOfDirectory(
                at: ShellStyleInstaller.appsDirectory(for: shell), includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            for folder in apps ?? []
                where (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            {
                installed.appNames.insert(folder.lastPathComponent)
                if let receipt = try? ShellStyleInstaller.receipt(in: folder) {
                    installed.appReceipts[folder.lastPathComponent] = receipt
                }
            }
            return (false, installed)
        }
    }

    func receipt(for package: CommunityListing) -> ShellStyleInstaller.Receipt? {
        switch package.kind {
        case .style: configuration.styles.first { $0.name == package.name }?.receipt
        case .widget: installed.widgetReceipts[package.name]
        case .palette: installed.paletteReceipts[package.name]
        case .app: installed.appReceipts[package.name]
        case .flex: installed.flexReceipts[package.name]
        }
    }

    func exists(_ package: CommunityListing) -> Bool {
        switch package.kind {
        case .style: configuration.styles.contains { $0.name == package.name }
        case .widget: installed.widgetNames.contains(package.name)
        case .palette: installed.paletteNames.contains(package.name)
        case .app: installed.appNames.contains(package.name)
        case .flex: installed.flexReceipts[package.name] != nil
        }
    }

    func location(of package: CommunityListing) -> URL {
        switch package.kind {
        case .style:
            configuration.shellDirectory.appendingPathComponent(package.name, isDirectory: true)
        case .widget:
            configuration.shellDirectory.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
                .appendingPathComponent(package.name, isDirectory: true)
        case .palette:
            ShellStyleInstaller.paletteFile(package.name, in: configuration.shellDirectory)
        case .app:
            ShellStyleInstaller.appsDirectory(for: configuration.shellDirectory)
                .appendingPathComponent(package.name, isDirectory: true)
        case .flex:
            (flexRecipes ?? .live).root.appendingPathComponent(package.name, isDirectory: true)
        }
    }

    func offers(_ listing: CommunityListing, newerThan receipt: ShellStyleInstaller.Receipt) -> Bool {
        guard let version = listing.version, let current = ReleaseVersion(receipt.version),
              let offered = ReleaseVersion(version)
        else {
            return false
        }
        return offered > current
    }

    func incompatibility(of listing: CommunityListing) -> String? {
        let minimum: String?
        switch listing {
        case let .catalog(package):
            let supported = package.kind == .style ? ShellStyleManifest.api : CatalogPackage.defaultAPI
            if package.api != supported {
                return "Made for package API \(package.api); this OmniWM supports \(supported)"
            }
            minimum = package.minOmniWM
        case let .style(offer):
            minimum = offer.listing.manifest.minimumOmniWM
        case .installed: return nil
        }
        guard let minimum, let required = ReleaseVersion(minimum), let appVersion, appVersion < required else {
            return nil
        }
        return "Needs OmniWM \(minimum) or later"
    }
}
