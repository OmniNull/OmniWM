// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
    func editBar(
        profile: String? = nil,
        slot: ShellBarSlot? = nil,
        confirm: ShellIslandConfigWriter.Confirmation? = nil,
        _ change: @escaping @MainActor (inout ShellBarLayout) -> Void
    ) async throws {
        let profile = try await targetProfile(profile)
        try await ordered { [self] in
            let snapshot = try await load(profile: profile)
            var layout = try await persistence().perform {
                ShellBarLayout(config: snapshot, shellDirectory: $0)
            }
            let current = layout
            change(&layout)
            let next = layout
            guard next != current else { return try await saved() }
            _ = try await persistence().perform(confirm: confirm) { directory in
                try next.save(shellDirectory: directory, slot: slot)
                return true
            }
            try await saved()
        }
    }

    func resetBarLayout(profile: String? = nil) async throws {
        let profile = try await targetProfile(profile)
        _ = try await editFile(refreshMetadata: false, scansSources: false) { directory in
            try ShellProfiles.setNodes(
                ["leading", "center", "trailing", "priority"].map { (ShellProfiles.key($0, of: profile), nil) },
                in: directory
            )
        }
    }

    func resetWidgetOptions(widget: String, profile: String? = nil) async throws {
        guard ShellSlotID.isValid(widget) else {
            throw ShellComponentCatalog
                .Failure("The shell setting for \(widget) could not be reset. No settings were changed.")
        }
        let profile = try await targetProfile(profile)
        _ = try await editFile(refreshMetadata: false, scansSources: false) { directory in
            try ShellProfiles.setNodes(
                [(ShellProfiles.key("widgets", of: profile) + [widget], nil)],
                in: directory
            )
        }
    }
}
