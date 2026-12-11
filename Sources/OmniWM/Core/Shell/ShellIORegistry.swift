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

    static func search(_ key: CFString, from entry: io_registry_entry_t, parents: Bool) -> CFTypeRef? {
        let options = IOOptionBits(kIORegistryIterateRecursively) |
            (parents ? IOOptionBits(kIORegistryIterateParents) : 0)
        return IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key, kCFAllocatorDefault, options)
    }

    static func string(_ value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return unsafeDowncast(value, to: CFString.self) as String
    }

    static func string(_ key: CFString, in value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFDictionaryGetTypeID(),
              let raw = CFDictionaryGetValue(
                  unsafeDowncast(value, to: CFDictionary.self),
                  Unmanaged.passUnretained(key).toOpaque()
              )
        else { return nil }
        return string(Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue())
    }

    static func uint64(_ key: CFString, in dictionary: CFDictionary) -> UInt64? {
        guard let number = number(key, in: dictionary) else { return nil }
        var value: Int64 = 0
        guard CFNumberGetValue(number, .sInt64Type, &value), value >= 0 else { return nil }
        return UInt64(value)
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
