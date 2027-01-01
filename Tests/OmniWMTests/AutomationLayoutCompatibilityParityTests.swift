// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import OmniWMAutomation
import OmniWMIPC
import XCTest

final class AutomationLayoutCompatibilityParityTests: XCTestCase {
    func testManifestLayoutCompatibilityMatchesActionCatalog() {
        var compatibilitiesByCommand: [IPCCommandName: Set<IPCAutomationLayoutCompatibility>] = [:]
        for spec in ActionCatalog.allSpecs() {
            guard let name = spec.ipcCommandName else { continue }
            compatibilitiesByCommand[name, default: []]
                .insert(Self.automationCompatibility(for: spec.layoutCompatibility))
        }
        XCTAssertEqual(compatibilitiesByCommand.filter { $0.value.count > 1 }.map(\.key), [])

        let mismatches = compatibilitiesByCommand.compactMap { name, enforced -> String? in
            guard let descriptor = IPCAutomationManifest.commandDescriptor(for: name),
                  !enforced.contains(descriptor.layoutCompatibility)
            else { return nil }
            return "\(descriptor.path): manifest=\(descriptor.layoutCompatibility.rawValue), enforced=\(enforced)"
        }.sorted()

        XCTAssertEqual(
            mismatches,
            [],
            "IPCAutomationManifest advertises a layout compatibility that CommandHandler does not enforce. "
                + "ActionCatalog is the runtime authority, so update the manifest to match it."
        )
    }

    private static func automationCompatibility(
        for compatibility: LayoutCompatibility
    ) -> IPCAutomationLayoutCompatibility {
        switch compatibility {
        case .shared: .shared
        case .niri: .niri
        case .dwindle: .dwindle
        }
    }
}
