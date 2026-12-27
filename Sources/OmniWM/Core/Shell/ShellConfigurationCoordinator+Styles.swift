// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
    func edit<Value: Sendable>(
        refreshMetadata: Bool = true,
        scansSources: Bool = true,
        _ operation: @escaping @Sendable (URL) throws -> (changed: Bool, value: Value)
    ) async throws -> Value {
        try await ordered { [self] in
            let result = try await persistence().perform(operation)
            if result.changed { try await saved(refreshMetadata: refreshMetadata, scanInputs: scansSources) }
            return result.value
        }
    }

    func setCalendar(_ id: String, hidden: Bool) async throws {
        _ = try await editFile(refreshMetadata: false, scansSources: false) {
            try ShellProfiles.setCalendar(id, hidden: hidden, in: $0)
        }
    }

    func sharedWeather() async throws -> ShellWeatherLocation? {
        try await persistence().perform { try ShellProfiles.sharedWeather(in: $0) }
    }

    func widgetLayers(
        _ widget: String, profile: String
    ) async throws -> (personal: [String: SettingsLuauValue], inherited: ShellConfig?) {
        try await persistence().perform { try ShellProfiles.widgetLayers(widget, profile: profile, in: $0) }
    }

    @discardableResult
    func selectProfile(_ name: String) async throws -> Bool {
        try await editFile(scansSources: false) { try ShellProfiles.select(name, in: $0) }
    }

    func reserveThemeSelection(profile: String? = nil) -> UUID? {
        guard profile == nil || profile == config.profile else { return nil }
        let id = UUID()
        latestThemeSelection = id
        return id
    }

    @discardableResult
    func selectTheme(
        _ name: String, scheme: ShellWallpaperScheme? = nil, profile: String? = nil, desktop: Bool = false,
        selection: UUID? = nil
    ) async throws -> Bool {
        let selection = selection ?? reserveThemeSelection(profile: profile)
        let profile = try await explicitProfile(profile)
        return try await ordered { [self] in
            if let selection, selection != latestThemeSelection { return false }
            let changed = try await persistence().perform {
                try ShellProfiles.selectTheme(name, scheme: scheme, profile: profile, desktop: desktop, in: $0)
            }
            if changed { try await saved() }
            return changed
        }
    }

    @discardableResult
    func selectScheme(_ scheme: ShellWallpaperScheme, profile: String? = nil) async throws -> Bool {
        let profile = try await explicitProfile(profile)
        return try await editFile(refreshMetadata: false, scansSources: false) {
            try ShellProfiles.selectScheme(scheme, profile: profile, in: $0)
        }
    }

    var profiles: [String] {
        styles.map(\.name)
    }

    func explicitProfile(_ profile: String?) async throws -> String? {
        guard let profile else { return nil }
        try await ensureLoaded()
        guard profiles.contains(profile) else { throw CocoaError(.fileNoSuchFile) }
        return profile
    }

    func setWidgetValue(
        _ value: ShellComponentValue?, widget: String, key: String, profile: String? = nil
    ) async throws {
        try await setWidgetValues([(key, value)], widget: widget, profile: profile)
    }

    func editFile(
        refreshMetadata: Bool = true,
        scansSources: Bool = true,
        _ operation: @escaping @Sendable (URL) throws -> Bool
    ) async throws -> Bool {
        try await edit(refreshMetadata: refreshMetadata, scansSources: scansSources) { directory in
            let changed = try operation(directory)
            return (changed, changed)
        }
    }

    func editPriority(profile: String? = nil, _ change: @escaping @Sendable (ShellConfig) -> [String]?) async throws {
        let profile = try await explicitProfile(profile)
        _ = try await editFile(refreshMetadata: false, scansSources: false) {
            try ShellBarLayout.editPriority(profile: profile, in: $0, change)
        }
    }

    func style(_ profile: String) -> ShellStyle {
        styles.first { $0.name == profile } ?? ShellStyle(name: profile)
    }

    func installStyle(
        _ payload: ShellStylePayload, replacing: Bool, catalog: ShellStyleInstaller.Catalog? = nil,
        expected: ShellStyleInstaller.Expectation? = nil
    ) async throws -> URL? {
        let package = ShellPackageNetworkUpdate.style(payload, catalog: catalog)
        if replacing, let expected {
            let prepared = try await prepareNetworkUpdate(package, expected: expected.receipt)
            return try await commitNetworkUpdate(prepared, confirmedEdits: expected.confirmedEdits)
        }
        return try await commitNetworkPlacement(replacing ? .replace(package, expected: nil) : .install(package))
    }

    func replaceStyle(
        _ payload: ShellStylePayload, expectedReceipt: ShellStyleInstaller.Receipt?
    ) async throws -> URL? {
        try await commitNetworkPlacement(.replace(.style(payload, catalog: nil), expected: expectedReceipt))
    }

    func removeStyle(_ name: String, expected: ShellStyleInstaller.Receipt? = nil) async throws -> URL {
        if let removalGuard, !(await removalGuard(name)) {
            throw ShellStyleInstaller.Failure("Save or discard your changes to this style in Settings first.")
        }
        guard ShellProfiles.isStyleName(name) else {
            throw ShellStyleInstaller.Failure("\(name) is not installed")
        }
        return try await ordered { [self] in
            let target = shellDirectory.appendingPathComponent(name, isDirectory: true)
            let writer = persistence()
            if let expected {
                try await writer.perform { _ in try ShellStyleInstaller.confirm(expected, in: target, name: name) }
            }
            let backup = try await retireProviders(at: target) {
                try await writer.perform { directory in
                    if let expected { try ShellStyleInstaller.confirm(expected, in: target, name: name) }
                    if let selected = try ShellProfiles.selected(in: directory), selected == name
                        || ShellConfig.isName(selected)
                        && ShellStyleInstaller.isSameItem(directory.appendingPathComponent(selected), target)
                    {
                        _ = try ShellProfiles.select(ShellDefaults.profile, in: directory)
                    }
                    return try ShellStyleInstaller.remove(name, from: directory, expected: expected)
                }
            }
            try await saved(refreshMetadata: true, scanInputs: true)
            return backup
        }
    }

    func removeWidget(_ name: String, expected: ShellStyleInstaller.Receipt) async throws -> URL {
        guard ShellComponentCatalog.validName(name) else {
            throw ShellStyleInstaller.Failure("\(name) is not installed")
        }
        return try await ordered { [self] in
            let widgets = shellDirectory.appendingPathComponent(ShellStyleInstaller.widgetsFolder, isDirectory: true)
            let target = widgets.appendingPathComponent(name, isDirectory: true)
            let writer = persistence()
            try await writer.perform {
                try Self.checkWidgetRemoval(name, expected: expected, at: target, in: $0)
            }
            let backup = try await retireProviders(at: target) {
                try await writer.perform { directory in
                    try Self.checkWidgetRemoval(name, expected: expected, at: target, in: directory)
                    return try ShellStyleInstaller.removeWidget(name, from: directory, expected: expected)
                }
            }
            try await saved(refreshMetadata: true, scanInputs: true)
            return backup
        }
    }

    private nonisolated static func checkWidgetRemoval(
        _ name: String, expected: ShellStyleInstaller.Receipt, at target: URL, in directory: URL
    ) throws {
        try ShellStyleInstaller.confirm(expected, in: target, name: name)
        let config = try ShellConfigurationInputs.load(in: directory).config
        let widgets = target.deletingLastPathComponent()
        let references = config.widgetReferences + (config.island?.components.map(\.widget) ?? [])
        for reference in references
            where ShellStyleInstaller.isSameItem(widgets.appendingPathComponent(reference), target)
        {
            throw ShellStyleInstaller.Failure(
                "Take \(name) off the bar, drawers and island of your current style first."
            )
        }
    }

    func installWidget(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog,
        expected: ShellStyleInstaller.Expectation?
    ) async throws -> URL? {
        let package = ShellPackageNetworkUpdate.widget(payload, version: version, catalog: catalog)
        if let expected {
            let prepared = try await prepareNetworkUpdate(package, expected: expected.receipt)
            return try await commitNetworkUpdate(prepared, confirmedEdits: expected.confirmedEdits)
        }
        return try await commitNetworkPlacement(.install(package))
    }

    func installPalette(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog,
        expected: ShellStyleInstaller.Expectation?
    ) async throws -> URL? {
        try await edit { directory in
            (true, try ShellStyleInstaller.installPalette(
                payload, version: version, into: directory, catalog: catalog, expected: expected
            ))
        }
    }

    func installApp(
        _ payload: ShellStylePayload, version: String, catalog: ShellStyleInstaller.Catalog,
        expected: ShellStyleInstaller.Expectation?
    ) async throws -> URL? {
        let package = ShellPackageNetworkUpdate.app(payload, version: version, catalog: catalog)
        if let expected {
            let prepared = try await prepareNetworkUpdate(package, expected: expected.receipt)
            return try await commitNetworkUpdate(prepared, confirmedEdits: expected.confirmedEdits)
        }
        return try await commitNetworkPlacement(.install(package))
    }

    func removeApp(_ id: String, expected: ShellStyleInstaller.Receipt) async throws -> URL {
        guard ShellComponentCatalog.validName(id) else {
            throw ShellStyleInstaller.Failure("\(id) is not installed")
        }
        return try await ordered { [self] in
            guard !changingApps.contains(id) else {
                throw ShellStyleInstaller.Failure("Recover the previous package operation before removing \(id).")
            }
            let target = ShellStyleInstaller.appsDirectory(for: shellDirectory).appendingPathComponent(id)
            let writer = persistence()
            try await writer.perform { _ in try ShellStyleInstaller.confirm(expected, in: target, name: id) }
            beginAppChange(id)
            defer { endAppChange(id) }
            return try await retireProviders(at: target) {
                try await writer.perform { try ShellStyleInstaller.removeApp(id, from: $0, expected: expected) }
            }
        }
    }

    func removePalette(_ name: String, expected: ShellStyleInstaller.Receipt) async throws -> URL {
        try await edit { directory in
            guard try ShellStyleInstaller.paletteReceipt(name, in: directory) == expected else {
                throw ShellStyleInstaller
                    .Failure("\(name) changed since Community was opened. Reopen it and try again.")
            }
            let request = try ShellProfiles.preparePaletteRemoval(name, in: directory)
            let backup = try ShellStyleInstaller.removePalette(
                name,
                from: directory,
                expected: expected,
                commitSelection: {
                    if let request { try ShellLuauDocument.commit(request) }
                }
            )
            return (true, backup)
        }
    }
}
