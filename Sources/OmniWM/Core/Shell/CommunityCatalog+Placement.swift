// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMCatalog

extension CommunityCatalog {
    func placeCatalogPackage(
        _ package: CatalogPackage, payload: ShellStylePayload, expected: ShellStyleInstaller.Expectation?
    ) async throws -> URL? {
        let catalog = ShellStyleInstaller.Catalog(package)
        switch package.kind {
        case .style:
            return try await configuration.installStyle(
                payload, replacing: expected != nil, catalog: catalog, expected: expected
            )
        case .widget:
            return try await configuration.installWidget(
                payload, version: package.version, catalog: catalog, expected: expected
            )
        case .palette:
            return try await configuration.installPalette(
                payload, version: package.version, catalog: catalog, expected: expected
            )
        case .app:
            return try await configuration.installApp(
                payload, version: package.version, catalog: catalog, expected: expected
            )
        case .flex:
            guard let flexRecipes else { throw ShellStyleInstaller.Failure("OmniFlex recipes aren't available here") }
            guard let expected else {
                _ = try await flexRecipes.install(payload, version: package.version, catalog: catalog)
                return nil
            }
            return try await flexRecipes.update(
                payload, version: package.version, catalog: catalog, expected: expected.receipt
            )
        }
    }
}
