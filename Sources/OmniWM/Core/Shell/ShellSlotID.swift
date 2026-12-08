// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMAutomation

enum ShellSlotID {
    static let separator: Character = "@"
    static let maxUTF8Bytes = ShellRuntimeLimits.keyLimit

    static func base(_ slot: String) -> String {
        guard let index = slot.firstIndex(of: separator) else { return slot }
        return String(slot[..<index])
    }

    static func instance(_ slot: String) -> String? {
        guard let index = slot.firstIndex(of: separator) else { return nil }
        let suffix = slot[slot.index(after: index)...]
        return suffix.isEmpty ? nil : String(suffix)
    }

    static func isInstance(_ slot: String) -> Bool {
        instance(slot) != nil
    }

    static func isValid(_ slot: String) -> Bool {
        guard !slot.isEmpty, slot.utf8.count <= maxUTF8Bytes else { return false }
        let widget = base(slot)
        guard !widget.isEmpty, !widget.hasPrefix("."), !widget.contains("/"), !widget.contains("\\"),
              !widget.contains(":"), !widget.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return false }
        guard slot.contains(separator) else { return true }
        guard let suffix = instance(slot) else { return false }
        return !suffix.hasPrefix(".") && !suffix.contains("/") && !suffix.contains("\\") && !suffix.contains(":")
            && !suffix.contains(separator)
            && !suffix.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func sanitizedSlug(_ raw: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(raw.utf8.count)
        var previousDash = true
        for scalar in raw.lowercased().unicodeScalars {
            let value = scalar.value
            let allowed = (value >= 0x61 && value <= 0x7A)
                || (value >= 0x30 && value <= 0x39)
                || value == 0x2E || value == 0x5F
            if allowed {
                bytes.append(UInt8(value))
                previousDash = false
            } else if !previousDash {
                bytes.append(0x2D)
                previousDash = true
            }
        }
        while let first = bytes.first, first == 0x2D || first == 0x2E {
            bytes.removeFirst()
        }
        while let last = bytes.last, last == 0x2D || last == 0x2E {
            bytes.removeLast()
        }
        return bytes.isEmpty ? "item" : String(decoding: bytes, as: UTF8.self)
    }

    static func make(base: String, hint: String, existing: Set<String> = []) -> String {
        let slug = sanitizedSlug(hint)
        let prefix = base + String(separator)
        let budget = max(4, maxUTF8Bytes - prefix.utf8.count)
        let trimmed = String(slug.prefix(budget))
        let first = prefix + (trimmed.isEmpty ? "1" : trimmed)
        if !existing.contains(first) { return first }
        var counter = 2
        while true {
            let tail = "-\(counter)"
            let stemBudget = max(1, budget - tail.utf8.count)
            let candidate = prefix + String(trimmed.prefix(stemBudget)) + tail
            if !existing.contains(candidate) { return candidate }
            counter += 1
        }
    }
}
