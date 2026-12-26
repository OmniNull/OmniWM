// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import OmniWMShellCore

struct ShellShapedTexts: Sendable {
    var entries: [ShellTextKey: ShellTextEntry] = [:]
    var reserved: [ShellTextKey: Size2] = [:]

    mutating func merge(_ next: ShellShapedTexts) {
        entries.merge(next.entries) { $1 }
        reserved.merge(next.reserved) { $1 }
    }
}

extension ShellTextStore {
    func shape(
        _ key: ShellTextKey, number: UnsafeMutablePointer<UInt32>?, room: Float, limit: UInt8
    ) -> Size2 {
        guard let number else { return reservedSize(key, room: room, limit: limit) }
        if number.pointee == 0 { number.pointee = newNumber() }
        return fit(&entries[Int(number.pointee) - 1], to: key, in: room, limit: limit)
    }

    private func fit(_ entry: inout ShellTextEntry?, to key: ShellTextKey, in room: Float, limit: UInt8) -> Size2 {
        if entry?.key != key { entry = newEntry(key, room: room, limit: limit) }
        return entry!.fit(in: room, limit: limit)
    }

    private func newEntry(_ key: ShellTextKey, room: Float, limit: UInt8) -> ShellTextEntry {
        prepared?.entries[key]
            ?? ShellTextEntry(string(key.id), font: font(key.style), key: key, room: room, limit: limit)
    }

    func release(_ number: UInt32) {
        entries[Int(number) - 1] = nil
        freeNumbers.append(number)
    }

    func picture(_ number: UInt32, of content: Content, in room: Float, redraws: Bool = false) -> ShellTextPicture? {
        guard number > 0 else {
            var unmeasured = newEntry(ShellTextKey(
                id: content.text, style: content.style, letterSpacing: content.letterSpacing,
                lineHeight: content.lineHeight
            ), room: room, limit: content.lines)
            return unmeasured.picture(of: content, in: room, redraws: redraws)
        }
        return entries[Int(number) - 1]!.picture(of: content, in: room, redraws: redraws)
    }

    private func newNumber() -> UInt32 {
        if let number = freeNumbers.popLast() { return number }
        entries.append(nil)
        return UInt32(entries.count)
    }

    private func reservedSize(_ key: ShellTextKey, room: Float, limit: UInt8) -> Size2 {
        var key = key
        key.width = room
        key.lines = UInt32(limit)
        if let size = wrapped[key] { return size }
        let size = ShellShapedText.size(of: string(key.id), font: font(key.style), key: key)
        wrapped[key] = size
        return size
    }
}

let shellShapeText: ShapeText = {
    context, number, text, style, letterSpacing, lineHeight, room, limit, width, height in
    guard let owner = context?.assumingMemoryBound(to: ShellMeasureTable.self).pointee.owner else { return }
    let key = ShellTextKey(id: text, style: style, letterSpacing: letterSpacing, lineHeight: lineHeight)
    let size = owner._withUnsafeGuaranteedRef { $0.shape(key, number: number, room: room, limit: limit) }
    width.pointee = size.width
    height.pointee = size.height
}
