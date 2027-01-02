// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC
import OmniWMScriptHost

extension ShellWidgetHost {
    func perform(
        _ click: ShellClick,
        view: ShellWidgetView,
        key: ShellBarKey,
        for state: WidgetState,
        from surface: ShellWidgetSurface? = nil
    ) {
        let action = click.action
        if click.event.kind == .click, key.placement == .island {
            MouseTrace.record("island.click button=\(click.event.button) handler=\(action & OMNI_ACTION_HANDLER != 0)")
        }
        if state.name == "notifications", click.event.kind == .click {
            ShellNotificationTrace.record(
                "widget.click", fields: "view=\(view.rawValue) handler=\(action & OMNI_ACTION_HANDLER != 0)"
            )
        }
        if click.event.kind == .click, view == .bar, click.target != 0, click.event.button == .left, click.event.shift,
           click.event.phase == nil
        {
            onCommand(
                .moveFocusedWindow(target: state.text.string(click.target)),
                ShellCommandOrigin(monitor: key.monitor, anchor: click.anchor, event: click.event)
            )
            return
        }
        let plainClick = click.event
            .kind == .click && (click.event.button == .left || click.event.button == .right) && click.event.phase == nil
        guard plainClick || action & OMNI_ACTION_HANDLER != 0 else {
            return
        }
        if action == OMNI_ACTION_POPOUT {
            if view == .popout, drawer?.section(widget: state.name, key: key) != nil {
                closeDrawer()
                return
            }
            togglePopout(for: state, key: key, click: click, from: view)
            return
        }
        if action & OMNI_ACTION_HANDLER != 0 {
            invokeHandler(click, view: view, key: key, for: state, from: surface)
            return
        }
        runCommand(click, view: view, key: key, for: state)
    }

    private func invokeHandler(
        _ click: ShellClick, view: ShellWidgetView, key: ShellBarKey, for state: WidgetState,
        from source: ShellWidgetSurface?
    ) {
        var event = click.event
        let id = ShellInvocation.next()
        event.invocationID = id
        event.sourceID = source?.sourceID ?? 0
        if let token = event.trackingToken { source?.bindGestureInvocation(trackToken: token, invocationID: id) }
        var enqueued = false
        defer { if !enqueued { source?.acknowledgeGesture(through: id) } }
        guard widgets[state.name] === state,
              let package = state.package, package.generation == state.renderedGeneration,
              let mailbox = state.mailbox,
              let published = state.instances[key]?.sequences[view.rawValue],
              source == nil || interactionSurface(key: ShellTreeKey(bar: key, view: view), for: state) === source
        else { return }
        event.grantsFlexCommand = event.grantsFlexCommand && source != nil
        let sequence = click.sequence ?? published
        ShellFrameTrace.shared.record(.enqueue, context: event.trace)
        if event.isGesture {
            let gesture = ShellGestureBox.Gesture(
                bar: key,
                view: view,
                action: click.action,
                sequence: sequence,
                event: event
            )
            if let pending = package.gestures.post(gesture) {
                if case .enqueued = mailbox.yield(.gesture(pending)) { enqueued = true }
            } else { enqueued = true }
            return
        }
        package.gestures.seal()
        if case .enqueued = mailbox.yield(.invoke(key, view, action: click.action, sequence: sequence, event: event)) {
            enqueued = true
        }
        if click.opensPopout, view == .bar, !event.hasModifiers {
            togglePopout(for: state, key: key, click: click, from: view)
        }
    }

    private func runCommand(_ click: ShellClick, view: ShellWidgetView, key: ShellBarKey, for state: WidgetState) {
        let command = state.text.string(click.action)
        guard let parsed = ShellAction(command) else {
            report(
                state,
                ShellScriptFailure(
                    kind: .runtime,
                    message: "onClick command is not an omniwmctl, shell or volume command"
                )
            )
            return
        }
        if view == .bar, case let .toggle(widget) = parsed {
            runToggle(widget, on: key.monitor, for: state) {
                ShellPopoutOrigin(
                    key: key, anchor: click.anchor,
                    source: ShellAnchorSource(surface: state.instances[key]?.surface, element: click.source)
                )
            }
            return
        }
        if view == .popout, case let .wm(request) = parsed, !request.isHiddenBarActivation {
            closePopout()
        }
        run(
            parsed,
            origin: ShellCommandOrigin(
                monitor: key.monitor,
                anchor: click.anchor,
                event: click.event,
                widget: state.name,
                command: command,
                island: key.placement == .island
            ),
            for: state
        )
    }

    func run(_ action: ShellAction, origin: ShellCommandOrigin, for state: WidgetState) {
        switch action {
        case let .wm(request): onCommand(request, origin)
        case let .notifications(command): perform(command)
        case let .toggle(widget):
            runToggle(widget, on: origin.monitor, for: state)
        case let .trigger(widget, name, value):
            if !trigger(widget, name: name, value: value) {
                reportMissing("shell trigger: no widget named \"\(widget)\" with a trigger hook", for: state)
            }
        default: resources.perform(action, mouseClick: origin.event.mouseClick)
        }
    }

    private func runToggle(
        _ widget: String, on monitor: Monitor.ID, for state: WidgetState,
        from click: () -> ShellPopoutOrigin? = { nil }
    ) {
        if !toggle(widget, on: monitor, from: click) {
            reportMissing("shell toggle: no available drawer, island or popout named \"\(widget)\"", for: state)
        }
    }

    private func perform(_ command: ShellNotificationsCommand) {
        switch command {
        case .refresh:
            ShellNotificationTrace.record("host.command", fields: "kind=refresh")
            resources.notifications.refresh()
        case .open:
            _ = resources.performNotificationCommand(command)
        case .dismiss,
             .reply,
             .dismissAll,
             .cancelDismissAll,
             .center:
            ShellNotificationTrace.record(
                "host.command",
                fields: "kind=action focusedSurface=\(focusedSurface != nil)"
            )
            if resources.performNotificationCommand(command), let focusedSurface {
                releaseShellFocus(from: focusedSurface, restore: false)
                ShellNotificationTrace.record("host.focusReleased")
            }
        }
    }

    private func reportMissing(_ message: String, for state: WidgetState) {
        report(state, ShellScriptFailure(kind: .runtime, message: message))
    }

    var hiddenBarWidget: String? {
        config.hiddenBarWidget
    }

    var systemStatsWidget: String? {
        config.systemStatsWidget
    }

    func shows(_ name: String, on monitor: Monitor.ID) -> Bool {
        widgets[name]?.instances.contains { key, instance in
            key.monitor == monitor && key.placement == .bar && instance.surface
                .map { $0.size.width > 0 && $0.screenAnchor != nil } == true
        } == true
    }

    func updateHiddenBar(_ data: ShellHiddenBarData) {
        feed?.setHiddenBar(data)
    }

    func updateStatusItems(_ data: ShellStatusItemsData) {
        guard let revision = latestData.setStatusItems(data) else { return }
        feed?.setStatusItemsRevision(revision)
    }

    func showHiddenBarMenu(
        _ page: HiddenBarMenuPage,
        anchor: ShellAnchor,
        on monitor: Monitor.ID,
        onSelect: @escaping @MainActor (String) -> Void,
        onClose: @escaping @MainActor () -> Void
    ) -> Bool {
        guard !configurationCoordinator.packageAdmissionHeld else { return false }
        closeHiddenBarMenu()
        let center = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)
        guard let screen = popout?.screen ?? NSScreen.screens.first(where: { $0.frame.contains(center) }),
              let url = config.widget("hidden-bar-menu") ?? ShellConfig.bundledWidget("hidden-bar-menu")
        else { return false }
        var dismiss: (@MainActor @Sendable () -> Void)?
        if popout == nil {
            dismiss = { [weak self] in self?.closeHiddenBarMenu() }
        }
        let state = WidgetState(name: "hidden-bar-menu", sourceURL: url)
        do {
            let source = try widgetSource(of: state)
            let enabled = Set(source.components.lazy.filter(\.enabled).map(\.widget))
            hiddenBarMenuProgramKeys = Set(
                source.componentDescriptors.lazy.filter { enabled.contains($0.widget) }
                    .compactMap(\.providerApprovalKey)
            )
            hiddenBarMenuHosts = source.declaredHosts
            hiddenBarMenuNetworkSubject = source.effectiveNetworkSubject
            pruneApprovals()
            onHiddenBarMenuClose = onClose
            hiddenBarMenu = ShellHiddenBarMenu(
                page: page,
                anchor: anchor,
                parent: popout,
                key: popout?.key ?? ShellBarKey(monitor: monitor),
                screen: screen,
                resources: resources,
                resourceStore: resourceStore,
                source: source,
                directories: folders(of: state),
                permissions: permissions,
                onNetworkApprovals: { [weak self] in self?.recordNetworkApprovals($0) },
                onProviderApprovals: { [weak self] in self?.recordProviderApprovals($0) },
                onSelect: onSelect,
                onFailure: { [weak self] in self?.closeHiddenBarMenu() },
                onDismiss: dismiss
            )
            if let menu = hiddenBarMenu {
                menu.desktopHost = self
                connectSurfaceFocus(menu.popout.surface) { [weak self, weak menu] in self?.hiddenBarMenu === menu }
            }
            return true
        } catch {
            Log.shell.error("Could not load Hidden Bar menu: \(error.localizedDescription)")
            return false
        }
    }

    func closeHiddenBarMenu() {
        let menu = hiddenBarMenu
        if let menu { releaseShellFocus(from: menu.popout.surface, restore: true) }
        hiddenBarMenu = nil
        menu?.close()
        if !hiddenBarMenuProgramKeys.isEmpty {
            hiddenBarMenuProgramKeys.removeAll()
            pruneApprovals()
        }
        let onClose = onHiddenBarMenuClose
        onHiddenBarMenuClose = nil
        onClose?()
    }

    func refreshHiddenBarMenuHosts() {
        guard !configurationCoordinator.packageAdmissionHeld,
              !hiddenBarMenuHosts.isEmpty, hiddenBarMenu == nil else { return }
        let url = config.widget("hidden-bar-menu") ?? ShellConfig.bundledWidget("hidden-bar-menu")
        let source = url.flatMap { try? widgetSource(of: WidgetState(name: "hidden-bar-menu", sourceURL: $0)) }
        hiddenBarMenuHosts = source?.declaredHosts ?? []
        hiddenBarMenuNetworkSubject = source?.effectiveNetworkSubject
    }

    func togglePopout(
        of name: String,
        on monitor: Monitor.ID,
        anchor explicit: ShellAnchor? = nil,
        from click: () -> ShellPopoutOrigin? = { nil },
        drawer: ShellPopoutDrawer? = nil
    ) -> Bool {
        guard let state = widgets[name], state.declaration.hasPopout else { return false }
        if popout?.widget == name {
            closePopout()
            return true
        }
        let origin = click()
        var first: ShellBarKey?
        var anchored: (ShellBarKey, ShellAnchor)?
        for island in WorkspaceBarIslandSlice.allCases {
            let key = ShellBarKey(monitor: monitor, island: island)
            guard let instance = state.instances[key] else { continue }
            if first == nil { first = key }
            if origin != nil, state.instances.count == 1 { break }
            if let anchor = instance.surface?.screenAnchor {
                anchored = (key, anchor)
                break
            }
        }
        guard let anchor = explicit ?? origin?.anchor ?? anchored?.1 ?? Self.edgeAnchor(on: monitor) else {
            return false
        }
        guard let key = anchored?.0 ?? first else {
            closePopout()
            let key = ShellBarKey(monitor: monitor)
            headless = (state.name, key)
            place(state)
            openPopout(
                for: state,
                key: key,
                anchor: anchor,
                source: origin?.source,
                opener: origin?.key,
                drawer: drawer
            )
            if popout == nil {
                headless = nil
                place(state)
            }
            return popout != nil
        }
        let source = origin?.source ?? (explicit == nil
            ? anchored.map { ShellAnchorSource(surface: state.instances[$0.0]?.surface, element: .none) } : nil)
        openPopout(for: state, key: key, anchor: anchor, source: source, opener: origin?.key, drawer: drawer)
        return popout?.widget == name
    }

    private static func edgeAnchor(on monitor: Monitor.ID) -> ShellAnchor? {
        guard let screen = NSScreen.screens.first(where: { $0.displayId == monitor.displayId }) else { return nil }
        let visible = screen.visibleFrame
        return ShellAnchor(
            frame: CGRect(x: visible.maxX - 1, y: visible.maxY - 1, width: 1, height: 1),
            level: .statusBar
        )
    }

    func connectMenu(_ surface: ShellWidgetSurface, key: ShellBarKey, state: WidgetState) {
        let monitor = key.monitor
        surface.onMenu = { [weak self, weak state, weak surface] event in
            guard let self, let state, let surface else { return }
            onMenu(ShellMenuRequest(
                monitor: monitor,
                target: state.text.string(event.target),
                anchor: event.anchor,
                label: event.label,
                view: surface.view
            ))
        }
        surface.onDrag = { [weak self, weak state] event in
            guard let self, let state else { return }
            switch event {
            case let .began(target, point):
                onDrag(.began(monitor: monitor, target: state.text.string(target), at: point))
            case let .moved(point):
                onDrag(.moved(point))
            case let .ended(point):
                onDrag(.ended(point))
            case .cancelled:
                onDrag(.cancelled)
            }
        }
        surface.onMissingPicture = { [weak self, weak state] problem in
            guard let self, let state else { return }
            receive(missingPicture: problem, of: state)
        }
        surface.onShaderFailureChange = { [weak self] in
            DispatchQueue.main.async { self?.showFailures() }
        }
        surface.onTooltip = { [weak self] event in
            guard let self else { return }
            if let event {
                tooltip.show(event.text, at: event.location, above: event.level)
            } else {
                tooltip.hide()
            }
        }
        surface.isPreviewing = isPreviewing
        surface.onPreview = { [weak self, weak state] event in
            guard let self, let state else { return }
            onPreview(ShellPreviewRequest(
                monitor: monitor,
                target: event.target == 0 ? nil : state.text.string(event.target),
                anchor: event.anchor
            ))
        }
    }

    func refreshWithheldTooltips() {
        for surface in surfaces where surface.tooltipWithheld {
            if let text = surface.text { surface.refreshTooltip(text: text) }
        }
    }

    private func togglePopout(
        for state: WidgetState,
        key: ShellBarKey,
        click: ShellClick,
        from view: ShellWidgetView
    ) {
        if view == .popout || (popout?.widget == state.name && popout?.key == key)
            || state.package?.generation != state.renderedGeneration
        {
            closePopout()
        } else {
            let source = ShellAnchorSource(surface: state.instances[key]?.surface, element: click.source)
            openPopout(for: state, key: key, anchor: click.anchor, source: source)
        }
    }

    private func openPopout(
        for state: WidgetState,
        key: ShellBarKey,
        anchor: ShellAnchor,
        source: ShellAnchorSource? = nil,
        opener: ShellBarKey? = nil,
        drawer: ShellPopoutDrawer? = nil
    ) {
        closePopout()
        closeDrawer()
        let center = CGPoint(x: anchor.frame.midX, y: anchor.frame.midY)
        guard state.package != nil, let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) else {
            return
        }
        let popout = ShellPopout(
            widget: state.name,
            key: key,
            anchor: anchor,
            source: source,
            opener: opener,
            edge: bars[opener ?? key].flatMap { WorkspaceBarPosition(rawValue: $0.style.position)?.popupEdge },
            screen: screen,
            resources: resources,
            directories: folders(of: state),
            drawer: drawer
        ) { [weak self] in
            self?.closePopout()
        }
        popout.surface.assetFolders = state.assetPackages
        popout.surface.allowsFlexCommands = true
        connectResourceDrop(popout.surface, key: ShellTreeKey(bar: key, view: .popout), widget: state.name)
        connectResourceDrag(popout.surface, key: ShellTreeKey(bar: key, view: .popout), widget: state.name)
        popout.surface.onAction = { [weak self, weak state, weak surface = popout.surface] click in
            guard let self, let state else { return }
            perform(click, view: .popout, key: key, for: state, from: surface)
        }
        connectMenu(popout.surface, key: key, state: state)
        self.popout = popout
        connectSurfaceFocus(popout.surface) { [weak self, weak popout] in self?.popout === popout }
        popout.onKeyboardFocus = { [weak self, weak popout] active in
            guard let self, let popout, self.popout === popout else { return }
            if active { focusShellSurface(popout.surface, keyboardNavigation: true) }
            else { releaseShellFocus(from: popout.surface, restore: true) }
        }
        let trace = ShellFrameTrace.current
        ShellFrameTrace.shared.record(.enqueue, context: trace)
        state.mailbox?.yield(.popout(key, true, trace: trace))
        onPopoutChange()
    }

    func finishClosing() {
        closingPopout?.finishClose()
        closingPopout = nil
        finishClosingDrawer()
    }

    func finishClosingDrawer() {
        closingDrawer?.finishClose()
        closingDrawer = nil
    }
}
