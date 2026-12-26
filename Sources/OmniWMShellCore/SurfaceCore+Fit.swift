// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SurfaceCore {
    static let widthRounding: Float = 1.0 / 64

    mutating func fit(slot: Int32, to width: Float) {
        let slotIndex = Int(slot)
        if kind[slotIndex] == .label {
            fitText(slotIndex, to: width)
            return
        }
        fitted[slotIndex].width = width
        guard offered[slotIndex] != width else { return }
        offered[slotIndex] = width
        let style = layout[slotIndex]
        let height = style.axis == .row
            ? fitRow(slotIndex, style: style, to: width)
            : fitColumnOrStack(slotIndex, style: style, to: width)
        if style.height < 0 { fitted[slotIndex].height = height }
    }

    mutating func fitText(_ slotIndex: Int, to width: Float) {
        let natural = measured[slotIndex].width
        let holdsNatural = layout[slotIndex].width < 0 && width > natural - Self.widthRounding
        let room = holdsNatural ? .infinity : width
        fitted[slotIndex].width = holdsNatural ? natural : width
        guard offered[slotIndex] != room else { return }
        offered[slotIndex] = room
        let height = shapeText(slotIndex, room: room).height
        if layout[slotIndex].height < 0 { fitted[slotIndex].height = height }
    }

    mutating func fitColumnOrStack(_ slotIndex: Int, style: LayoutStyle, to width: Float) -> Float {
        let inner = style.padding.innerWidth(width)
        let sums = style.axis == .column
        var height: Float = 0
        var count = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            let childIndex = Int(child)
            if flags[childIndex] & flagWraps != 0 {
                let natural = measured[childIndex].width
                if !sums, fills(childIndex, across: true) {
                    fit(slot: child, to: width)
                } else if layout[childIndex].width >= 0, sums || !givesWay(childIndex, along: .row) {
                    fit(slot: child, to: natural)
                } else {
                    fit(slot: child, to: sums && style.stretch ? inner : Swift.min(natural, inner))
                }
            }
            if sums {
                height += fitted[childIndex].height
            } else if !fills(childIndex, across: false) {
                height = Swift.max(height, fitted[childIndex].height)
            }
            count += 1
            child = nextSibling[childIndex]
        }
        if count > 1, sums {
            height += style.gap * Float(count - 1)
        }
        return height + (style.padding.top + style.padding.bottom)
    }

    mutating func fitRow(_ slotIndex: Int, style: LayoutStyle, to width: Float) -> Float {
        shrinkText(in: slotIndex, style: style, to: width)
        let line = line(slotIndex, style: style, available: width)
        var height: Float = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            let childIndex = Int(child)
            if flags[childIndex] & flagWraps != 0 {
                let beforeGrowing = fitted[childIndex].width
                fit(slot: child, to: length(of: childIndex, in: line, along: .row))
                fitted[childIndex].width = beforeGrowing
            }
            height = Swift.max(height, fitted[childIndex].height)
            child = nextSibling[childIndex]
        }
        return height + (style.padding.top + style.padding.bottom)
    }

    mutating func shrinkText(in slotIndex: Int, style: LayoutStyle, to width: Float) {
        var used: Float = 0
        var flexible: Float = 0
        var count = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            let childIndex = Int(child)
            let natural = measured[childIndex].width
            fitted[childIndex].width = natural
            used += natural
            if shrinks(childIndex) { flexible += natural }
            count += 1
            child = nextSibling[childIndex]
        }
        if count > 1 {
            used += style.gap * Float(count - 1)
        }
        used += style.padding.left + style.padding.right
        let missing = content[slotIndex].scrolls ? 0 : Swift.min(used - width, flexible)
        guard missing > 0 else { return }
        child = firstChild[slotIndex]
        while child >= 0 {
            let childIndex = Int(child)
            if shrinks(childIndex) {
                let natural = measured[childIndex].width
                fitted[childIndex].width = Swift.max(0, natural - missing * natural / flexible)
            }
            child = nextSibling[childIndex]
        }
    }

    func shrinks(_ slotIndex: Int) -> Bool {
        flags[slotIndex] & flagWraps != 0 && layout[slotIndex].width < 0
    }
}
