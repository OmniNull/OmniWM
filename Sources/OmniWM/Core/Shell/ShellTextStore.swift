// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import CoreText
import OmniWMScriptHost
import OmniWMShellCore
import Synchronization

enum ShellTextStyle {
    // Core Text fonts are immutable and may be used on multiple threads.
    private struct ResolvedFont: @unchecked Sendable {
        let value: CTFont
    }

    private static let weights: [NSFont.Weight] = [
        .ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black
    ]
    private static let fonts = Mutex<[UInt32: ResolvedFont]>([:])

    static func font(for style: UInt32) -> CTFont {
        fonts.withLock { cache in
            if let resolved = cache[style] { return resolved }
            let (font, cacheable) = resolveFont(for: style)
            let resolved = ResolvedFont(value: font)
            if cacheable {
                if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
                cache[style] = resolved
            }
            return resolved
        }.value
    }

    private static func resolveFont(for style: UInt32) -> (CTFont, Bool) {
        let base = style & OMNI_STYLE_BASE_MASK
        let defaultSize: CGFloat = base == 3 || base == 4 ? 10 : 12
        let defaultWeight: NSFont.Weight = switch base {
        case 1: .bold
        case 4: .medium
        default: .regular
        }
        let size = self.size(of: style).map { CGFloat($0) } ?? defaultSize
        let index = weightIndex(of: style) ?? weights.firstIndex(of: defaultWeight) ?? 3
        let filled = style & OMNI_STYLE_FILLED != 0
        if let family = ShellFontLibrary.shared.family(of: style) {
            var axes = [tag("wght"): CGFloat(index + 1) * 100, tag("opsz"): size]
            if filled { axes[tag("FILL")] = 1 }
            let custom = font(family: family, size: size, axes: axes, weight: weights[index])
            if CTFontCopyFamilyName(custom) as String == family { return (custom, true) }
        }
        let weight = self.weight(of: style) ?? defaultWeight
        let font: NSFont = switch base {
        case 2: .monospacedDigitSystemFont(ofSize: size, weight: weight)
        case 4: .monospacedSystemFont(ofSize: size, weight: weight)
        case 5: rounded(.monospacedDigitSystemFont(ofSize: size, weight: weight))
        default: .systemFont(ofSize: size, weight: weight)
        }
        // A custom family may become available after an initial fallback.
        return (font as CTFont, style & OMNI_STYLE_FONT_MASK == 0)
    }

    static func font(family: String, size: CGFloat, axes: [UInt32: CGFloat], weight: NSFont.Weight? = nil) -> CTFont {
        var attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: family, kCTFontVariationAttribute: axes]
        if let weight { attributes[kCTFontTraitsAttribute] = [kCTFontWeightTrait: weight.rawValue] }
        return CTFontCreateWithFontDescriptor(
            CTFontDescriptorCreateWithAttributes(attributes as CFDictionary),
            size,
            nil
        )
    }

    static func tag(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func rounded(_ font: NSFont) -> NSFont {
        font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: font.pointSize) } ?? font
    }

    static func wrappedLines(_ text: NSAttributedString, width: CGFloat, limit: Int) -> [CTLine] {
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let length = text.length
        var lines: [CTLine] = []
        var start = 0
        while start < length, lines.count < limit {
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            guard count > 0 else { break }
            guard lines.count == limit - 1, start + count < length else {
                lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                start += count
                continue
            }
            let rest = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length - start))
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(
                string: "…",
                attributes: text.attributes(at: 0, effectiveRange: nil)
            ))
            lines.append(CTLineCreateTruncatedLine(rest, Double(width), .end, ellipsis) ?? rest)
            break
        }
        return lines
    }

    static func wrappedSize(of lines: [CTLine], font: CTFont) -> CGSize {
        let width = lines.reduce(0.0) { widest, line in
            max(widest, CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        }
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let lineHeight = ascent + descent + CTFontGetLeading(font)
        let height = lines.isEmpty ? 0 : CGFloat(lines.count - 1) * lineHeight + ascent + descent
        return CGSize(width: width.rounded(.up), height: height.rounded(.up))
    }

    static func measure(_ string: String, font: CTFont, style: UInt32, width: Float = 0, lines: UInt8 = 1) -> Size2 {
        let text = NSAttributedString(
            string: string,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let size: Size2
        if lines > 1, width > 0 {
            let laid = wrappedLines(text, width: CGFloat(width), limit: Int(lines))
            let measured = wrappedSize(of: laid, font: font)
            size = Size2(width: Float(measured.width), height: Float(measured.height))
        } else {
            let line = CTLineCreateWithAttributedString(text)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let measured = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            size = Size2(width: Float(measured.rounded(.up)), height: Float((ascent + descent).rounded(.up)))
        }
        return style & OMNI_STYLE_QUARTER == 0 ? size : Size2(width: size.height, height: size.width)
    }

    static func lineLimit(_ lines: UInt8, maxWidth: Float, wraps: Bool = false) -> UInt8 {
        wraps || (lines > 1 && maxWidth > 0) ? lines : 1
    }

    static func symbolSize(for style: UInt32) -> Float {
        size(of: style) ?? ShellWireDecoder.symbolSize
    }

    static func symbolWeight(for style: UInt32) -> NSFont.Weight {
        weight(of: style) ?? .regular
    }

    private static func size(of style: UInt32) -> Float? {
        let hundredths = style >> OMNI_STYLE_SIZE_SHIFT
        return hundredths > 0 ? Float(hundredths) / 100 : nil
    }

    private static func weight(of style: UInt32) -> NSFont.Weight? {
        weightIndex(of: style).map { weights[$0] }
    }

    private static func weightIndex(of style: UInt32) -> Int? {
        let index = Int((style & OMNI_STYLE_WEIGHT_MASK) >> OMNI_STYLE_WEIGHT_SHIFT)
        return index > 0 && index <= weights.count ? index - 1 : nil
    }
}

enum ShellTextMeasurer {
    static let callback: omni_measurer = {
        _, text, length, style, letterSpacing, lineHeight, maxWidth, lines, width, height in
        guard let text, let width, let height else { return }
        let string = String(decoding: UnsafeRawBufferPointer(start: text, count: length), as: UTF8.self)
        let measured = measure(
            string, style: style, letterSpacing: letterSpacing, lineHeight: lineHeight, width: maxWidth, lines: lines
        )
        width.pointee = measured.width
        height.pointee = measured.height
    }

    static func measure(
        _ string: String, style: UInt32, letterSpacing: Int16 = 0, lineHeight: UInt16 = 0,
        width: Float = 0, lines: UInt8 = 1
    ) -> Size2 {
        let font = ShellTextStyle.font(for: style)
        guard letterSpacing != 0 || lineHeight != 0 else {
            return ShellTextStyle.measure(string, font: font, style: style, width: width, lines: lines)
        }
        return ShellShapedText.size(of: string, font: font, key: ShellTextKey(
            id: 0, style: style, letterSpacing: letterSpacing, lineHeight: lineHeight,
            width: width > 0 ? width : .infinity, lines: UInt32(ShellTextStyle.lineLimit(lines, maxWidth: width))
        ))
    }
}

struct ShellTextKey: Hashable {
    let id: UInt32
    let style: UInt32
    var letterSpacing: Int16 = 0
    var lineHeight: UInt16 = 0
    var width: Float = 0
    var lines: UInt32 = 1
}

struct ShellTextSize {
    static let recordID = UInt32.max

    private let recordID = Self.recordID
    private let length = UInt32(MemoryLayout<ShellTextKey>.size + MemoryLayout<Size2>.size)
    let key: ShellTextKey
    let size: Size2
}

struct ShellTextSizer {
    private var fonts: [UInt32: CTFont] = [:]

    mutating func sizes(
        ofNewTextIn output: UnsafeRawBufferPointer, shaped: inout ShellShapedTexts?
    ) -> [ShellTextSize] {
        let header = output.loadUnaligned(as: omni_wire_header.self)
        let nodeSize = MemoryLayout<omni_wire_node>.stride
        let nodes = MemoryLayout<omni_wire_header>.stride
        let strings = nodes + Int(header.node_count) * nodeSize
        guard header.string_count > 0, strings <= output.count else { return [] }
        var added: [(id: UInt32, bytes: UnsafeRawBufferPointer)] = []
        added.reserveCapacity(Int(header.string_count))
        ShellTextStore.forEachRecord(
            in: UnsafeRawBufferPointer(rebasing: output[strings...]), count: Int(header.string_count)
        ) { added.append(($0, $1)) }
        guard let first = added.first?.id else { return [] }
        func new(_ id: UInt32) -> UnsafeRawBufferPointer? {
            guard id >= first, Int(id - first) < added.count, added[Int(id - first)].id == id else { return nil }
            return added[Int(id - first)].bytes
        }
        var seen: Set<ShellTextKey> = []
        var sizes: [ShellTextSize] = []
        for offset in stride(from: nodes, to: strings, by: nodeSize) {
            let node = output.loadUnaligned(fromByteOffset: offset, as: omni_wire_node.self)
            guard node.kind == ElementKind.label.rawValue else { continue }
            guard !ShellWireDecoder.isShaped(node) else {
                shape(node, text: new(node.text), reserve: new(node.reserve), into: &shaped)
                continue
            }
            let id = node.reserve != 0 ? node.reserve : node.text
            guard let bytes = new(id) else { continue }
            var key = ShellTextKey(id: id, style: ShellWireDecoder.textStyle(node))
            if node.lines > 1, node.max_width > 0 {
                key.width = node.max_width
                key.lines = UInt32(node.lines)
            }
            guard seen.insert(key).inserted else { continue }
            let string = String(decoding: bytes, as: UTF8.self)
            sizes.append(ShellTextSize(key: key, size: ShellTextStyle.measure(
                string, font: font(key.style), style: key.style, width: key.width, lines: node.lines
            )))
        }
        return sizes
    }

    private mutating func shape(
        _ node: omni_wire_node, text: UnsafeRawBufferPointer?, reserve: UnsafeRawBufferPointer?,
        into shaped: inout ShellShapedTexts?
    ) {
        guard text != nil || reserve != nil else { return }
        if shaped == nil { shaped = ShellShapedTexts() }
        let style = ShellWireDecoder.textStyle(node)
        let room = node.max_width > 0 ? node.max_width : .infinity
        let limit = ShellWireDecoder.lineLimit(node)
        let key = ShellTextKey(
            id: node.text, style: style, letterSpacing: node.letter_spacing, lineHeight: node.line_height
        )
        if let text, shaped!.entries[key] == nil {
            shaped!.entries[key] = ShellTextEntry(
                String(decoding: text, as: UTF8.self), font: font(style), key: key, room: room, limit: limit
            )
        }
        let reserved = ShellTextKey(
            id: node.reserve, style: style, letterSpacing: node.letter_spacing, lineHeight: node.line_height,
            width: room, lines: UInt32(limit)
        )
        if let reserve, shaped!.reserved[reserved] == nil {
            shaped!.reserved[reserved] = ShellShapedText.size(
                of: String(decoding: reserve, as: UTF8.self), font: font(style), key: reserved
            )
        }
    }

    private mutating func font(_ style: UInt32) -> CTFont {
        if let font = fonts[style] { return font }
        let font = ShellTextStyle.font(for: style)
        fonts[style] = font
        return font
    }
}

struct ShellMeasureTable {
    var keys: UnsafeMutablePointer<UInt64>
    var widths: UnsafeMutablePointer<Float>
    var heights: UnsafeMutablePointer<Float>
    var mask: Int
    var count: Int
    var owner: Unmanaged<ShellTextStore>?
}

final class ShellTextStore {
    private(set) var strings: [String] = [""]
    let table: UnsafeMutablePointer<ShellMeasureTable>
    private var fonts: [UInt32: CTFont] = [:]
    var wrapped: [ShellTextKey: Size2] = [:]
    var entries: [ShellTextEntry?] = []
    var freeNumbers: [UInt32] = []
    private(set) var prepared: ShellShapedTexts?
    private var motions: [UInt32: ShellMotionRecipe] = [:]

    init() {
        table = .allocate(capacity: 1)
        table.initialize(to: Self.makeTable(capacity: 256))
        table.pointee.owner = Unmanaged.passUnretained(self)
    }

    deinit {
        Self.release(table.pointee)
        table.deinitialize(count: 1)
        table.deallocate()
    }

    func string(_ id: UInt32) -> String {
        Int(id) < strings.count ? strings[Int(id)] : ""
    }

    func ingest(_ records: [UInt8], count: Int, shaped: ShellShapedTexts? = nil) {
        if let shaped { wrapped.merge(shaped.reserved) { $1 } }
        prepared = shaped
        records.withUnsafeBytes { buffer in
            Self.forEachRecord(in: buffer, count: count) { id, bytes in
                guard id != ShellTextSize.recordID else { return insertSize(bytes) }
                while strings.count <= Int(id) {
                    strings.append("")
                }
                strings[Int(id)] = String(decoding: bytes, as: UTF8.self)
            }
        }
    }

    static func forEachRecord(
        in records: UnsafeRawBufferPointer, count: Int, _ body: (UInt32, UnsafeRawBufferPointer) -> Void
    ) {
        var offset = 0
        for _ in 0 ..< count {
            let start = offset + MemoryLayout<omni_wire_string>.size
            guard start <= records.count else { return }
            let record = records.loadUnaligned(fromByteOffset: offset, as: omni_wire_string.self)
            let end = start + Int(record.length)
            guard end <= records.count else { return }
            body(record.id, UnsafeRawBufferPointer(rebasing: records[start ..< end]))
            offset = (end + 3) & ~3
        }
    }

    private func insertSize(_ bytes: UnsafeRawBufferPointer) {
        let key = bytes.loadUnaligned(as: ShellTextKey.self)
        let size = bytes.loadUnaligned(fromByteOffset: MemoryLayout<ShellTextKey>.size, as: Size2.self)
        if key.lines > 1 { wrapped[key] = size } else { insert(key: Self.key(key.id, key.style), size: size) }
    }

    func font(_ style: UInt32) -> CTFont {
        if let font = fonts[style] { return font }
        let font = ShellTextStyle.font(for: style)
        fonts[style] = font
        return font
    }

    func motion(_ id: UInt32) -> ShellMotionRecipe {
        if let motion = motions[id] { return motion }
        let motion = ShellMotionRecipe(string(id))
        motions[id] = motion
        return motion
    }

    func measureMiss(_ id: UInt32, style: UInt32) -> Size2 {
        let size = ShellTextStyle.measure(string(id), font: font(style), style: style)
        insert(key: Self.key(id, style), size: size)
        return size
    }

    func measureWrapped(_ id: UInt32, style: UInt32, width: Float, lines: UInt8) -> Size2 {
        let key = ShellTextKey(id: id, style: style, width: width, lines: UInt32(lines))
        if let size = wrapped[key] {
            return size
        }
        let size = ShellTextStyle.measure(string(id), font: font(style), style: style, width: width, lines: lines)
        wrapped[key] = size
        return size
    }

    static func key(_ id: UInt32, _ style: UInt32) -> UInt64 {
        (UInt64(id) << 32) | UInt64(style)
    }

    static func slot(_ key: UInt64, mask: Int) -> Int {
        Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> 32) & mask
    }

    private func insert(key: UInt64, size: Size2) {
        if (table.pointee.count + 1) * 2 > table.pointee.mask {
            grow()
        }
        let mask = table.pointee.mask
        var slot = Self.slot(key, mask: mask)
        while table.pointee.keys[slot] != 0 {
            if table.pointee.keys[slot] == key { return }
            slot = (slot + 1) & mask
        }
        table.pointee.keys[slot] = key
        table.pointee.widths[slot] = size.width
        table.pointee.heights[slot] = size.height
        table.pointee.count += 1
    }

    private func grow() {
        let old = table.pointee
        var next = Self.makeTable(capacity: (old.mask + 1) * 2)
        next.owner = old.owner
        for index in 0 ... old.mask where old.keys[index] != 0 {
            var slot = Self.slot(old.keys[index], mask: next.mask)
            while next.keys[slot] != 0 {
                slot = (slot + 1) & next.mask
            }
            next.keys[slot] = old.keys[index]
            next.widths[slot] = old.widths[index]
            next.heights[slot] = old.heights[index]
            next.count += 1
        }
        table.pointee = next
        Self.release(old)
    }

    private static func makeTable(capacity: Int) -> ShellMeasureTable {
        let keys = UnsafeMutablePointer<UInt64>.allocate(capacity: capacity)
        keys.initialize(repeating: 0, count: capacity)
        let widths = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        widths.initialize(repeating: 0, count: capacity)
        let heights = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        heights.initialize(repeating: 0, count: capacity)
        return ShellMeasureTable(keys: keys, widths: widths, heights: heights, mask: capacity - 1, count: 0, owner: nil)
    }

    private static func release(_ table: ShellMeasureTable) {
        table.keys.deallocate()
        table.widths.deallocate()
        table.heights.deallocate()
    }
}

let shellMeasureText: MeasureText = { context, text, style, maxWidth, lines, width, height in
    guard let table = context?.assumingMemoryBound(to: ShellMeasureTable.self) else { return }
    if lines > 1, maxWidth > 0, let owner = table.pointee.owner {
        let size = owner.takeUnretainedValue().measureWrapped(text, style: style, width: maxWidth, lines: lines)
        width.pointee = size.width
        height.pointee = size.height
        return
    }
    let key = ShellTextStore.key(text, style)
    let mask = table.pointee.mask
    var slot = ShellTextStore.slot(key, mask: mask)
    while table.pointee.keys[slot] != 0 {
        if table.pointee.keys[slot] == key {
            width.pointee = table.pointee.widths[slot]
            height.pointee = table.pointee.heights[slot]
            return
        }
        slot = (slot + 1) & mask
    }
    guard let owner = table.pointee.owner else { return }
    let size = owner.takeUnretainedValue().measureMiss(text, style: style)
    width.pointee = size.width
    height.pointee = size.height
}
