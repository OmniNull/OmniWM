// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
    func prepareNetworkUpdate(
        _ update: ShellPackageNetworkUpdate, expected: ShellStyleInstaller.Receipt
    ) async throws -> ShellPreparedNetworkUpdate {
        try await ordered { [self] in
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
        try await ordered { [self] in
            guard !packageAdmissionHeld else {
                throw ShellStyleInstaller
                    .Failure("Recover the previous package operation before placing another package.")
            }
            packageAdmissionHeld = true
            packageAdmissionGeneration &+= 1
            onPackageAdmissionChange?(true)
            var canResume = true
            defer {
                if canResume {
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
