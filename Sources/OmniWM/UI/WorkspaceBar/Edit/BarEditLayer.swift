// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

@MainActor
final class BarEditLayer {
    @MainActor struct Cover {
        let view: BarEditOverlay
        let panel: NoticePanel

        init(view: BarEditOverlay, panel: NoticePanel) {
            self.view = view
            self.panel = panel
            panel.isMovable = false
            panel.ignoresMouseEvents = false
            panel.allowsToolTipsWhenApplicationIsInactive = true
            panel.hasShadow = false
            panel.contentView = view
        }
    }

    let monitor: Monitor.ID
    let editor: BarEditor
    let registry: OwnedWindowRegistry
    private(set) var covers: [Cover] = []
    private(set) var display = CGRect.zero
    var idle = BarEditIdle()
    var drag: BarEditDrag?
    var landing: BarEditCard?
    var strip: BarEditStrip?
    var onReattach: (() -> Void)?
    private var deferred: (instance: WorkspaceBarInstance, edge: PopupAttachment.Edge)?
    private var arrangement: BarEditArrangement
    private var marks: BarEditMarks?

    init(monitor: Monitor.ID, editor: BarEditor, registry: OwnedWindowRegistry) {
        self.monitor = monitor
        self.editor = editor
        self.registry = registry
        arrangement = BarEditArrangement(editor.order)
        SkyLight.setsCursorInBackground(true)
        editor.onInsert = { [weak self] name, image in
            guard let self else { return }
            arrange(lifted: name, picture: image)
            project()
        }
        observe()
    }

    func sync(_ instance: WorkspaceBarInstance, edge: PopupAttachment.Edge) {
        if drag != nil {
            deferred = (instance, edge)
            return
        }
        display = instance.monitor.frame
        let primary = instance.primary
        let secondary = instance.secondary
        let split = secondary?.panel.isVisible == true
        guard primary.panel.isVisible else {
            detach()
            return
        }
        defer { project() }
        if covers.count == (split ? 2 : 1),
           matches(covers[0], primary, edge: edge),
           !split || matches(covers[1], secondary, edge: edge)
        {
            for cover in covers {
                if let level = cover.view.island?.panel.level, cover.panel.level != level { cover.panel.level = level }
            }
            return
        }
        detach()
        attach(primary, edge: edge, lanes: instance.lanes(of: primary))
        if split, let secondary { attach(secondary, edge: edge, lanes: instance.lanes(of: secondary)) }
        onReattach?()
    }

    private func matches(_ cover: Cover, _ island: WorkspaceBarIslandPanel?, edge: PopupAttachment.Edge) -> Bool {
        guard let island else { return false }
        return cover.view.island === island && cover.view.axis.bar == island.panel.frame
            && cover.view.axis.edge == edge && cover.view.notch == BarEditOverlay.notch(in: island)
    }

    private func attach(_ island: WorkspaceBarIslandPanel, edge: PopupAttachment.Edge, lanes: [ShellLane]) {
        let view = BarEditOverlay(island: island, edge: edge, lanes: lanes)
        let parent = island.panel
        let panel = NoticePanel(
            contentRect: view.screenFrame, registry: registry, surfaceID: "workspace-bar-edit-cover-\(covers.count)"
        )
        panel.level = parent.level
        panel.collectionBehavior = parent.collectionBehavior
        view.owner = self
        (island.hostingView as? WorkspaceBarHostingView)?.editOverlay = view
        view.visitClips { clip in
            let surface = (clip.content as? ShellSurfaceView)?.surface
            surface?.cancelInput()
            surface?.hideTooltip()
        }
        covers.append(Cover(view: view, panel: panel))
        parent.addChildWindow(panel, ordered: .above)
    }

    private func observe() {
        let next = BarEditMarks.read(editor) { [weak self] in
            guard let self, marks != nil else { return }
            observe()
        }
        let old = marks
        marks = next
        guard let old else { return }
        let changed = arrangement.order != next.order
        if drag == nil {
            if changed { arrange() }
            if changed || (arrangement.pending && !editor.isSavingOrder) { project() }
        }
        if changed || old != next { redraw() }
    }

    func redraw() {
        for cover in covers { cover.view.needsDisplay = true }
    }

    private func arrange(lifted: String? = nil, picture: NSImage? = nil) {
        arrangement.change(
            to: editor.order, editor: editor, split: covers.first?.view.island?.slice == .active,
            lifted: lifted, picture: picture
        )
    }

    func resume(lifted: String?, picture: NSImage?) {
        arrange(lifted: lifted, picture: picture)
        if !arrangement.pending {
            for cover in covers {
                if let view = cover.view.island?.hostingView,
                   view.rootView.editGap != nil { view.rootView.editGap = nil }
            }
        }
        if let deferred {
            self.deferred = nil
            sync(deferred.instance, edge: deferred.edge)
        } else { project() }
        redraw()
    }

    private func project() {
        guard arrangement.pending else { return }
        let host = editor.desktop.controller.workspaceBarManager.shellHost
        var caughtUp = true
        for cover in covers {
            guard let island = cover.view.island else { continue }
            let view = island.hostingView
            let gap = arrangement.projection(
                slots: view.rootView.model.content.shellWidgets, slice: island.slice, monitor: monitor,
                host: host, joinsTrailing: covers.count == 1
            )
            if gap != nil { caughtUp = false }
            if view.rootView.editGap != gap { view.rootView.editGap = gap }
        }
        if caughtUp, !editor.isSavingOrder, !covers.isEmpty, let host, BarOrder(host.config) == arrangement.order {
            arrangement.settled()
        }
    }

    func close() {
        marks = nil
        deferred = nil
        strip?.close()
        strip = nil
        if let drag {
            NSEvent.removeMonitor(drag.events)
            drag.card.destroy()
            self.drag = nil
            editor.lift = nil
        }
        landing?.destroy()
        landing = nil
        detach()
        NSCursor.arrow.set()
        SkyLight.setsCursorInBackground(false)
    }

    private func detach() {
        for cover in covers {
            if let view = cover.view.island?.hostingView, view.rootView.editGap != nil { view.rootView.editGap = nil }
            (cover.view.island?.hostingView as? WorkspaceBarHostingView)?.editOverlay = nil
            cover.view.owner = nil
            cover.panel.parent?.removeChildWindow(cover.panel)
            registry.unregister(cover.panel)
            cover.panel.orderOut(nil)
            cover.panel.close()
        }
        covers.removeAll()
    }
}

extension WorkspaceBarInstance {
    func lanes(of island: WorkspaceBarIslandPanel) -> [ShellLane] {
        guard let secondary, secondary.panel.isVisible else { return ShellLane.allCases }
        return island === secondary ? [.trailing] : [.leading, .center]
    }
}

extension WorkspaceBarManager {
    func updateBarEditLayer(_ editor: BarEditor) {
        guard barEditLayer?.monitor != editor.monitor else { return }
        barEditLayer?.close()
        barEditLayer = nil
        guard let controller else { return }
        if let monitor = editor.monitor {
            dragController.cancel()
            hoverPreview?.dismiss()
            barEditLayer = BarEditLayer(monitor: monitor, editor: editor, registry: controller.ownedWindowRegistry)
            syncBarEditLayer()
            barEditLayer?.onReattach = { [weak self, weak editor] in
                guard let self, let editor else { return }
                updateBarEditPanel(editor)
            }
        }
        controller.requestWorkspaceBarRefresh()
    }

    func syncBarEditLayer() {
        guard let layer = barEditLayer else { return }
        guard let instance = barsByMonitor[layer.monitor], let controller else {
            layer.editor.end()
            return
        }
        let resolved = controller.settings.workspaceBar.resolved(for: instance.monitor)
        layer.sync(instance, edge: resolved.position.popupEdge)
    }
}
