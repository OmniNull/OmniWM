// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
struct NiriSlideStrip {
    struct Feed {
        let id: UInt32
        let source: AnyObject
        let reservation: PreviewCaptureCoordinator.Reservation
    }

    private struct Slot {
        let token: WindowToken
        let layer: NiriSlideWindowLayer
        var size: CGSize
        var isFloating = false
        var isInView = false
        var wantsFeed = false
        var feed: Feed?
        var hasFailed = false
        var picture: OverviewPreviewFrame?
        var isShown = false
        var shownPass: UInt32 = 0
        var target: CGRect = .null
    }

    nonisolated static let sizeTolerance: CGFloat = 1.5
    static let parkedReveal: CGFloat = 2

    let area: CGRect
    let scale: CGFloat
    let content: CALayer
    private(set) var focused: WindowToken?
    private(set) var isObstructed = true
    private var hasNewColumn = false
    private(set) var hasNewPicture = false
    private var slots: [Slot] = []
    private var pass: UInt32 = 0
    private var lastFeed: UInt32 = 0

    init(area: CGRect, scale: CGFloat, content: CALayer) {
        self.area = area
        self.scale = scale
        self.content = content
    }

    func holds(_ token: WindowToken) -> Bool {
        index(of: token) != nil
    }

    private func index(of token: WindowToken) -> Int? {
        for index in slots.indices where slots[index].token == token { return index }
        return nil
    }

    private func index(ofWindow id: UInt32) -> Int? {
        for index in slots.indices where slots[index].token.windowId == Int(id) { return index }
        return nil
    }

    private func index(ofFeed id: UInt32) -> Int? {
        for index in slots.indices where slots[index].feed?.id == id { return index }
        return nil
    }

    nonisolated static func matches(_ size: CGSize, _ other: CGSize) -> Bool {
        abs(size.width - other.width) <= sizeTolerance && abs(size.height - other.height) <= sizeTolerance
    }

    nonisolated static func pixelSize(of size: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: size.width.rounded(.down) * scale, height: size.height.rounded(.down) * scale)
    }
}

extension NiriSlideStrip {
    mutating func adopt(_ scene: NiriSlideScene, keepingSlide: Bool) {
        for index in slots.indices.reversed() where !scene.holds(slots[index].token) {
            if keepingSlide, !slots[index].target.isNull {
                slots[index].isInView = false
                slots[index].wantsFeed = false
                stopFeed(index)
            } else {
                slots[index].layer.root.removeFromSuperlayer()
                slots.remove(at: index)
            }
        }
        for tile in scene.tiles {
            let index = slot(for: tile.token, size: tile.size)
            slots[index].isFloating = false
            slots[index].isInView = tile.isVisible
            slots[index].wantsFeed = !tile.isTabbed
            resize(index, to: tile.size)
            if tile.isTabbed { stopFeed(index) }
        }
        for token in scene.floating {
            let index = slot(for: token, size: .zero)
            slots[index].isFloating = true
            slots[index].isInView = true
            slots[index].wantsFeed = true
        }
    }

    private mutating func slot(for token: WindowToken, size: CGSize) -> Int {
        if let index = index(of: token) { return index }
        let layer = NiriSlideWindowLayer(size: size, scale: scale)
        layer.root.isHidden = true
        content.addSublayer(layer.root)
        slots.append(Slot(token: token, layer: layer, size: size))
        return slots.count - 1
    }

    private mutating func resize(_ index: Int, to size: CGSize) {
        guard !Self.matches(slots[index].size, size) else { return }
        slots[index].size = size
        slots[index].layer.resize(to: size)
        slots[index].hasFailed = false
        stopFeed(index)
    }

    private mutating func stopFeed(_ index: Int) {
        slots[index].feed = nil
        slots[index].picture = nil
    }

    mutating func startFeeds(_ start: (_ token: WindowToken, _ size: CGSize, _ inView: Bool, _ id: UInt32) -> Feed?) {
        startFeeds(inView: true, start)
        startFeeds(inView: false, start)
    }

    private mutating func startFeeds(
        inView: Bool, _ start: (_ token: WindowToken, _ size: CGSize, _ inView: Bool, _ id: UInt32) -> Feed?
    ) {
        for index in slots.indices
            where slots[index].wantsFeed && slots[index].isInView == inView && slots[index].feed == nil
            && !slots[index].hasFailed && slots[index].size.hasFinitePositiveDimensions()
        {
            lastFeed &+= 1
            slots[index].feed = start(slots[index].token, slots[index].size, inView, lastFeed)
        }
    }

    mutating func accept(_ picture: OverviewPreviewFrame, from feed: UInt32) -> NiriSlideWindowLayer? {
        guard let index = index(ofFeed: feed) else { return nil }
        hasNewPicture = hasNewPicture || slots[index].picture == nil
        slots[index].picture = picture
        return slots[index].isShown ? slots[index].layer : nil
    }

    mutating func lose(_ feed: UInt32) -> Bool {
        guard let index = index(ofFeed: feed) else { return false }
        stopFeed(index)
        slots[index].hasFailed = true
        return slots[index].isShown
    }

    mutating func allowAnotherFeed(ofWindow id: UInt32) {
        guard let index = index(ofWindow: id) else { return }
        slots[index].hasFailed = false
    }

    mutating func removeAll() {
        slots.removeAll()
        content.sublayers = nil
    }

    mutating func arrange(_ windows: [OnScreenWindow]?) -> Bool {
        guard let windows, let tiles = tileRanks(in: windows) else {
            isObstructed = true
            return false
        }
        isObstructed = false
        var isIntact = true
        for index in slots.indices where slots[index].isFloating {
            guard let rank = windows.firstIndex(where: { Int($0.id) == slots[index].token.windowId }) else {
                isIntact = isIntact && !slots[index].isShown
                hide(index)
                slots[index].target = .null
                continue
            }
            guard !tiles.contains(rank) else {
                isObstructed = true
                return false
            }
            let frame = ScreenCoordinateSpace.toAppKit(rect: windows[rank].frame)
            isIntact = isIntact && slots[index].isShown && Self.matches(slots[index].size, frame.size)
            resize(index, to: frame.size)
            move(index, to: frame)
            slots[index].layer.root.zPosition = rank < tiles.lowerBound
                ? CGFloat(windows.count - rank) + 1 : CGFloat(-rank)
        }
        return isIntact
    }

    private func tileRanks(in windows: [OnScreenWindow]) -> Range<Int>? {
        let ownProcess = getpid()
        var ranks = windows.count ..< windows.count
        for (rank, window) in windows.enumerated() {
            if let index = index(ofWindow: window.id) {
                if !slots[index].isFloating { ranks = min(ranks.lowerBound, rank) ..< rank + 1 }
            } else if window.pid != ownProcess {
                return nil
            }
        }
        return ranks
    }
}

extension NiriSlideStrip {
    mutating func canShowAtRest(_ changes: borrowing [LayoutFrameChange]) -> Bool {
        hasNewPicture = false
        return canShow(changes)
    }

    func addPlaces(on panel: UInt32, to shown: inout PicturedWindows.Shown) {
        shown.panels.append(.init(id: panel, area: ScreenCoordinateSpace.toWindowServer(rect: area)))
        for index in slots.indices where slots[index].isShown {
            guard let id = UInt32(exactly: slots[index].token.windowId) else { continue }
            shown.places.append(.init(
                windowId: id, frame: ScreenCoordinateSpace.toWindowServer(rect: slots[index].target),
                height: slots[index].layer.root.zPosition, panel: panel
            ))
        }
    }

    func canShow(_ changes: borrowing [LayoutFrameChange]) -> Bool {
        for change in changes.indices where changes[change].frame.intersects(area) {
            guard let index = index(of: changes[change].token), canShow(index, as: changes[change].frame.size)
            else { return false }
        }
        return true
    }

    private func canShow(_ index: Int, as size: CGSize) -> Bool {
        slots[index].picture != nil && Self.matches(slots[index].size, size)
    }

    var canShowFloating: Bool {
        slots.allSatisfy { !$0.isFloating || $0.target.isNull || $0.picture != nil }
    }

    mutating func begin() {
        for index in slots.indices where slots[index].isFloating && !slots[index].target.isNull { reveal(index) }
    }

    mutating func end() {
        moveFocus(to: nil, focus: nil)
        for index in slots.indices {
            hide(index)
            if !slots[index].isFloating { slots[index].target = .null }
        }
    }

    mutating func draw(_ changes: borrowing [LayoutFrameChange]) -> Bool {
        pass &+= 1
        for change in changes.indices {
            let frame = changes[change].frame
            guard frame.intersects(area) else { continue }
            guard let index = index(of: changes[change].token), canShow(index, as: frame.size) else { return false }
            slots[index].shownPass = pass
            reveal(index)
            move(index, to: frame)
        }
        for index in slots.indices where slots[index].shownPass != pass && !slots[index].isFloating { hide(index) }
        return true
    }

    mutating func takeNewColumn() -> Bool {
        defer { hasNewColumn = false }
        return hasNewColumn
    }

    private mutating func reveal(_ index: Int) {
        guard !slots[index].isShown, let picture = slots[index].picture else { return }
        slots[index].isShown = true
        slots[index].layer.setPicture(picture)
        slots[index].layer.root.isHidden = false
        guard !slots[index].isInView else { return }
        slots[index].isInView = true
        hasNewColumn = true
    }

    private mutating func move(_ index: Int, to frame: CGRect) {
        guard slots[index].target != frame else { return }
        slots[index].target = frame
        slots[index].layer.root.position = CGPoint(x: frame.minX - area.minX, y: frame.minY - area.minY)
    }

    private mutating func hide(_ index: Int) {
        guard slots[index].isShown else { return }
        slots[index].isShown = false
        slots[index].layer.root.isHidden = true
        slots[index].layer.clearPicture()
    }

    mutating func moveFocus(to token: WindowToken?, focus: NiriSlideWindowLayer.Focus?) {
        for index in slots.indices where slots[index].token == focused || slots[index].token == token {
            let isFocused = slots[index].token == token
            slots[index].layer.setFocus(isFocused ? focus : nil)
            if !slots[index].isFloating { slots[index].layer.root.zPosition = isFocused ? 1 : 0 }
        }
        focused = token
    }
}

extension NiriSlideStrip {
    var awaitedWindowIds: Set<UInt32> {
        Set(slots.lazy.filter { !$0.isFloating && !$0.target.isNull }.compactMap { UInt32(exactly: $0.token.windowId) })
    }

    func awaits(_ windowId: UInt32) -> Bool {
        index(ofWindow: windowId).map { !slots[$0].isFloating && !slots[$0].target.isNull } ?? false
    }

    func hasLanded(in windows: [UInt32: WindowServerInfo]) -> Bool {
        slots.allSatisfy { slot in
            guard !slot.isFloating, !slot.target.isNull else { return true }
            guard let id = UInt32(exactly: slot.token.windowId), let window = windows[id] else { return false }
            let frame = ScreenCoordinateSpace.toAppKit(rect: window.frame)
            guard slot.shownPass != pass else {
                return frame.approximatelyEqual(to: slot.target, tolerance: Self.sizeTolerance)
            }
            let remainder = frame.intersection(area)
            return remainder.isNull || min(remainder.width, remainder.height) <= Self.parkedReveal
        }
    }
}
