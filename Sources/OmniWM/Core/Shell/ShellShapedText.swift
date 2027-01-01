// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreText
import Foundation
import OmniWMScriptHost
import OmniWMShellCore

struct ShellTextLayout: Sendable {
    fileprivate(set) var limit: Int?
    fileprivate(set) var starts: [Int] = []
    fileprivate(set) var cut = false
    fileprivate(set) var size = Size2(width: 0, height: 0)
    fileprivate(set) var rooms = 0.0 ... 0.0

    func holds(in room: Double, limit: Int) -> Bool {
        limit == self.limit && rooms.contains(room)
    }

    func looks(like other: ShellTextLayout) -> Bool {
        limit == other.limit && cut == other.cut && starts == other.starts && (!cut || rooms == other.rooms)
    }
}

struct ShellTextLine {
    let line: CTLine
    let width: Double
    let ascent: CGFloat
    let descent: CGFloat

    init(_ line: CTLine, letterSpacing: Double = 0) {
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let visible = CTLineGetTypographicBounds(line, &ascent, &descent, nil) - CTLineGetTrailingWhitespaceWidth(line)
        self.line = line
        width = visible > 0 ? visible - min(letterSpacing, 0) : 0
        self.ascent = ascent
        self.descent = descent
    }
}

final class ShellShapedText: @unchecked Sendable {
    struct Rows {
        let height: CGFloat
        let baseline: CGFloat
        let distance: CGFloat
    }

    let lineHeight: CGFloat
    let typesetter: CTTypesetter
    private(set) lazy var drawingTypesetter = CTTypesetterCreateWithAttributedString(
        Self.attributed(string, font: font, letterSpacing: letterSpacing)
    )
    private let string: String
    private let letterSpacing: Double
    private let turned: Bool
    private let font: CTFont
    private let length: Int
    private let breaks: Bool
    private let fullWidth: Double
    private let visibleWidth: Double
    private let lineAscent: CGFloat
    private let lineDescent: CGFloat

    init(_ string: String, font: CTFont, key: ShellTextKey) {
        lineHeight = CGFloat(key.lineHeight) / 100
        letterSpacing = Double(key.letterSpacing) / 100
        turned = key.style & OMNI_STYLE_QUARTER != 0
        self.string = string
        self.font = font
        let text = Self.attributed(string, font: font, letterSpacing: letterSpacing)
        length = text.length
        typesetter = CTTypesetterCreateWithAttributedString(text)
        breaks = CTTypesetterSuggestLineBreak(typesetter, 0, .infinity) < length
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: length))
        let measured = ShellTextLine(line, letterSpacing: letterSpacing)
        fullWidth = length > 0 ? max(0, CTLineGetTypographicBounds(line, nil, nil, nil) - letterSpacing) : 0
        visibleWidth = measured.width
        lineAscent = measured.ascent
        lineDescent = measured.descent
    }

    static func size(of string: String, font: CTFont, key: ShellTextKey) -> Size2 {
        var layout = ShellTextLayout()
        ShellShapedText(string, font: font, key: key).fit(&layout, in: Double(key.width), limit: Int(key.lines))
        return layout.size
    }

    func fit(_ layout: inout ShellTextLayout, in room: Double, limit: Int) {
        if visibleWidth <= room, limit == 1 || !breaks {
            layout = ShellTextLayout(
                limit: limit, size: size(lines: 1, limit: limit, width: visibleWidth.rounded(.up)),
                rooms: visibleWidth ... .infinity
            )
            return
        }
        let (moved, cut) = breakLines(in: room, limit: limit, into: &layout.starts)
        guard moved || cut || layout.cut || limit != layout.limit else {
            layout.rooms = min(layout.rooms.lowerBound, room) ... max(layout.rooms.upperBound, room)
            return
        }
        let widest = cut ? room : (0 ... layout.starts.count).reduce(0) {
            max($0, line($1, of: layout.starts, in: typesetter).width)
        }
        layout.limit = limit
        layout.cut = cut
        layout.size = size(
            lines: layout.starts.count + 1, limit: limit, width: cut ? room : widest.rounded(.up)
        )
        layout.rooms = min(widest, room) ... room
    }

    func drawnLines(_ layout: ShellTextLayout) -> [ShellTextLine] {
        dispatchPrecondition(condition: .onQueue(ShellLayerScene.engineQueue))
        guard length > 0, layout.rooms.upperBound > 0 else { return [] }
        return (0 ... layout.starts.count).map { index in
            let line = line(index, of: layout.starts, in: drawingTypesetter)
            guard layout.cut, index == layout.starts.count else { return line }
            let ellipsis = CTLineCreateWithAttributedString(Self.attributed("…", font: font, letterSpacing: 0))
            let room = layout.rooms.upperBound - max(letterSpacing, 0)
            return ShellTextLine(CTLineCreateTruncatedLine(line.line, room, .end, ellipsis) ?? ellipsis)
        }
    }

    func rows(_ count: Int, limit: Int?, ascent: CGFloat, descent: CGFloat) -> Rows {
        guard limit != 1 || lineHeight > 0 else {
            return Rows(height: ascent + descent, baseline: descent, distance: 0)
        }
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        guard lineHeight == 0 else {
            let height = CGFloat(count) * lineHeight
            return Rows(height: height, baseline: height - (lineHeight + ascent - descent) / 2, distance: lineHeight)
        }
        let distance = ascent + descent + CTFontGetLeading(font)
        let height = (CGFloat(count - 1) * distance + ascent + descent).rounded(.up)
        return Rows(height: height, baseline: height - ascent, distance: distance)
    }

    private func breakLines(in room: Double, limit: Int, into starts: inout [Int]) -> (moved: Bool, cut: Bool) {
        var moved = false
        var count = 0
        var start = 0
        while true {
            let next = start + max(1, CTTypesetterSuggestLineBreak(typesetter, start, room))
            guard next < length, count + 1 != limit else {
                if count < starts.count {
                    starts.removeSubrange(count...)
                    moved = true
                }
                return (moved, next < length && (!breaks || line(count, of: starts, in: typesetter).width > room))
            }
            if count == starts.count || starts[count] != next {
                starts.replaceSubrange(count..., with: CollectionOfOne(next))
                moved = true
            }
            count += 1
            start = next
        }
    }

    private func size(lines: Int, limit: Int, width: Double) -> Size2 {
        guard length > 0 else { return Size2(width: 0, height: 0) }
        let height = rows(lines, limit: limit, ascent: lineAscent, descent: lineDescent).height
        let across = Float(limit == 1 ? fullWidth.rounded(.up) : width)
        let down = Float(lineHeight > 0 ? height : height.rounded(.up))
        return turned ? Size2(width: down, height: across) : Size2(width: across, height: down)
    }

    private func line(_ index: Int, of starts: [Int], in typesetter: CTTypesetter) -> ShellTextLine {
        let start = index == 0 ? 0 : starts[index - 1]
        let end = index < starts.count ? starts[index] : length
        return ShellTextLine(
            CTTypesetterCreateLine(typesetter, CFRange(location: start, length: end - start)),
            letterSpacing: letterSpacing
        )
    }

    private static func attributed(_ string: String, font: CTFont, letterSpacing: Double) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            NSAttributedString.Key(kCTTrackingAttributeName as String): letterSpacing
        ])
    }
}

struct ShellTextPicture: Sendable {
    let text: ShellShapedText
    let layout: ShellTextLayout
}

struct ShellTextEntry: Sendable {
    private struct Drawn {
        let layout: ShellTextLayout
        let color: Color
        let fontSmoothing: Bool
    }

    let key: ShellTextKey
    let text: ShellShapedText
    private(set) var layout: ShellTextLayout
    private var drawn: Drawn?

    init(_ string: String, font: CTFont, key: ShellTextKey, room: Float, limit: UInt8) {
        self.key = key
        text = ShellShapedText(string, font: font, key: key)
        layout = ShellTextLayout()
        text.fit(&layout, in: Double(room), limit: Int(limit))
    }

    @discardableResult
    mutating func fit(in room: Float, limit: UInt8) -> Size2 {
        if !layout.holds(in: Double(room), limit: Int(limit)) {
            text.fit(&layout, in: Double(room), limit: Int(limit))
        }
        return layout.size
    }

    mutating func picture(of content: Content, in room: Float, redraws: Bool) -> ShellTextPicture? {
        fit(in: room, limit: content.lines)
        if !redraws {
            guard drawn?.color != content.color || drawn?.fontSmoothing != content.fontSmoothing
                || !layout.looks(like: drawn!.layout) else { return nil }
            drawn = Drawn(layout: layout, color: content.color, fontSmoothing: content.fontSmoothing)
        }
        return ShellTextPicture(text: text, layout: layout)
    }
}
