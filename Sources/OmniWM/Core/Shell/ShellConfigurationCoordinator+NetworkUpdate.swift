// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
    func prepareNetworkUpdate(
        _ update: ShellPackageNetworkUpdate, expected: ShellStyleInstaller.Receipt
    ) async throws -> ShellPreparedNetworkUpdate {
        try await validatePackage(update)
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
        switch request {
        case .install,
             .replace: try await validatePackage(request.package)
        case .update: break
        }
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
            let swap = try await placeRetiringProviders(request, writer: writer, canResume: &canResume)
            let backup = try await writer.perform { _ in swap.finalize() }
            try await saved(refreshMetadata: true, scanInputs: true)
            return backup
        }
    }
}

extension ShellConfigurationCoordinator {
    private func placeRetiringProviders(
        _ request: ShellStyleInstaller.NetworkPlacementRequest, writer: ShellIslandConfigWriter, canResume: inout Bool
    ) async throws -> ShellStyleInstaller.NetworkSwap {
        let target = try await writer.perform { try Self.providerPlacementTarget(request, in: $0) }
        let hold = try await holdProviders(at: target)
        let swap: ShellStyleInstaller.NetworkSwap
        do {
            swap = try await writer.perform {
                try ShellStyleInstaller.swapNetworkPackage(request, in: $0)
            }
        } catch {
            await finishProviderHold(hold, committed: false)
            throw error
        }
        do {
            try reconcileNetworkPlacement(swap.delta)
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
            await finishProviderHold(hold, committed: false)
            throw saveFailure
        }
        await finishProviderHold(hold, committed: true)
        return swap
    }

    private nonisolated static func providerPlacementTarget(
        _ request: ShellStyleInstaller.NetworkPlacementRequest, in shell: URL
    ) throws -> URL {
        let target = try ShellStyleInstaller.networkPlacement(
            request.package, in: shell, updating: request.replacesExisting
        ).target
        switch request {
        case .install:
            guard !FileManager.default.fileExists(atPath: target.path) else {
                throw ShellStyleInstaller.Failure("\(target.lastPathComponent) is already in your shell folder")
            }
        case let .replace(_, expected):
            guard FileManager.default.fileExists(atPath: target.path),
                  try ShellStyleInstaller.receipt(in: target) == expected
            else {
                throw ShellStyleInstaller.Failure("\(target.lastPathComponent) changed. Review the replacement again.")
            }
        case let .update(prepared, confirmedEdits):
            try ShellStyleInstaller.confirm(prepared.expected, in: target, name: target.lastPathComponent)
            if !confirmedEdits, try ShellStyleInstaller.hasChanges(in: target, from: prepared.expected) {
                throw ShellStyleInstaller.Failure(
                    "You changed \(target.lastPathComponent)'s files. Update it again to confirm."
                )
            }
        }
        return target
    }

    private func reconcileNetworkPlacement(_ delta: ShellNetworkHostDelta) throws {
        if let commitNetworkDecisions {
            try commitNetworkDecisions(delta)
        } else if !delta.changes.isEmpty {
            throw ShellStyleInstaller.Failure("Network permissions are unavailable. Try again.")
        }
    }

    func retireProviders<Value: Sendable>(
        at target: URL, while operation: () async throws -> Value
    ) async throws -> Value {
        guard !packageAdmissionHeld else {
            throw ShellStyleInstaller.Failure("Recover the previous package operation before removing this package.")
        }
        let hold = try await holdProviders(at: target)
        let value: Value
        do { value = try await operation() }
        catch {
            await finishProviderHold(hold, committed: false)
            throw error
        }
        await finishProviderHold(hold, committed: true)
        return value
    }

    private func holdProviders(at target: URL) async throws -> ShellProviderLaunchGate.Hold {
        let hold = try ShellProviderLaunchGate.beginHold(at: target)
        onProviderAdmissionChange?(false)
        await hold.retire()
        return hold
    }

    private func finishProviderHold(_ hold: ShellProviderLaunchGate.Hold, committed: Bool) async {
        await hold.finish(committed: committed)
        onProviderAdmissionChange?(committed)
    }

    private func validatePackage(_ package: ShellPackageNetworkUpdate) async throws {
        if case let .app(payload, version, _) = package {
            try await validateAppPayload(payload, version: version)
        }
    }

    private func validateAppPayload(_ payload: ShellStylePayload, version: String) async throws {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniwm-app-check-\(UUID().uuidString)", isDirectory: true)
        defer {
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: parent) }
        }
        let staged = try await Task.detached(priority: .utility) {
            try ShellStyleInstaller.stageForValidation(payload, version: version, in: parent)
        }.value
        _ = try await ShellAppCatalogLoader.validate(id: payload.name, folder: staged)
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
