// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMAutomation

struct InactiveWindowDimming: Codable, Equatable, Sendable {
    static let strengthRange = IPCInactiveDimmingStrength.range
    static let `default` = InactiveWindowDimming(enabled: false, direction: .dark, strength: 0.05)

    var enabled: Bool
    var direction: IPCInactiveDimmingDirection
    var strength: Double

    var brightnessLevel: Float {
        let offset = Float(strength)
        return direction == .dark ? -offset : offset
    }

    func validated(keepingStrength previous: Double) -> InactiveWindowDimming {
        var value = self
        value.strength = strength.isFinite
            ? min(Self.strengthRange.upperBound, max(Self.strengthRange.lowerBound, strength))
            : previous
        return value
    }
}

struct MonitorBorderSettings: MonitorSettingsType {
    let id: UUID
    var monitorName: String
    var monitorDisplayUUID: String?
    var monitorDisplayId: CGDirectDisplayID?

    var inactiveWindowDimming: Bool?

    var hasOverrides: Bool {
        inactiveWindowDimming != nil
    }

    init(
        id: UUID = UUID(),
        monitorName: String,
        monitorDisplayUUID: String? = nil,
        monitorDisplayId: CGDirectDisplayID? = nil,
        inactiveWindowDimming: Bool? = nil
    ) {
        self.id = id
        self.monitorName = monitorName
        self.monitorDisplayUUID = DisplayUUID.canonical(monitorDisplayUUID)
        self.monitorDisplayId = monitorDisplayId
        self.inactiveWindowDimming = inactiveWindowDimming
    }

    private enum CodingKeys: String, CodingKey {
        case id, monitorName, monitorDisplayUUID, monitorDisplayId, inactiveWindowDimming
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        monitorName = try container.decode(String.self, forKey: .monitorName)
        monitorDisplayUUID = try DisplayUUID.decode(from: container, forKey: .monitorDisplayUUID)
        monitorDisplayId = try container.decodeIfPresent(CGDirectDisplayID.self, forKey: .monitorDisplayId)
        inactiveWindowDimming = try container.decodeIfPresent(Bool.self, forKey: .inactiveWindowDimming)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(monitorName, forKey: .monitorName)
        try DisplayUUID.encode(
            monitorDisplayUUID,
            displayId: monitorDisplayId,
            to: &container,
            uuidKey: .monitorDisplayUUID,
            displayIdKey: .monitorDisplayId
        )
        try container.encodeIfPresent(inactiveWindowDimming, forKey: .inactiveWindowDimming)
    }
}

extension BorderSettings {
    func dimsInactiveWindows(on display: MonitorOverrideTarget) -> Bool {
        display.settings(in: monitorOverrides)?.inactiveWindowDimming != false
    }

    func setDimsInactiveWindows(_ dims: Bool, on display: MonitorOverrideTarget) {
        var row = display.settings(in: monitorOverrides) ?? MonitorBorderSettings(monitorName: display.name)
        row.inactiveWindowDimming = dims ? nil : false
        display.store(row.hasOverrides ? row : nil, in: &monitorOverrides)
    }
}

struct InactiveDimmingConfiguration: Equatable {
    var enabled = false
    var level: Float = 0
    var monitorOverrides: [MonitorBorderSettings] = []

    init(dimming: InactiveWindowDimming = .default, monitorOverrides: [MonitorBorderSettings] = []) {
        enabled = dimming.enabled
        level = dimming.brightnessLevel
        self.monitorOverrides = monitorOverrides
    }

    @MainActor init(_ borders: BorderSettings) {
        self.init(dimming: borders.inactiveWindowDimming, monitorOverrides: borders.monitorOverrides)
    }

    var dimsAnyDisplay: Bool {
        enabled && level != 0
    }

    func dims(on monitor: Monitor) -> Bool {
        enabled && MonitorSettingsStore.get(for: monitor, in: monitorOverrides)?.inactiveWindowDimming != false
    }
}
