// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class WindowSwitcherFooter: NSView {
    private struct Shown: Equatable {
        let look: WindowSwitcherLook
        let total: Int
        let width: CGFloat
        let scale: CGFloat
    }

    @MainActor
    private struct Hint {
        let key: NSAttributedString
        let meaning: NSAttributedString
        let keySize: CGSize
        let meaningSize: CGSize

        init(_ key: String, _ meaning: String, style: WindowSwitcherStyle) {
            self.key = style.label(key, size: 12, weight: .semibold)
            self.meaning = style.label(meaning, size: 13.5)
            keySize = self.key.size()
            meaningSize = self.meaning.size()
        }

        var capWidth: CGFloat {
            max(23, (keySize.width + 13).rounded(.up))
        }

        var width: CGFloat {
            capWidth + 8 + meaningSize.width.rounded(.up)
        }
    }

    static let height: CGFloat = 60
    static let middle: CGFloat = 33
    private static let gap: CGFloat = 24

    private var parts: [CALayer] = []
    private var count: CATextLayer?
    private var shown: Shown?
    private(set) var position = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    static func edge(for look: WindowSwitcherLook) -> CGFloat {
        look == .picture ? 28 : 22
    }

    func forgetStyle() {
        for part in parts { part.removeFromSuperlayer() }
        parts.removeAll()
        count = nil
        shown = nil
    }

    func show(selected index: Int?, of total: Int, look: WindowSwitcherLook, style: WindowSwitcherStyle) {
        let next = Shown(look: look, total: total, width: bounds.width, scale: style.scale)
        if shown != next {
            forgetStyle()
            build(next, style: style)
            shown = next
        }
        position = index.map { "\($0 + 1) of \(total)" } ?? ""
        count?.show(Self.label(position, style: style))
    }

    private static func label(_ position: String, style: WindowSwitcherStyle) -> NSAttributedString {
        style.label(position, size: 14, weight: .semibold)
    }

    private func build(_ shown: Shown, style: WindowSwitcherStyle) {
        let edge = Self.edge(for: shown.look)
        let line = WindowSwitcherStyle.layer()
        line.backgroundColor = style.edge
        line.frame = CGRect(x: edge, y: Self.height - 1, width: shown.width - 2 * edge, height: 1 / style.scale)
        add(line)
        let countWidth = Self.label("\(shown.total) of \(shown.total)", style: style).size().width.rounded(.up) + 1
        let count = style.textLayer()
        count.alignmentMode = .right
        count.frame = CGRect(x: shown.width - edge - countWidth, y: Self.middle - 9, width: countWidth, height: 18)
        add(count)
        self.count = count
        let keys: [(key: String, meaning: String)] = switch shown.look {
        case .picture: [("Tab", "Next window"), ("Shift Tab", "Back"), ("W", "Close window"), ("Escape", "Cancel")]
        case .name: [("W", "Close window")]
        case .place: []
        }
        let hints = keys.map { Hint($0.key, $0.meaning, style: style) }
        var x = shown.look == .picture
            ? edge : count.frame.minX - hints.reduce(0) { $0 + $1.width + Self.gap }
        for hint in hints {
            guard x + hint.width < count.frame.minX else { return }
            add(hint, at: x, style: style)
            x += hint.width + Self.gap
        }
    }

    private func add(_ hint: Hint, at x: CGFloat, style: WindowSwitcherStyle) {
        let box = WindowSwitcherStyle.layer(cornerRadius: 6)
        box.backgroundColor = style.well
        box.borderColor = style.edge
        box.borderWidth = 1 / style.scale
        box.frame = CGRect(x: x, y: Self.middle - 10.5, width: hint.capWidth, height: 21)
        add(box)
        let key = style.textLayer()
        key.show(hint.key)
        key.frame = CGRect(
            x: x + (hint.capWidth - hint.keySize.width) / 2, y: Self.middle - hint.keySize.height / 2,
            width: hint.keySize.width + 1, height: hint.keySize.height
        )
        add(key)
        let meaning = style.textLayer()
        meaning.show(hint.meaning)
        meaning.frame = CGRect(
            x: x + hint.capWidth + 7, y: Self.middle - hint.meaningSize.height / 2,
            width: hint.meaningSize.width.rounded(.up) + 1, height: hint.meaningSize.height
        )
        add(meaning)
    }

    private func add(_ part: CALayer) {
        layer?.addSublayer(part)
        parts.append(part)
    }
}
