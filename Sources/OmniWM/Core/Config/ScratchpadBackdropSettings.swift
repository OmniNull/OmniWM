// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

struct ScratchpadBackdropSettings: Codable, Equatable, Sendable {
    static let blurRange = 0.0 ... 100.0
    static let dimRange = 0.0 ... 1.0
    static let `default` = ScratchpadBackdropSettings()

    var enabled = false
    var blur = 30.0
    var dim = 0.25

    var validated: ScratchpadBackdropSettings {
        var value = self
        value.blur = blur.isFinite ? blur.clamped(to: Self.blurRange) : Self.default.blur
        value.dim = dim.isFinite ? dim.clamped(to: Self.dimRange) : Self.default.dim
        return value
    }
}

extension ScratchpadBackdropSettings {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? Self.default.enabled
        blur = try container.decodeIfPresent(Double.self, forKey: .blur) ?? Self.default.blur
        dim = try container.decodeIfPresent(Double.self, forKey: .dim) ?? Self.default.dim
    }
}
