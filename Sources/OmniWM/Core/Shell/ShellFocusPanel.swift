// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
class ShellFocusPanel: NSPanel {
    private var openSpots: [CGPoint] = []
    var acceptsDeclaredFocus = false
    private(set) var isResigningKey = false
    var onBlur: (() -> Void)?
    var hasOwnedChildPresentation: (() -> Bool)?

    override var canBecomeKey: Bool {
        acceptsDeclaredFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        clickableRegionsDidChange()
    }

    var clickableRegions: [CGRect] {
        [frame]
    }

    func clickableRegionsDidChange() {
        if !openSpots.isEmpty { updateEventShape() }
    }

    func openSpot(at point: CGPoint) {
        openSpots.append(point)
        updateEventShape()
    }

    func closeSpot(at point: CGPoint) {
        guard let index = openSpots.firstIndex(of: point) else { return }
        openSpots.remove(at: index)
        updateEventShape()
    }

    var eventShape: [CGRect]? {
        guard !openSpots.isEmpty else { return nil }
        let frame = frame
        return openSpots.reduce(clickableRegions) { regions, spot in
            regions.flatMap { $0.cuttingOut(MousePassThrough.spot(at: spot)) }
        }.map { CGRect(x: $0.minX - frame.minX, y: frame.maxY - $0.maxY, width: $0.width, height: $0.height) }
    }

    private func updateEventShape() {
        guard let window = UInt32(exactly: windowNumber), window != 0 else { return }
        let applied = SkyLight.shared.setWindowEventShape(window, eventShape)
        MouseTrace.record("pass.shape spots=\(openSpots.count) applied=\(applied) win=\(windowNumber)")
    }

    override func resignKey() {
        isResigningKey = true
        super.resignKey()
        onBlur?()
        isResigningKey = false
    }
}
