// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreFoundation
import IOKit

enum ShellIORegistry {
    static func dictionary(_ key: CFString, of entry: io_registry_entry_t) -> CFDictionary? {
        guard let value = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              CFGetTypeID(value) == CFDictionaryGetTypeID()
        else { return nil }
        return unsafeDowncast(value, to: CFDictionary.self)
    }

    static func double(_ key: CFString, in dictionary: CFDictionary) -> Double? {
        guard let number = number(key, in: dictionary) else { return nil }
        var value = 0.0
        _ = CFNumberGetValue(number, .doubleType, &value)
        return value
    }

    private static func number(_ key: CFString, in dictionary: CFDictionary) -> CFNumber? {
        guard let raw = CFDictionaryGetValue(dictionary, Unmanaged.passUnretained(key).toOpaque()) else { return nil }
        let value = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFNumber.self)
    }
}
