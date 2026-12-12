// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellConfigurationCoordinator {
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

    func addConfiguredSlot(
        base: String,
        hint: String,
        options: [String: ShellComponentValue],
        to lane: ShellLane,
        profile: String? = nil
    ) async throws -> String {
        try await ensureLoaded()
        return try await edit(refreshMetadata: false, scansSources: false) { directory in
            let snapshot = try ShellConfigurationInputs.load(in: directory, profile: profile).config
            if let profile, snapshot.profile != profile {
                throw ShellBarLayout.Unreadable(problem: profile)
            }
            var layout = ShellBarLayout(config: snapshot, shellDirectory: directory)
            let existing = Set(layout.leading + layout.center + layout.trailing + snapshot.widgetSettings.keys)
            let slot = ShellSlotID.make(base: base, hint: hint, existing: existing)
            layout.add(slot, to: lane)
            let targetProfile = snapshot.profile
            var entries: [([String], SettingsLuauValue?)] = ShellLane.allCases.map {
                (
                    ShellProfiles.key($0.rawValue, of: targetProfile),
                    .list(layout.names(in: $0).map(SettingsLuauValue.string))
                )
            }
            for key in options.keys.sorted() {
                if let value = options[key] {
                    entries.append((ShellProfiles.key("widgets", of: targetProfile) + [slot, key], value.node))
                }
            }
            let changed = try ShellProfiles.setNodes(entries, in: directory)
            return (changed, slot)
        }
    }
}
