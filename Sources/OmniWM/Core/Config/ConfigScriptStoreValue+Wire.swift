// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMScriptHost

extension ConfigScriptStoreValue {
    struct ByteCounts {
        var text = 0
        var wire = 0
    }

    var byteCounts: ByteCounts {
        let tagBytes = MemoryLayout<UInt8>.size
        let countBytes = MemoryLayout<UInt8>.size
        let textLengthBytes = MemoryLayout<UInt16>.size
        switch self {
        case .boolean: return ByteCounts(wire: tagBytes)
        case .number: return ByteCounts(wire: tagBytes + MemoryLayout<UInt64>.size)
        case let .string(value):
            let text = value.utf8.count
            return ByteCounts(text: text, wire: tagBytes + textLengthBytes + text)
        case let .list(children):
            return children.reduce(into: ByteCounts(wire: tagBytes + countBytes)) { total, child in
                let counts = child.byteCounts
                total.text += counts.text
                total.wire += counts.wire
            }
        case let .table(children):
            return children.reduce(into: ByteCounts(wire: tagBytes + countBytes)) { total, entry in
                let key = entry.key.utf8.count
                let counts = entry.value.byteCounts
                total.text += key + counts.text
                total.wire += textLengthBytes + key + counts.wire
            }
        }
    }

    init(wire: omni_config_span) throws(ConfigScriptError) {
        guard let data = wire.data, wire.length > 0, wire.length <= ConfigScriptStore.wireLimit else {
            throw ConfigScriptStoreWireReader.invalid
        }
        var reader = ConfigScriptStoreWireReader(bytes: UnsafeRawBufferPointer(start: data, count: wire.length))
        self = try reader.value(at: 0)
        guard reader.isAtEnd else { throw ConfigScriptStoreWireReader.invalid }
    }

    func write(to read: inout omni_config_store_read) -> Bool {
        guard let data = read.bytes, read.capacity > 0 else { return false }
        let capacity = min(read.capacity, ConfigScriptStore.wireLimit)
        var writer = ConfigScriptStoreWireWriter(bytes: UnsafeMutableRawBufferPointer(start: data, count: capacity))
        guard writer.value(self, at: 0) else { return false }
        read.size = writer.offset
        return true
    }
}

private enum StoreWireTag {
    static let falseValue = UInt8(OMNI_CONFIG_STORE_FALSE)
    static let trueValue = UInt8(OMNI_CONFIG_STORE_TRUE)
    static let number = UInt8(OMNI_CONFIG_STORE_NUMBER)
    static let string = UInt8(OMNI_CONFIG_STORE_STRING)
    static let list = UInt8(OMNI_CONFIG_STORE_LIST)
    static let table = UInt8(OMNI_CONFIG_STORE_TABLE)
}

private struct ConfigScriptStoreWireReader {
    let bytes: UnsafeRawBufferPointer
    private(set) var offset = 0

    static var invalid: ConfigScriptError {
        ConfigScriptError(line: nil, message: "Invalid encoded store value.")
    }

    var isAtEnd: Bool {
        offset == bytes.count
    }

    mutating func value(at depth: Int) throws(ConfigScriptError) -> ConfigScriptStoreValue {
        switch try integer(UInt8.self) {
        case StoreWireTag.falseValue: return .boolean(false)
        case StoreWireTag.trueValue: return .boolean(true)
        case StoreWireTag.number:
            let value = try Double(bitPattern: integer(UInt64.self))
            guard value.isFinite else { throw Self.invalid }
            return .number(value)
        case StoreWireTag.string:
            let text = try textBytes(limit: ConfigScriptStore.stringLimit)
            guard let string = String(validating: text, as: UTF8.self) else {
                throw ConfigScriptError(line: nil, message: "Store text must be valid UTF-8.")
            }
            return .string(string)
        case StoreWireTag.list:
            let count = try containerCount(at: depth)
            guard count > 0 else { throw Self.invalid }
            var children: [ConfigScriptStoreValue] = []
            children.reserveCapacity(count)
            for _ in 0 ..< count { try children.append(value(at: depth + 1)) }
            return .list(children)
        case StoreWireTag.table:
            let count = try containerCount(at: depth)
            var children: [String: ConfigScriptStoreValue] = [:]
            children.reserveCapacity(count)
            for _ in 0 ..< count {
                let key = try ConfigScriptStore.key(textBytes(limit: ConfigScriptStore.keyLength))
                let child = try value(at: depth + 1)
                children[key] = child
            }
            guard children.count == count else { throw Self.invalid }
            return .table(children)
        default: throw Self.invalid
        }
    }

    private mutating func containerCount(at depth: Int) throws(ConfigScriptError) -> Int {
        let count = try Int(integer(UInt8.self))
        guard depth < ConfigScriptStore.depthLimit, count <= ConfigScriptStore.listLimit else { throw Self.invalid }
        return count
    }

    private mutating func integer<T: FixedWidthInteger & BitwiseCopyable>(
        _ type: T
            .Type
    ) throws(ConfigScriptError) -> T {
        let size = MemoryLayout<T>.size
        guard size <= bytes.count - offset else { throw Self.invalid }
        let raw = bytes.loadUnaligned(fromByteOffset: offset, as: type)
        offset += size
        return T(littleEndian: raw)
    }

    private mutating func textBytes(limit: Int) throws(ConfigScriptError) -> UnsafeRawBufferPointer {
        let size = try Int(integer(UInt16.self))
        guard size <= limit, size <= bytes.count - offset else { throw Self.invalid }
        let start = offset
        offset += size
        return UnsafeRawBufferPointer(rebasing: bytes[start ..< offset])
    }
}

private struct ConfigScriptStoreWireWriter {
    let bytes: UnsafeMutableRawBufferPointer
    private(set) var offset = 0

    mutating func value(_ value: ConfigScriptStoreValue, at depth: Int) -> Bool {
        switch value {
        case let .boolean(value): return integer(value ? StoreWireTag.trueValue : StoreWireTag.falseValue)
        case let .number(value): return integer(StoreWireTag.number) && integer(value.bitPattern)
        case let .string(value):
            return integer(StoreWireTag.string) && text(value, limit: ConfigScriptStore.stringLimit)
        case let .list(children):
            guard !children.isEmpty, startContainer(StoreWireTag.list, count: children.count, at: depth) else {
                return false
            }
            for child in children where !self.value(child, at: depth + 1) { return false }
            return true
        case let .table(children):
            guard startContainer(StoreWireTag.table, count: children.count, at: depth) else { return false }
            for (key, child) in children {
                guard text(key, limit: ConfigScriptStore.keyLength),
                      self.value(child, at: depth + 1) else { return false }
            }
            return true
        }
    }

    private mutating func startContainer(_ tag: UInt8, count: Int, at depth: Int) -> Bool {
        guard depth < ConfigScriptStore.depthLimit, count <= ConfigScriptStore.listLimit else { return false }
        return integer(tag) && integer(UInt8(count))
    }

    private mutating func integer<T: FixedWidthInteger>(_ value: T) -> Bool {
        let size = MemoryLayout<T>.size
        guard size <= bytes.count - offset else { return false }
        let destination = UnsafeMutableRawBufferPointer(rebasing: bytes[offset ..< offset + size])
        withUnsafeBytes(of: value.littleEndian) { destination.copyMemory(from: $0) }
        offset += size
        return true
    }

    private mutating func text(_ value: String, limit: Int) -> Bool {
        let size = value.utf8.count
        guard size <= limit, integer(UInt16(size)), size <= bytes.count - offset else { return false }
        UnsafeMutableRawBufferPointer(rebasing: bytes[offset ..< offset + size]).copyBytes(from: value.utf8)
        offset += size
        return true
    }
}
