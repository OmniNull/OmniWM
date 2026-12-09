// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
    func prepareNetworkUpdate(
        _ update: ShellPackageNetworkUpdate, expected: ShellStyleInstaller.Receipt
    ) async throws -> ShellPreparedNetworkUpdate {
        try await validateAppPayload(update)
        return try await ordered { [self] in
            try await persistence().perform {
                try ShellStyleInstaller.prepareNetworkUpdate(update, expected: expected, in: $0)
            }
        }
    }

    func commitNetworkUpdate(
        _ prepared: ShellPreparedNetworkUpdate, confirmedEdits: Bool
    ) async throws -> URL? {
        try await commitNetworkPlacement(.update(prepared, confirmedEdits: confirmedEdits))
    }

    func commitNetworkPlacement(_ request: ShellStyleInstaller.NetworkPlacementRequest) async throws -> URL? {
        if case .install = request { try await validateAppPayload(request.package) }
        return try await ordered { [self] in
            guard !packageAdmissionHeld else {
                throw ShellStyleInstaller
                    .Failure("Recover the previous package operation before placing another package.")
            }
            packageAdmissionHeld = true
            packageAdmissionGeneration &+= 1
            onPackageAdmissionChange?(true)
            let app = request.package.appID
            if let app { beginAppChange(app) }
            var canResume = true
            defer {
                if canResume {
                    if let app { endAppChange(app) }
                    packageAdmissionHeld = false
                    onPackageAdmissionChange?(false)
                }
            }
            let writer = persistence()
            let swap = try await writer.perform {
                try ShellStyleInstaller.swapNetworkPackage(request, in: $0)
            }
            do {
                if let commitNetworkDecisions {
                    try commitNetworkDecisions(swap.delta)
                } else if !swap.delta.changes.isEmpty {
                    throw ShellStyleInstaller.Failure("Network permissions are unavailable. Try again.")
                }
            } catch {
                let saveFailure = error
                do { try await writer.perform { _ in try swap.rollback() } }
                catch {
                    canResume = false
                    let recovery = swap.backups == nil
                        ? "The new copy is still at \(swap.target.path)."
                        : "The previous copy is at \(swap.staging.path)."
                    throw ShellStyleInstaller.Failure(
                        "Could not save network permissions or restore the package. \(recovery) \(error.localizedDescription)"
                    )
                }
                throw saveFailure
            }
            let backup = try await writer.perform { _ in swap.finalize() }
            try await saved(refreshMetadata: true, scanInputs: true)
            return backup
        }
    }
}

extension ShellConfigurationCoordinator {
    func validateAppPayload(_ package: ShellPackageNetworkUpdate) async throws {
        guard case let .app(payload, version, _) = package else { return }
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniwm-app-check-\(UUID().uuidString)", isDirectory: true)
        defer {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: parent) }
        }
        let staged = try await Task.detached(priority: .utility) {
            try ShellStyleInstaller.stageForValidation(payload, version: version, in: parent)
        }.value
        let definition = try await ShellAppCatalogLoader.validate(id: payload.name, folder: staged)
        if definition.descriptors.contains(where: { $0.providerCommand != nil }) {
            throw ShellStyleInstaller.Failure("\(payload.name) includes a program, which apps can't include yet")
        }
    }

    func beginAppChange(_ id: String) {
        changingApps.insert(id)
        onAppPackageChange?(id, true)
    }

    func endAppChange(_ id: String) {
        changingApps.remove(id)
        onAppPackageChange?(id, false)
    }
}
