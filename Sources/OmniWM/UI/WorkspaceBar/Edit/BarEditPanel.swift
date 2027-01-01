// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

@MainActor
final class BarEditPanel {
    private static let surfaceId = "workspace-bar-edit-panel"

    private let editor: BarEditor
    private let registry: OwnedWindowRegistry
    private let focus: FocusPolicyEngine
    private var panel: NonactivatingPanel?

    init(editor: BarEditor, registry: OwnedWindowRegistry, focus: FocusPolicyEngine) {
        self.editor = editor
        self.registry = registry
        self.focus = focus
    }

    var window: NSWindow? {
        panel
    }

    func show(attachment: PopupAttachment, visibleFrame: CGRect, stripGap: CGFloat = 0) {
        let gap = BarEditView.gap + stripGap
        let panel = panel ?? makePanel()
        let isNew = self.panel == nil
        self.panel = panel
        let room = attachment.availableSize(in: visibleFrame, gap: gap)
        let size = CGSize(
            width: min(BarEditView.size.width, room.width), height: min(BarEditView.size.height, room.height)
        )
        let frame = attachment.frame(size: size, visibleFrame: visibleFrame, gap: gap)
        let windowFrame = Self.window(around: frame, edge: attachment.edge)
        if panel.frame != windowFrame { panel.setFrame(windowFrame, display: false) }
        if let host = panel.contentView as? NSHostingView<BarEditView> {
            if host.rootView.room != size || host.rootView.edge != attachment.edge {
                host.rootView = BarEditView(editor: editor, edge: attachment.edge, room: size)
            }
        } else {
            let host = NSHostingView(rootView: BarEditView(editor: editor, edge: attachment.edge, room: size))
            host.sizingOptions = []
            panel.contentView = host
        }
        if isNew {
            registry.register(panel, surfaceId: Self.surfaceId, policy: SurfacePolicy(
                kind: .utility, hitTestPolicy: .interactive, capturePolicy: .included,
                suppressesManagedFocusRecovery: true
            ))
            focus.beginLease(owner: .workspaceBarEdit, reason: "workspace_bar_edit", duration: nil)
        }
        if isNew || !panel.isVisible { panel.makeKeyAndOrderFront(nil) }
    }

    func close() {
        guard let panel else { return }
        panel.orderOut(nil)
        registry.unregister(surfaceId: Self.surfaceId)
        focus.endLease(owner: .workspaceBarEdit)
        panel.contentView = nil
        self.panel = nil
    }

    static func window(around card: CGRect, edge: PopupAttachment.Edge) -> CGRect {
        var frame = card.insetBy(dx: -BarEditView.margin, dy: -BarEditView.margin)
        switch edge {
        case .below: frame.size.height -= BarEditView.margin
        case .above:
            frame.origin.y += BarEditView.margin
            frame.size.height -= BarEditView.margin
        case .left,
             .right: break
        }
        return frame
    }

    private func makePanel() -> NonactivatingPanel {
        let panel = NonactivatingPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.title = "Edit Bar"
        return panel
    }
}
