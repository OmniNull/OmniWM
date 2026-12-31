// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    var canEditBar: Bool {
        !barsByMonitor.isEmpty
    }

    func editBar(page: BarEditor.Page = .widgets) {
        let pointer = NSEvent.mouseLocation
        let monitors = barsByMonitor.values.map(\.monitor)
        guard let monitor = monitors.first(where: { $0.frame.contains(pointer) })
            ?? monitors.first(where: \.isMain) ?? monitors.first
        else { return }
        editBar(on: monitor.id, page: page)
    }

    func editBar(
        on monitorId: Monitor.ID, page: BarEditor.Page = .widgets, place: BarPlace? = nil, at point: CGPoint? = nil
    ) {
        guard let controller, barsByMonitor[monitorId] != nil else { return }
        let editor = barEditor ?? makeBarEditor(controller)
        barEditor = editor
        editor.begin(on: monitorId, page: page, place: place, at: point)
    }

    func desktopEditor(for controller: WMController) -> ShellDesktopEditor {
        if let sharedDesktopEditor { return sharedDesktopEditor }
        let editor = ShellDesktopEditor(
            configuration: shellConfiguration, settings: controller.settings, controller: controller
        )
        sharedDesktopEditor = editor
        return editor
    }

    private func makeBarEditor(_ controller: WMController) -> BarEditor {
        let editor = BarEditor(desktop: desktopEditor(for: controller))
        editor.confirmation.canPresent = { [weak self] in self?.barEditPanel?.window?.isVisible == true }
        editor.liftOut = { [weak self] name, image, size, point in
            self?.barEditLayer?.beginAdding(name, image: image, size: size, at: point)
        }
        editor.onSessionChange = { [weak self, weak editor] in
            guard let self, let editor else { return }
            updateBarEditLayer(editor)
            updateBarEditPanel(editor)
            shellConfiguration.formulaConfirmation = editor.isEditing
                ? editor.confirmation : editor.desktop.settings.formulaConfirmation
            refreshAutoHide()
        }
        return editor
    }

    func updateBarEditPanel(_ editor: BarEditor) {
        guard let controller, let monitorId = editor.monitor, let instance = barsByMonitor[monitorId]
        else {
            barEditPanel?.close()
            barEditPanel = nil
            return
        }
        let edge = controller.settings.workspaceBar.resolved(for: instance.monitor).position.popupEdge
        let panel = barEditPanel ?? BarEditPanel(
            editor: editor, registry: controller.ownedWindowRegistry, focus: controller.focusPolicyEngine
        )
        barEditPanel = panel
        let bar = PopupAttachment(sourceFrame: instance.primary.panel.frame, edge: edge, alignment: editor.anchor)
        let visible = instance.primary.panel.screen?.visibleFrame ?? instance.monitor.visibleFrame
        let strip = barEditLayer?.preview(on: instance.monitor, beside: bar, visible: visible)
        panel.show(attachment: bar, visibleFrame: strip?.room ?? visible, stripGap: strip?.gap ?? 0)
    }
}
