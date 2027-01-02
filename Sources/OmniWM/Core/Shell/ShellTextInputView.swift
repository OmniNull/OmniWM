// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class ShellInputField: NSTextField {
    weak var owner: ShellTextInput?
    let hint: NSTextField = {
        let hint = NSTextField(labelWithString: "")
        hint.lineBreakMode = .byClipping
        hint.setAccessibilityElement(false)
        return hint
    }()

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override var textColor: NSColor? {
        didSet { if textColor != oldValue { updateCursorColor() } }
    }

    private func updateCursorColor() {
        (currentEditor() as? NSTextView)?.insertionPointColor = owner?.isPinned == true
            ? textColor ?? .labelColor : .textInsertionPointColor
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            updateCursorColor()
            NotificationCenter.default.addObserver(
                self, selector: #selector(selectionChanged), name: NSTextView.didChangeSelectionNotification,
                object: currentEditor()
            )
            owner?.beganEditing()
        }
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
        super.textDidEndEditing(notification)
    }

    @objc private func selectionChanged(_: Notification) {
        owner?.updateHint()
    }

    override func mouseDown(with event: NSEvent) {
        owner?.requestFocus()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        owner?.editCommand(event) == true || super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class ShellInputTextView: NSTextView {
    weak var owner: ShellTextInput?
    var placeholder = "" {
        didSet { if placeholder != oldValue { needsDisplay = true } }
    }

    override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
        true
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { owner?.beganEditing() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { owner?.endedEditing() }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        owner?.requestFocus()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        owner?.editCommand(event) == true || super.performKeyEquivalent(with: event)
    }

    override func unmarkText() {
        super.unmarkText()
        owner?.changed()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let origin = CGPoint(
            x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerInset.height
        )
        (placeholder as NSString).draw(
            at: origin,
            withAttributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor.placeholder(for: textColor ?? .labelColor)
            ]
        )
    }
}

extension NSColor {
    static func placeholder(for text: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var opacity = CGFloat(1)
            appearance.performAsCurrentDrawingAppearance {
                opacity = placeholderTextColor.usingColorSpace(.sRGB)?.alphaComponent ?? opacity
            }
            return text.withAlphaComponent(text.alphaComponent * opacity)
        }
    }
}

@MainActor
final class ShellInputClipView: NSView {
    override var isFlipped: Bool {
        true
    }
}
