// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension SurfaceCore {
    static let autoShaderSize: Float = 16

    mutating func measure(slot: Int32) -> Size2 {
        let slotIndex = Int(slot)
        if flags[slotIndex] & flagMeasureDirty == 0 {
            return measured[slotIndex]
        }
        var style = layout[slotIndex]
        if kind[slotIndex] == .glass { style.axis = .overlay }
        flags[slotIndex] &= ~(flagMeasureDirty | flagWraps)
        var size = switch kind[slotIndex] {
        case .label:
            measureText(slotIndex)
        case .group,
             .box,
             .glass:
            measureChildren(of: slotIndex, style: style)
        case .shader:
            Size2(width: Self.autoShaderSize, height: Self.autoShaderSize)
        case .path:
            Size2(
                width: content[slotIndex].params.z > 0 ? content[slotIndex].params.z : Self.autoShaderSize,
                height: content[slotIndex].params.w > 0 ? content[slotIndex].params.w : Self.autoShaderSize
            )
        case .symbol,
             .image,
             .bitmap,
             .progress,
             .slider,
             .shape,
             .input:
            Size2(width: 0, height: 0)
        }
        if content[slotIndex].marquee, content[slotIndex].maxWidth > 0 {
            size.width = Swift.min(size.width, content[slotIndex].maxWidth)
        }
        if style.width >= 0 {
            size.width = style.width
        }
        if style.height >= 0 {
            size.height = style.height
        }
        measured[slotIndex] = size
        fitted[slotIndex] = size
        return size
    }

    mutating func measureText(_ slotIndex: Int) -> Size2 {
        let current = content[slotIndex]
        guard !current.isShaped else { return measureShapedText(slotIndex) }
        let textID = current.reserve != 0 ? current.reserve : current.text
        guard textID != 0, let measureFunction else { return Size2(width: 0, height: 0) }
        var width: Float = 0
        var height: Float = 0
        measureFunction(measureContext, textID, current.style, current.maxWidth, current.lines, &width, &height)
        if current.maxWidth > 0 {
            width = Swift.min(width, current.maxWidth)
        }
        return Size2(width: width, height: height)
    }

    mutating func measureShapedText(_ slotIndex: Int) -> Size2 {
        if content[slotIndex].wraps {
            flags[slotIndex] |= flagWraps
            offered[slotIndex] = .infinity
        }
        return shapeText(slotIndex, room: .infinity)
    }

    mutating func shapeText(_ slotIndex: Int, room: Float) -> Size2 {
        let current = content[slotIndex]
        guard let shapeFunction else { return Size2(width: 0, height: 0) }
        let limit = current.textRoom(in: room)
        var width: Float = 0
        var height: Float = 0
        if current.text != 0 {
            var entry = shaped[slotIndex]
            shapeFunction(
                measureContext, &entry, current.text, current.style, current.letterSpacing, current.lineHeight, limit,
                current.lines, &width, &height
            )
            shaped[slotIndex] = entry
        }
        if current.reserve != 0 {
            shapeFunction(
                measureContext, nil, current.reserve, current.style, current.letterSpacing, current.lineHeight, limit,
                current.lines, &width, &height
            )
        }
        return Size2(width: Swift.min(width, limit), height: height)
    }

    mutating func measureChildren(of slotIndex: Int, style: LayoutStyle) -> Size2 {
        var mainTotal: Float = 0
        var crossMax: Float = 0
        var count = 0
        var childFlags: UInt8 = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            let childSize = measure(slot: child)
            childFlags |= flags[Int(child)]
            switch style.axis {
            case .row:
                mainTotal += childSize.width
                crossMax = Swift.max(crossMax, childSize.height)
            case .column:
                mainTotal += childSize.height
                crossMax = Swift.max(crossMax, childSize.width)
            case .overlay:
                if !fills(Int(child), across: true) {
                    mainTotal = Swift.max(mainTotal, childSize.width)
                }
                if !fills(Int(child), across: false) {
                    crossMax = Swift.max(crossMax, childSize.height)
                }
            }
            count += 1
            child = nextSibling[Int(child)]
        }
        if childFlags & flagWraps != 0 {
            flags[slotIndex] |= flagWraps
            offered[slotIndex] = .nan
        }
        if count > 1, style.axis != .overlay {
            mainTotal += style.gap * Float(count - 1)
        }
        let across = style.padding.left + style.padding.right
        let down = style.padding.top + style.padding.bottom
        return switch style.axis {
        case .row,
             .overlay:
            Size2(width: mainTotal + across, height: crossMax + down)
        case .column:
            Size2(width: crossMax + across, height: mainTotal + down)
        }
    }

    mutating func arrange(slot: Int32, to newFrame: Rect, patches: inout PatchBuffer) {
        let slotIndex = Int(slot)
        let old = frame[slotIndex]
        if old != newFrame {
            frame[slotIndex] = newFrame
            patches.ops.append(.setFrame(handle(slot), newFrame))
        }
        let resized = !(old.width == newFrame.width && old.height == newFrame.height)
        let state = flags[slotIndex]
        guard resized || state & flagLayoutDirty != 0 else { return }
        flags[slotIndex] = state & ~(flagLayoutDirty | flagTextPending)
        if state & flagTextPending != 0
            || (state & flagWraps != 0 && shaped[slotIndex] != 0 && old.width != newFrame.width)
        {
            patches.ops.append(.setShapedText(handle(slot)))
        }
        guard firstChild[slotIndex] >= 0 else { return }
        if layout[slotIndex].axis == .overlay || kind[slotIndex] == .glass {
            arrangeOverlay(slotIndex, in: newFrame, patches: &patches)
        } else {
            arrangeLinear(slotIndex, in: newFrame, patches: &patches)
        }
    }

    mutating func arrangeOverlay(_ slotIndex: Int, in newFrame: Rect, patches: inout PatchBuffer) {
        let padding = layout[slotIndex].padding
        let bleed = slotIndex == Int(root) ? rootBleed : Insets()
        var child = firstChild[slotIndex]
        while child >= 0 {
            var size = fitted[Int(child)]
            let style = layout[Int(child)]
            if givesWay(Int(child), along: .row) {
                size.width = Swift.min(size.width, padding.innerWidth(newFrame.width))
            } else if givesWay(Int(child), along: .column) {
                size.height = Swift.min(size.height, padding.innerHeight(newFrame.height))
            }
            let fillsWidth = fills(Int(child), across: true)
            let fillsHeight = fills(Int(child), across: false)
            let x = Self.aligned(
                style.align & 3, free: newFrame.width - size.width, from: padding.left, to: padding.right
            )
            let y = Self.aligned(
                style.align >> 2 & 3, free: newFrame.height - size.height, from: padding.top, to: padding.bottom
            )
            let childFrame = Rect(
                x: (fillsWidth ? -bleed.left : x) + style.dx,
                y: (fillsHeight ? -bleed.top : y) + style.dy,
                width: fillsWidth ? newFrame.width + bleed.left + bleed.right : size.width,
                height: fillsHeight ? newFrame.height + bleed.top + bleed.bottom : size.height
            )
            arrange(slot: child, to: childFrame, patches: &patches)
            child = nextSibling[Int(child)]
        }
    }

    func fills(_ slotIndex: Int, across horizontal: Bool) -> Bool {
        (kind[slotIndex] == .shader || kind[slotIndex] == .path || kind[slotIndex] == .glass
            || kind[slotIndex] == .shape)
            && (horizontal ? layout[slotIndex].width : layout[slotIndex].height) < 0
            || growsWithRoot(Int32(slotIndex))
    }

    func growsWithRoot(_ slot: Int32) -> Bool {
        rootFillsLimit && slot >= 0 && parent[Int(slot)] == root && layout[Int(slot)].grow > 0
    }

    mutating func clampScroll(_ slotIndex: Int, limit: Float, patches: inout PatchBuffer) {
        scrollLimit[slotIndex] = limit
        guard scrollOffset[slotIndex] > limit else { return }
        scrollOffset[slotIndex] = limit
        patches.ops.append(.setScroll(
            handle(Int32(slotIndex)),
            offset: limit,
            vertical: layout[slotIndex].axis == .column
        ))
    }

    func scrolls(_ slotIndex: Int, along axis: Axis) -> Bool {
        content[slotIndex].scrolls && layout[slotIndex].axis == axis
    }

    func givesWay(_ slotIndex: Int, along axis: Axis) -> Bool {
        layout[slotIndex].axis == axis
            && (content[slotIndex].scrolls || scrollingLength(of: slotIndex, along: axis, sizes: measured) > 0)
    }

    func scrollingLength(of slotIndex: Int, along axis: Axis, sizes: borrowing Slab<Size2>) -> Float {
        var length: Float = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            if scrolls(Int(child), along: axis) {
                length += axis == .row ? sizes[Int(child)].width : sizes[Int(child)].height
            }
            child = nextSibling[Int(child)]
        }
        return length
    }

    static func aligned(_ edge: UInt8, free: Float, from start: Float, to end: Float) -> Float {
        switch edge {
        case 1: start
        case 2: free - end
        default: free / 2 + (start - end) / 2
        }
    }

    struct Line {
        let used: Float
        let free: Float
        let growTotal: Float
        let shrinkable: Float
        let absorbed: Float
    }

    func line(_ slotIndex: Int, style: LayoutStyle, available: Float) -> Line {
        let row = style.axis == .row
        let padding = style.padding
        var used = row ? padding.left + padding.right : padding.top + padding.bottom
        var growTotal: Float = 0
        var count = 0
        var child = firstChild[slotIndex]
        while child >= 0 {
            let size = fitted[Int(child)]
            used += row ? size.width : size.height
            growTotal += layout[Int(child)].grow
            count += 1
            child = nextSibling[Int(child)]
        }
        if count > 1 {
            used += style.gap * Float(count - 1)
        }
        let shrinkable = used > available ? scrollingLength(of: slotIndex, along: style.axis, sizes: fitted) : 0
        return Line(
            used: used,
            free: Swift.max(0, available - used),
            growTotal: growTotal,
            shrinkable: shrinkable,
            absorbed: Swift.min(Swift.max(0, used - available), shrinkable)
        )
    }

    func length(of slotIndex: Int, in line: Line, along axis: Axis) -> Float {
        var length = axis == .row ? fitted[slotIndex].width : fitted[slotIndex].height
        if line.growTotal > 0 {
            length += line.free * layout[slotIndex].grow / line.growTotal
        }
        if line.absorbed > 0, scrolls(slotIndex, along: axis) {
            length -= line.absorbed * length / line.shrinkable
        }
        return length
    }

    mutating func arrangeLinear(_ slotIndex: Int, in newFrame: Rect, patches: inout PatchBuffer) {
        let style = layout[slotIndex]
        let row = style.axis == .row
        let padding = style.padding
        let (crossStart, crossEnd) = row ? (padding.top, padding.bottom) : (padding.left, padding.right)
        let available = row ? newFrame.width : newFrame.height
        let crossAvailable = row ? newFrame.height : newFrame.width
        let crossRoom = row ? padding.innerHeight(newFrame.height) : padding.innerWidth(newFrame.width)
        let line = line(slotIndex, style: style, available: available)
        if content[slotIndex].scrolls {
            clampScroll(slotIndex, limit: Swift.max(0, line.used - line.absorbed - available), patches: &patches)
        }
        var cursor = row ? padding.left : padding.top
        var child = firstChild[slotIndex]
        while child >= 0 {
            let childIndex = Int(child)
            let size = fitted[childIndex]
            let main = length(of: childIndex, in: line, along: style.axis)
            let stretches = style.stretch && (row ? layout[childIndex].height : layout[childIndex].width) < 0
            let cross = stretches ? crossRoom : row ? size.height : size.width
            let crossPosition = Self.aligned(
                style.centerCross && !stretches ? 0 : 1,
                free: crossAvailable - cross, from: crossStart, to: crossEnd
            )
            let childFrame = row
                ? Rect(x: cursor, y: crossPosition, width: main, height: cross)
                : Rect(x: crossPosition, y: cursor, width: cross, height: main)
            arrange(slot: child, to: childFrame, patches: &patches)
            cursor += main + style.gap
            child = nextSibling[childIndex]
        }
    }
}
