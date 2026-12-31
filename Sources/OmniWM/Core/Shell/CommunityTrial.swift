// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
final class CommunityTrial {
    private static var endings: [UUID: Task<Void, Never>] = [:]
    private let configuration: ShellConfigurationCoordinator
    private let fetch: @Sendable (CommunityStyleOffer) async throws -> ShellStylePayload
    private var installs: [CommunityStyleOffer.ID: Task<Void, any Error>] = [:]

    init(
        parent: URL = FileManager.default.temporaryDirectory,
        fetch: @escaping @Sendable (CommunityStyleOffer) async throws -> ShellStylePayload = {
            try await CommunityCatalog.fetchStyle($0).payload
        }
    ) {
        configuration = ShellConfigurationCoordinator(
            shellDirectory: parent.appendingPathComponent("OmniWM-trial-\(UUID().uuidString)", isDirectory: true)
        )
        self.fetch = fetch
        configuration.commitNetworkDecisions = { _ in }
    }

    func end() {
        let id = UUID()
        Self.endings[id] = Task {
            await finish()
            Self.endings[id] = nil
        }
    }

    static func allEnded() async {
        for ending in Array(endings.values) { await ending.value }
    }

    func finish() async {
        let running = Array(installs.values)
        installs = [:]
        for install in running { install.cancel() }
        for install in running { _ = await install.result }
        await Self.remove(configuration.shellDirectory)
    }

    @concurrent
    private static func remove(_ folder: URL) async {
        try? FileManager.default.removeItem(at: folder)
    }

    func has(_ offer: CommunityStyleOffer) -> Bool {
        installs[offer.id] != nil
    }

    func config(for offer: CommunityStyleOffer) async throws -> ShellConfig {
        guard offer.official else {
            throw ShellStyleInstaller.Failure("Add \(offer.listing.manifest.title) before you try it")
        }
        let install = installs[offer.id] ?? Task { [configuration, fetch] in
            let payload = try await fetch(offer)
            await configuration.addDefaults()
            guard try ShellPackagePrograms.validate(payload, kind: .style).isEmpty else {
                throw ShellStyleInstaller.Failure("\(payload.name) can't be tried: it includes programs")
            }
            _ = try await configuration.installStyle(payload, replacing: false)
        }
        installs[offer.id] = install
        do {
            try await install.value
        } catch {
            installs[offer.id] = nil
            throw error
        }
        return try await configuration.previewConfig(profile: offer.listing.name)
    }
}

extension ShellConfigurationCoordinator {
    @concurrent
    fileprivate func addDefaults() async {
        let folder = shellDirectory
        guard !FileManager.default.fileExists(atPath: folder.appendingPathComponent(ShellDefaults.profile).path)
        else { return }
        _ = ShellDefaults.sync(into: folder)
    }
}
