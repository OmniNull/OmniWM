// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMScriptHost

extension ShellWidgetHost {
    var drawers: [ShellDrawerConfig] {
        config.drawers
    }

    var toggleNames: [String] {
        let roots = [config.island?.root].compactMap(\.self).filter { widgets[$0]?.declaration.hasTrigger == true }
        return Set(config.drawers.map(\.id) + widgets.values.filter(\.declaration.hasPopout).map(\.name) + roots)
            .sorted()
    }

    func trigger(_ widget: String, name: String, value: String?) -> Bool {
        guard let state = widgets[widget], state.package != nil, state.declaration.hasTrigger,
              let mailbox = state.mailbox, case .enqueued = mailbox.yield(.trigger(name: name, value: value))
        else { return false }
        return true
    }

    var islandDragging: Bool {
        islandWindows.values.contains { $0.surface.manipulation != nil }
    }

    var openDrawer: ShellEdgeHover.Open? {
        if let open = islandDrawer, let spec = config.drawers.first(where: { $0.id == open.id }) {
            let island = islandWindows[open.monitor]
            let regions = island.map { $0.panel.isVisible ? $0.regions : [] } ?? []
            return ShellEdgeHover.Open(
                drawer: spec,
                region: nil,
                islandRegions: regions.map { $0.insetBy(dx: -ShellEdgeDrawer.slop, dy: -ShellEdgeDrawer.slop) }
            )
        }
        guard let drawer, let spec = config.drawers.first(where: { $0.id == drawer.id }) else { return nil }
        return ShellEdgeHover.Open(drawer: spec, region: drawer.holdRegion)
    }

    func toggle(_ name: String, on monitor: Monitor.ID, from click: () -> ShellPopoutOrigin? = { nil }) -> Bool {
        if toggleDrawer(name, on: monitor) { return true }
        guard config.island?.root == name, widgets[name]?.declaration.hasPopout == false else {
            return togglePopout(of: name, on: monitor, from: click)
        }
        return toggleIsland(on: monitor)
    }

    func toggleDrawer(_ id: String, on monitor: Monitor.ID) -> Bool {
        guard let spec = config.drawers.first(where: { $0.id == id }) else { return false }
        if drawer?.id == id || islandDrawer?.id == id {
            closeDrawer()
            return true
        }
        closePopout()
        closeDrawer()
        if spec.island { return openIslandDrawer(id, on: monitor) }
        let members = spec.widgets.compactMap { name -> (state: WidgetState, key: ShellBarKey)? in
            guard let state = widgets[name], state.package != nil, !state.isBarComponent else { return nil }
            let key = state.instances.keys.first { $0.monitor == monitor && bars[$0] != nil } ?? ShellBarKey(
                monitor: monitor
            )
            return (state, key)
        }
        guard !members.isEmpty, let screen = NSScreen.screens.first(where: { $0.displayId == monitor.displayId }) else {
            return false
        }
        let bar = widgets.values.lazy.flatMap(\.instances)
            .first { $0.key.monitor == monitor && $0.key.placement == .bar }?.value.surface?.view
            .window
        let drawer = ShellEdgeDrawer(
            id: id,
            edge: spec.edge,
            chrome: spec.chrome,
            screen: screen,
            area: ShellEdgeDrawer.area(screen.visibleFrame, beside: bar.map(\.frame)),
            resources: resources,
            members: members.map {
                ShellEdgeDrawer.Member(widget: $0.state.name, key: $0.key, directories: folders(of: $0.state))
            }
        ) { [weak self] in
            self?.closeDrawer()
        }
        connectDrawer(drawer, members: members)
        self.drawer = drawer
        for (state, key) in members {
            if bars[key] == nil {
                drawerKeys[state.name] = key
                place(state)
            }
            state.mailbox?.yield(.popout(key, true))
        }
        onPopoutChange()
        return true
    }

    private func connectDrawer(_ drawer: ShellEdgeDrawer, members: [(state: WidgetState, key: ShellBarKey)]) {
        for (section, member) in zip(drawer.sections, members) {
            section.surface.assetFolders = member.state.assetPackages
            section.surface.allowsFlexCommands = true
            connectResourceDrop(
                section.surface,
                key: ShellTreeKey(bar: member.key, view: .popout),
                widget: member.state.name
            )
            connectResourceDrag(
                section.surface,
                key: ShellTreeKey(bar: member.key, view: .popout),
                widget: member.state.name
            )
            let key = member.key
            section.surface.onAction = { [weak self, weak state = member.state, weak surface = section.surface] click in
                guard let self, let state else { return }
                perform(click, view: .popout, key: key, for: state, from: surface)
            }
            connectMenu(section.surface, key: key, state: member.state)
            connectSurfaceFocus(section.surface) { [weak self, weak drawer] in self?.drawer === drawer }
        }
    }

    private func openIslandDrawer(_ id: String, on monitor: Monitor.ID) -> Bool {
        guard islandData[ShellBarKey(monitor: monitor, placement: .island)] != nil else { return false }
        islandDrawer = (id, monitor)
        placeIslandRoot()
        onPopoutChange()
        return true
    }

    private func placeIslandRoot() {
        guard refreshIslandData(), let root = config.island?.root, let state = widgets[root] else { return }
        place(state)
    }

    func closeDrawer(animated: Bool = true) {
        if islandDrawer != nil {
            islandDrawer = nil
            placeIslandRoot()
            onPopoutChange()
        }
        guard let drawer else { return }
        for section in drawer.sections {
            releaseShellFocus(from: section.surface, restore: true)
            section.surface.cancelInput()
        }
        self.drawer = nil
        finishClosingDrawer()
        let finished = drawer.close(animated: animated) { [weak self, weak drawer] in
            guard let self, closingDrawer === drawer else { return }
            closingDrawer = nil
        }
        if !finished {
            closingDrawer = drawer
        }
        for section in drawer.sections {
            let state = widgets[section.widget]
            state?.instances[section.key]?.popoutDeps = 0
            state?.mailbox?.yield(.popout(section.key, false))
        }
        let placed = Array(drawerKeys.keys)
        drawerKeys = [:]
        for name in placed {
            if let state = widgets[name] {
                place(state)
            }
        }
        publishDemand()
        onPopoutChange()
    }

    func runRequests(of delivery: ShellWidgetDelivery, for state: WidgetState) {
        for request in delivery.requests {
            if request.kind == .flexCommand {
                if delivery.failure == nil {
                    deliverFlexCommand(request, for: state, generation: delivery.generation)
                }
                continue
            }
            guard let action = ShellAction(request.text) else {
                report(state, ShellScriptFailure(
                    kind: .runtime,
                    message: "omniwm.run command is not an omniwmctl, shell or volume command"
                ))
                continue
            }
            let forWindowManager = if case .wm = action { true } else { false }
            guard let origin = commandOrigin(for: request, state: state, forWindowManager: forWindowManager) else {
                logCommandFailure(
                    "omniwm.run \"\(request.text)\" failed: source_surface_unavailable",
                    widget: state.name
                )
                continue
            }
            run(action, origin: origin, for: state)
        }
    }

    func deliverFlexCommandsAfterRenderFailure(_ delivery: borrowing ShellWidgetDelivery, for state: WidgetState) {
        for request in delivery.requests where request.kind == .flexCommand {
            deliverFlexCommand(request, for: state, generation: delivery.generation)
        }
    }

    private func commandOrigin(
        for request: borrowing ShellWidgetScriptRequest, state: WidgetState, forWindowManager: Bool
    ) -> ShellCommandOrigin? {
        guard let source = request.source else {
            return ShellCommandOrigin(
                monitor: Monitor.ID(displayId: NSScreen.main?.displayId ?? CGMainDisplayID()),
                widget: state.name, command: request.text
            )
        }
        guard let key = source.instance.bar else { return nil }
        var origin = ShellCommandOrigin(
            monitor: key.monitor, widget: state.name, command: request.text, island: key.placement == .island
        )
        if let treeKey = source.treeKey, source.surfaceID != 0 {
            let sourceID = source.surfaceID
            guard let surface = interactionSurface(key: treeKey, for: state), surface.sourceID == sourceID
            else { return nil }
            if forWindowManager {
                let generation = state.generation
                origin.isCurrent = { [weak self, weak state, weak surface] in
                    guard let self, let state, let surface else { return false }
                    return widgets[state.name] === state && state.generation == generation
                        && interactionSurface(key: treeKey, for: state) === surface
                }
            }
        }
        return origin
    }

    private func deliverFlexCommand(
        _ request: borrowing ShellWidgetScriptRequest, for state: WidgetState, generation: Int
    ) {
        guard state.package?.generation == generation else { return }
        let refusal = isPaused ? "OmniShell is paused" : (onFlexCommand?(request.text) ?? .unavailable).refusalReason
        if let refusal { logCommandFailure("Flex command '\(request.text)': \(refusal)", widget: state.name) }
    }

    func logCommandFailure(_ message: String, widget: String) {
        widgets[widget]?.mailbox?.yield(.log(message))
    }

    func closePopout(animated: Bool = true) {
        closeHiddenBarMenu()
        guard let popout else { return }
        releaseShellFocus(from: popout.surface, restore: true)
        popout.surface.cancelInput()
        self.popout = nil
        finishClosing()
        let finished = popout.close(animated: animated) { [weak self, weak popout] in
            guard let self, closingPopout === popout else { return }
            closingPopout = nil
        }
        if !finished {
            closingPopout = popout
        }
        let state = widgets[popout.widget]
        state?.instances[popout.key]?.popoutDeps = 0
        state?.mailbox?.yield(.popout(popout.key, false))
        if headless != nil {
            headless = nil
            if let state {
                place(state)
            }
        }
        publishDemand()
        onPopoutChange()
    }

    func reopenPopout(of state: WidgetState) {
        guard let popout, popout.widget == state.name else { return }
        guard state.instances[popout.key] != nil else {
            closePopout()
            return
        }
        state.mailbox?.yield(.popout(popout.key, true))
    }

    func closeUndrawnPopout(of state: WidgetState, after delivery: ShellWidgetDelivery) {
        guard let popout, popout.widget == state.name,
              delivery.trees[ShellTreeKey(bar: popout.key, view: .popout)] == nil,
              state.renderedGeneration != state.generation || popout.surface.scene.held != nil
        else { return }
        closePopout()
    }
}
