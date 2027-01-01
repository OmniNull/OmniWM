// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
import Synchronization

struct KeyboardLetters: Hashable {
    static let alphabet = (Unicode.Scalar("A").value ... Unicode.Scalar("Z").value)
        .compactMap { Unicode.Scalar($0).map(String.init) }
    static let fixedKeys = Set(
        ActionCatalog.digitCodes + [kVK_ANSI_0, kVK_ANSI_Minus, kVK_ANSI_Equal].map(UInt32.init)
    )
    private static let standard = alphabet.compactMap(KeySymbolMapper.keyCode(named:))

    private let codes: [UInt32]

    init?(_ codes: [UInt32]) {
        guard codes.count == Self.standard.count, Set(codes).count == codes.count,
              Self.fixedKeys.isDisjoint(with: codes),
              codes.allSatisfy({ KeySymbolMapper.standardSymbol($0)?.utf8.count == 1 })
        else { return nil }
        self.codes = codes
    }

    var isStandard: Bool {
        codes == Self.standard
    }

    func code(ofLetterAt key: UInt32) -> UInt32 {
        Self.standard.firstIndex(of: key).map { codes[$0] } ?? key
    }
}

extension KeyboardLetters: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let keys = try container.decode(String.self).map { KeySymbolMapper.keyCode(named: String($0)) }
        guard let letters = KeyboardLetters(keys.compactMap(\.self)) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected the 26 U.S. keys that type A to Z."
            )
        }
        self = letters
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(codes.compactMap(KeySymbolMapper.standardSymbol).joined())
    }
}

struct KeyboardLegends: Hashable {
    private static let current = Mutex(KeyboardLegends())
    private static let latinEnd: UInt16 = 0x250

    private var labels: [UInt32: String] = [:]
    private(set) var letters: KeyboardLetters?

    init() {}

    init(_ layout: [UInt16: UInt16]) {
        var codes: [String: UInt32] = [:]
        for (key, typed) in layout.sorted(by: { $0.key < $1.key }) {
            let code = UInt32(key), symbol = KeySymbolMapper.standardSymbol(code)
            guard symbol?.count ?? 1 == 1, symbol?.first?.isNumber != true, let label = Self.label(typed)
            else { continue }
            if label != symbol { labels[code] = label }
            if symbol != nil, !KeyboardLetters.fixedKeys.contains(code), codes[label] == nil { codes[label] = code }
        }
        let found = KeyboardLetters(KeyboardLetters.alphabet.compactMap { codes[$0] })
        letters = found?.isStandard == true ? nil : found
    }

    private static func label(_ typed: UInt16) -> String? {
        guard typed < latinEnd, let scalar = Unicode.Scalar(typed) else { return nil }
        let character = Character(scalar)
        guard character.isLetter || character.isSymbol || character.isPunctuation else { return nil }
        let uppercase = character.uppercased()
        return uppercase.count == 1 ? uppercase : String(character)
    }

    func label(of code: UInt32) -> String? {
        labels[code]
    }

    static var now: KeyboardLegends {
        current.withLock { $0 }
    }

    static func use(_ legends: KeyboardLegends) {
        current.withLock { $0 = legends }
    }

    static func followCurrentLayout() {
        use(KeyboardLegends(KeyboardLayoutKeyCode.charactersByKeyCode()))
    }

    static func label(of code: UInt32) -> String? {
        current.withLock { $0.labels[code] }
    }
}

extension KeyboardLetters: SettingsWireVariants {
    static var settingsWireVariants: [SettingsWireVariant] {
        [.sample(.string(alphabet.joined()))]
    }
}
