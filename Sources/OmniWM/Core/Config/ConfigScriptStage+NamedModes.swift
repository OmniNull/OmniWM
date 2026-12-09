// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

extension ConfigScriptStage {
    mutating func bind(_ row: ConfigScriptBinding, inMode name: String) throws(ConfigScriptError) {
        guard let mode = namedModes.first(where: { $0.name == name }) else {
            throw ConfigScriptError(
                line: nil, message: "Mode '\(name)' isn't declared. Declare it with omniwm.keymap.mode first."
            )
        }
        guard NamedKeyModes.slot(for: row.chord) != nil else {
            throw ConfigScriptError(
                line: nil,
                message: "'\(row.rawChord)' in mode \(name) must be one key other than Escape"
                    + " with optional unsided Shift, Control, Option or Command."
            )
        }
        var count = 0
        for prior in bindings where prior.mode == mode.id {
            guard prior.chord != row.chord else {
                throw ConfigScriptError(
                    line: nil,
                    message: "'\(row.rawChord)' in mode \(name) is already bound at \(prior.source):\(prior.line)."
                )
            }
            count += 1
        }
        guard count < NamedKeyModes.keyLimit else {
            throw ConfigScriptError(line: nil, message: "Mode \(name) has at most \(NamedKeyModes.keyLimit) keys.")
        }
        var row = row
        row.mode = mode.id
        row.modeName = name
        bindings.append(row)
    }

    static func string(_ span: omni_config_span) throws(ConfigScriptError) -> String {
        let bytes = UnsafeRawBufferPointer(start: span.data, count: span.length)
        guard let string = String(bytes: bytes, encoding: .utf8) else {
            throw ConfigScriptError(line: nil, message: "Command words and chords must be valid UTF-8.")
        }
        return string
    }
}
