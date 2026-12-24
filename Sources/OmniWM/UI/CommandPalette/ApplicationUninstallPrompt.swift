// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
enum ApplicationUninstallPrompt {
    @MainActor
    struct Presentation {
        let alert: NSAlert
        let related: [URL]
        let selectionControls: SelectionControls?

        var checkboxes: [NSButton] {
            selectionControls?.checkboxes ?? []
        }

        func selection(for response: NSApplication.ModalResponse) -> Set<URL>? {
            guard response == .alertSecondButtonReturn else { return nil }
            return Set(zip(related, checkboxes).compactMap { url, checkbox in
                checkbox.state == .on ? url : nil
            })
        }
    }

    @MainActor
    final class SelectionControls: NSObject {
        let selectAll = NSButton(title: "Select All", target: nil, action: nil)
        let deselectAll = NSButton(title: "Deselect All", target: nil, action: nil)
        let summary = NSTextField(labelWithString: "")
        var checkboxes: [NSButton] = []

        override init() {
            super.init()
            selectAll.target = self
            selectAll.action = #selector(selectAllItems)
            deselectAll.target = self
            deselectAll.action = #selector(deselectAllItems)
        }

        func updateSummary() {
            let count = checkboxes.count(where: { $0.state == .on })
            summary.stringValue = "\(count) of \(checkboxes.count) selected"
            selectAll.isEnabled = count < checkboxes.count
            deselectAll.isEnabled = count > 0
        }

        @objc private func selectAllItems() {
            setSelection(.on)
        }

        @objc private func deselectAllItems() {
            setSelection(.off)
        }

        @objc func selectionChanged() {
            updateSummary()
        }

        private func setSelection(_ state: NSControl.StateValue) {
            for checkbox in checkboxes {
                checkbox.state = state
            }
            updateSummary()
        }
    }

    static func confirm(_ app: URL, related: [URL], policy: ApplicationUninstaller.CleanupPolicy) -> Set<URL>? {
        let presentation = makePresentation(app, related: related, policy: policy)
        NSApp.activate(ignoringOtherApps: true)
        return presentation.selection(for: presentation.alert.runModal())
    }

    static func makePresentation(
        _ app: URL, related: [URL], policy: ApplicationUninstaller.CleanupPolicy
    ) -> Presentation {
        let related = policy.allowsCleanup ? related : []
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move \(app.lastPathComponent) to the Trash?"
        if policy == .shared {
            alert.informativeText = """
            This app shares its identity with another application. Shared app data will not be moved to Trash \
            and will remain on this Mac.
            """
        } else if policy == .incomplete {
            alert.informativeText = """
            OmniWM couldn't check every installed app for shared data. Only the app will move to Trash. \
            Its Library files will stay on this Mac.
            """
        } else if related.isEmpty {
            let verification = policy == .unverified ? "This app could not be verified. " : ""
            alert.informativeText = verification
                + "No matching Library files were found. Other app data may remain on this Mac."
        } else if policy == .verified {
            alert.informativeText = """
            All related files are selected. They may contain your work and settings. Deselect any you want to keep. \
            Items in Trash can be deleted permanently when the Trash is emptied. Other app data may remain.
            """
        } else {
            alert.informativeText = """
            This app could not be verified. No related files are selected because they may belong to another app \
            or contain your work and settings. Select only files you want to move to Trash. \
            Items in Trash can be deleted permanently when the Trash is emptied. Other app data may remain.
            """
        }
        let cancel = alert.addButton(withTitle: "Cancel")
        let trash = alert.addButton(withTitle: "Move to Trash")
        trash.hasDestructiveAction = true
        trash.keyEquivalent = ""
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell

        let (accessory, controls) = makeAccessory(app, related: related, selectAll: policy == .verified)
        alert.accessoryView = accessory
        return Presentation(alert: alert, related: related, selectionControls: controls)
    }

    private static func addPath(_ app: URL, to accessory: NSView, y: CGFloat, height: CGFloat) {
        let width = accessory.bounds.width
        let pathScroll = NSScrollView(frame: NSRect(x: 0, y: y, width: width, height: height))
        pathScroll.hasVerticalScroller = true
        pathScroll.borderType = .bezelBorder
        let pathView = NSTextView(frame: NSRect(x: 0, y: 0, width: width - 16, height: height))
        pathView.string = app.path
        pathView.isEditable = false
        pathView.isSelectable = true
        pathView.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathView.isVerticallyResizable = true
        pathView.textContainer?.containerSize = NSSize(width: width - 16, height: .greatestFiniteMagnitude)
        pathView.textContainer?.widthTracksTextView = true
        pathScroll.documentView = pathView
        accessory.addSubview(pathScroll)
    }

    private static func makeAccessory(
        _ app: URL, related: [URL], selectAll: Bool
    ) -> (NSView, SelectionControls?) {
        let width: CGFloat = 460
        let pathHeight: CGFloat = 56
        let rowHeight: CGFloat = 24
        let listHeight = min(CGFloat(related.count) * rowHeight, 192)
        let extraHeight: CGFloat = related.isEmpty ? 0 : 57 + listHeight
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 22 + pathHeight + extraHeight))

        let pathLabel = NSTextField(labelWithString: "Application path:")
        pathLabel.frame = NSRect(x: 0, y: accessory.bounds.height - 20, width: width, height: 20)
        accessory.addSubview(pathLabel)

        addPath(app, to: accessory, y: extraHeight, height: pathHeight)

        guard !related.isEmpty else { return (accessory, nil) }
        let selectionControls = SelectionControls()
        let label = NSTextField(labelWithString: "Also move selected related files to Trash:")
        label.frame = NSRect(x: 0, y: listHeight + 35, width: width, height: 20)
        accessory.addSubview(label)
        selectionControls.selectAll.frame = NSRect(x: 0, y: listHeight + 3, width: 90, height: 26)
        selectionControls.deselectAll.frame = NSRect(x: 94, y: listHeight + 3, width: 100, height: 26)
        selectionControls.summary.frame = NSRect(x: 204, y: listHeight + 6, width: 240, height: 20)
        accessory.addSubview(selectionControls.selectAll)
        accessory.addSubview(selectionControls.deselectAll)
        accessory.addSubview(selectionControls.summary)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: listHeight))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let documentHeight = CGFloat(related.count) * rowHeight
        let document = NSView(frame: NSRect(x: 0, y: 0, width: width - 16, height: documentHeight))
        for (index, url) in related.enumerated() {
            let checkbox = NSButton(
                checkboxWithTitle: url.path, target: selectionControls,
                action: #selector(SelectionControls.selectionChanged)
            )
            checkbox.frame = NSRect(
                x: 0, y: documentHeight - CGFloat(index + 1) * rowHeight, width: width - 16, height: rowHeight
            )
            checkbox.cell?.lineBreakMode = .byTruncatingMiddle
            checkbox.toolTip = url.path
            checkbox.state = selectAll ? .on : .off
            document.addSubview(checkbox)
            selectionControls.checkboxes.append(checkbox)
        }
        selectionControls.updateSummary()
        scroll.documentView = document
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, documentHeight - listHeight)))
        accessory.addSubview(scroll)
        return (accessory, selectionControls)
    }
}
