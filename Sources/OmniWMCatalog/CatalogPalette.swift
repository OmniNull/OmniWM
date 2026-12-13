// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

package struct CatalogPalette: Decodable, Sendable {
    package static let sourceName = "palette.luau"

    package let light: [String: String]
    package let dark: [String: String]

    package init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let tables = try container.decode([String: [String: String]].self)
        guard tables.count == 2, let light = tables["light"], let dark = tables["dark"] else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "A Community palette requires only light and dark color tables."
            )
        }
        guard light.values.allSatisfy(Self.isColor), dark.values.allSatisfy(Self.isColor) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Palette colors must be #RRGGBB or #RRGGBBAA."
            )
        }
        self.light = light
        self.dark = dark
    }

    private static func isColor(_ value: String) -> Bool {
        let bytes = value.utf8
        guard bytes.first == UInt8(ascii: "#"), bytes.count == 7 || bytes.count == 9 else { return false }
        return bytes.dropFirst().allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "0") ... UInt8(ascii: "9"),
                 UInt8(ascii: "a") ... UInt8(ascii: "f"),
                 UInt8(ascii: "A") ... UInt8(ascii: "F"): true
            default: false
            }
        }
    }
}
