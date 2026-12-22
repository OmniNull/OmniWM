// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum ApplicationUninstallPrompt {
    @MainActor
    struct Presentation {
        let alert: NSAlert
        let related: [URL]
        let checkboxes: [NSButton]

        func selection(for response: NSApplication.ModalResponse) -> Set<URL>? {
            guard response == .alertSecondButtonReturn else { return nil }
            return Set(zip(related, checkboxes).compactMap { url, checkbox in
                checkbox.state == .on ? url : nil
            })
        }
    }

    static func confirm(_ app: URL, related: [URL]) -> Set<URL>? {
        let presentation = makePresentation(app, related: related)
        NSApp.activate(ignoringOtherApps: true)
        return presentation.selection(for: presentation.alert.runModal())
    }

    static func makePresentation(_ app: URL, related: [URL]) -> Presentation {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move \(app.lastPathComponent) to the Trash?"
        alert.informativeText = related.isEmpty
            ? "No matching Library files were found. Other app data may remain on this Mac."
            : "Related files can contain your work and settings. Leave them unchecked to keep them."
        let cancel = alert.addButton(withTitle: "Cancel")
        let trash = alert.addButton(withTitle: "Move to Trash")
        trash.hasDestructiveAction = true
        trash.keyEquivalent = ""
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell

        let (accessory, checkboxes) = makeAccessory(app, related: related)
        alert.accessoryView = accessory
        return Presentation(alert: alert, related: related, checkboxes: checkboxes)
    }

    private static func makeAccessory(_ app: URL, related: [URL]) -> (NSView, [NSButton]) {
        let width: CGFloat = 460
        let pathHeight: CGFloat = 56
        let rowHeight: CGFloat = 24
        let listHeight = min(CGFloat(related.count) * rowHeight, 192)
        let extraHeight: CGFloat = related.isEmpty ? 0 : 25 + listHeight
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 22 + pathHeight + extraHeight))

        let pathLabel = NSTextField(labelWithString: "Application path:")
        pathLabel.frame = NSRect(x: 0, y: accessory.bounds.height - 20, width: width, height: 20)
        accessory.addSubview(pathLabel)

        let pathScroll = NSScrollView(frame: NSRect(x: 0, y: extraHeight, width: width, height: pathHeight))
        pathScroll.hasVerticalScroller = true
        pathScroll.borderType = .bezelBorder
        let pathView = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 16, height: pathHeight))
        pathView.string = app.path
        pathView.isEditable = false
        pathView.isSelectable = true
        pathView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathView.isVerticallyResizable = true
        pathView.textContainer?.containerSize = NSSize(width: width - 16, height: .greatestFiniteMagnitude)
        pathView.textContainer?.widthTracksTextView = true
        pathScroll.documentView = pathView
        accessory.addSubview(pathScroll)

        var checkboxes: [NSButton] = []
        if !related.isEmpty {
            let label = NSTextField(labelWithString: "Also move selected related files to Trash:")
            label.frame = NSRect(x: 0, y: listHeight + 3, width: width, height: 20)
            accessory.addSubview(label)
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: listHeight))
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            let documentHeight = CGFloat(related.count) * rowHeight
            let document = NSView(frame: NSRect(x: 0, y: 0, width: width - 16, height: documentHeight))
            for (index, url) in related.enumerated() {
                let checkbox = NSButton(checkboxWithTitle: url.path, target: nil, action: nil)
                checkbox.frame = NSRect(
                    x: 0, y: documentHeight - CGFloat(index + 1) * rowHeight, width: width - 16, height: rowHeight
                )
                checkbox.cell?.lineBreakMode = .byTruncatingMiddle
                checkbox.toolTip = url.path
                checkbox.state = .off
                document.addSubview(checkbox)
                checkboxes.append(checkbox)
            }
            scroll.documentView = document
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, documentHeight - listHeight)))
            accessory.addSubview(scroll)
        }
        return (accessory, checkboxes)
    }
}
