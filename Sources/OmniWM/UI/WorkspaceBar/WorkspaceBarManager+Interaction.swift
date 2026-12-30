// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMIPC

extension WorkspaceBarManager {
    func showShellMenu(_ request: ShellMenuRequest) {
        guard let controller,
              let instance = barsByMonitor[request.monitor],
              let target = Self.shellTarget(
                  request.target,
                  sessionToken: shellSessionToken,
                  snapshot: instance.model.snapshot,
                  workspaceId: controller.workspaceManager.workspaceId(named:)
              ),
              let window = request.view.window
        else {
            return
        }
        hoverPreview?.dismiss(suppressing: target)
        let items = menuItems(
            for: target,
            snapshot: instance.model.snapshot,
            monitorId: request.monitor,
            controller: controller
        )
        guard !items.isEmpty else { return }
        let rect = request.view.convert(window.convertFromScreen(request.anchor.frame), from: nil)
        let location = CGPoint(x: rect.minX, y: request.view.isFlipped ? rect.maxY : rect.minY)
        present(
            items,
            at: location,
            in: request.view,
            monitorId: request.monitor,
            renameAnchor: request.label ?? request.anchor.frame
        )
    }

    static func shellTarget(
        _ text: String,
        sessionToken: String,
        snapshot: WorkspaceBarSnapshot,
        workspaceId: (String) -> WorkspaceDescriptor.ID?
    ) -> WorkspaceBarHitTarget? {
        let words = text.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2 else { return nil }
        switch words[0] {
        case "workspace":
            return workspaceId(words[1]).map { .workspace($0) }
        case "scratchpad":
            return Int(words[1]).map { .scratchpad($0) }
        case "window":
            guard case let .valid(pid, windowId) = IPCWindowOpaqueID.validate(
                words[1],
                expectingSessionToken: sessionToken
            )
            else {
                return nil
            }
            let token = WindowToken(pid: pid, windowId: windowId)
            return snapshot.items.first { $0.windows.contains { $0.id == token } }.map { .window($0.id, token) }
        default:
            return nil
        }
    }

    private func present(
        _ items: [WorkspaceBarMenuItem],
        at location: CGPoint,
        in view: NSView,
        monitorId: Monitor.ID,
        renameAnchor: CGRect
    ) {
        guard let controller else { return }
        controller.focusPolicyEngine.beginLease(
            owner: .nativeMenu,
            reason: "workspace_bar_menu",
            suppressesFocusFollowsMouse: true,
            duration: nil
        )
        menuMonitorId = monitorId
        refreshAutoHide()
        defer {
            menuMonitorId = nil
            refreshAutoHide()
        }
        let action = menuPresenter.present(items, at: location, in: view)
        controller.focusPolicyEngine.endLease(owner: .nativeMenu)
        guard let action else { return }
        perform(action, monitorId: monitorId, renameAnchor: renameAnchor)
    }

    private func menuItems(
        for target: WorkspaceBarHitTarget,
        snapshot: WorkspaceBarSnapshot,
        monitorId: Monitor.ID,
        controller: WMController
    ) -> [WorkspaceBarMenuItem] {
        let facts = controller.workspaceBarMenuFacts()
        switch target {
        case let .workspace(workspaceId):
            guard let menuTarget = controller.workspaceBarWorkspaceMenuTarget(for: workspaceId) else { return [] }
            return WorkspaceBarMenuBuilder.workspaceMenu(for: menuTarget, facts: facts)
        case let .window(workspaceId, token):
            guard let window = snapshot.windowItem(workspaceId: workspaceId, token: token) else { return [] }
            let targets = window.allWindows.compactMap { info in
                controller.workspaceBarWindowMenuTarget(
                    for: info.id,
                    title: info.title.isEmpty ? window.appName : info.title
                )
            }
            return WorkspaceBarMenuBuilder.windowMenu(for: targets, facts: facts)
        case let .scratchpad(index):
            guard let item = snapshot.scratchpads.first(where: { $0.index == index }),
                  let menuTarget = controller.workspaceBarScratchpadMenuTarget(for: item, barMonitorId: monitorId)
            else {
                return []
            }
            return WorkspaceBarMenuBuilder.scratchpadMenu(for: menuTarget)
        }
    }

    private func perform(_ action: WorkspaceBarMenuAction, monitorId: Monitor.ID, renameAnchor: CGRect) {
        switch action {
        case let .renameWorkspace(workspaceId):
            beginRename(workspaceId: workspaceId, monitorId: monitorId, anchor: renameAnchor)
        case let .editShellWidget(_, .source(source)):
            openShellSource(source)
        case let .editShellWidget(name, edit):
            editShellWidget(name, edit)
        case let .editBar(page, place):
            editBar(on: monitorId, page: page, place: place, at: CGPoint(x: renameAnchor.midX, y: renameAnchor.midY))
        case .openBarWidgetSettings:
            controller?.statusBarController?.openSettings(section: .styles)
        case let .openNetworkPermissions(name):
            controller?.statusBarController?.openSettings(
                section: .network, anchor: NetworkPermissionsPage.anchor(.bar, name)
            )
        default:
            controller?.performWorkspaceBarMenuAction(action, barMonitorId: monitorId)
        }
    }

    func openShellFailures(at badge: CGRect, on monitorId: Monitor.ID, slice: WorkspaceBarIslandSlice) {
        guard let bar = barsByMonitor[monitorId],
              let view = slice == .secondary ? bar.secondary?.hostingView : bar.primary.hostingView
        else { return }
        let failures = bar.model.content.shellFailures
        if failures.count == 1 { return openShellSource(failures[0].source) }
        present(
            failures.map { .action($0.widget, .editShellWidget($0.widget, .source($0.source))) },
            at: CGPoint(x: badge.minX, y: badge.maxY), in: view, monitorId: monitorId, renameAnchor: badge
        )
    }

    private func openShellSource(_ source: URL) {
        guard !NSWorkspace.shared.editSource(source) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([source])
    }

    func showWidgetMenu(_ request: ShellWidgetMenuRequest) {
        guard let controller, let shellDirectory = shellHost?.shellDirectory, let window = request.view.window,
              let monitor = barsByMonitor[request.monitor]?.monitor
        else {
            return
        }
        let folder = shellHost?.widgets[request.widget]?.sourceURL.deletingLastPathComponent()
        let base = ShellSlotID.base(request.widget)
        let network = folder.flatMap { try? ShellRootSettings.load(base, folder: $0) }?.network ?? []
        let items = Self.widgetMenuItems(
            for: request.widget,
            layout: try? ShellBarLayout.load(shellDirectory: shellDirectory).get(),
            vertical: controller.settings.workspaceBar.resolved(for: monitor).position.isVertical,
            permissions: !network.isEmpty
        )
        let rect = request.view.convert(window.convertFromScreen(request.anchor.frame), from: nil)
        let location = CGPoint(x: rect.minX, y: request.view.isFlipped ? rect.maxY : rect.minY)
        present(items, at: location, in: request.view, monitorId: request.monitor, renameAnchor: request.anchor.frame)
    }

    func showBarMenu(_ event: NSEvent) {
        guard let controller, let panel = event.window, let view = panel.contentView,
              let instance = barsByMonitor.values.first(where: {
                  $0.primary.panel === panel || $0.secondary?.panel === panel
              })
        else { return }
        let island = instance.secondary.flatMap { $0.panel === panel ? $0 : nil } ?? instance.primary
        let edge = controller.settings.workspaceBar.resolved(for: instance.monitor).position.popupEdge
        let point = event.barEditPoint
        let place = BarEditOverlay(island: island, edge: edge, lanes: instance.lanes(of: island))
            .track(order: BarOrder(shellConfiguration.config)).destination(at: point, removing: nil)
        hoverPreview?.dismiss()
        present(
            Self.barMenuItems(place: place), at: view.convert(event.locationInWindow, from: nil), in: view,
            monitorId: instance.monitorId, renameAnchor: CGRect(origin: point, size: .zero)
        )
    }

    static func widgetMenuItems(
        for name: String,
        layout: ShellBarLayout?,
        vertical: Bool,
        permissions: Bool
    ) -> [WorkspaceBarMenuItem] {
        let title = ShellBarLayout.title(of: name)
        var items = [WorkspaceBarMenuItem.action(
            "Edit \(title)…", .editBar(.widget(name), nil), icon: "slider.horizontal.3"
        )]
        if let layout, let lane = layout.lane(of: name) {
            let names = layout.names(in: lane)
            let place = BarPlace(lane: lane, index: names.firstIndex(of: name) ?? 0)
            items += [
                .action("Add Widget Before \(title)…", .editBar(.widgets, place), icon: "plus"),
                .submenu(
                    "Move \(title)", moves(of: name, in: lane, names: names, vertical: vertical),
                    icon: vertical ? "arrow.up.and.down" : "arrow.left.and.right"
                ),
                .action("Remove from Bar", .editShellWidget(name, .remove), icon: "minus.circle")
            ]
        }
        items += [.separator] + barMenuItems(place: nil)
        if permissions {
            items.insert(.action("Permissions…", .openNetworkPermissions(name), icon: "network"), at: items.count - 1)
        }
        return items
    }

    static func barMenuItems(place: BarPlace?) -> [WorkspaceBarMenuItem] {
        (place == nil ? [] : [.action("Add Widget Here…", .editBar(.widgets, place), icon: "plus"), .separator]) + [
            .action("Edit Bar…", .editBar(.widgets, nil), icon: "menubar.rectangle"),
            .action("Try a Style…", .editBar(.styles, nil), icon: "paintpalette"),
            .separator,
            .action("Bar Settings…", .openBarWidgetSettings, icon: "gearshape")
        ]
    }

    private static func moves(
        of name: String, in lane: ShellLane, names: [String], vertical: Bool
    ) -> [WorkspaceBarMenuItem] {
        [
            .action(
                vertical ? "Up" : "Left", .editShellWidget(name, .earlier), isEnabled: names.first != name
            ),
            .action(
                vertical ? "Down" : "Right", .editShellWidget(name, .later), isEnabled: names.last != name
            ),
            .separator
        ] + ShellLane.allCases.filter { $0 != lane }.map { target in
            .action("To \(ShellBarLayout.side(target, vertical: vertical))", .editShellWidget(name, .lane(target)))
        }
    }

    private func editShellWidget(_ name: String, _ edit: ShellWidgetEdit) {
        Task { [self] in
            do {
                try await shellConfiguration.editBar(confirm: confirmMenuEdit) { layout in
                    switch edit {
                    case .earlier: layout.shift(name, by: -1)
                    case .later: layout.shift(name, by: 1)
                    case let .lane(target): layout.move(name, to: target)
                    case .remove: layout.remove(name)
                    case .source: break
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                Log.shell.error("Failed to save the bar widget layout: \(error.localizedDescription)")
            }
        }
    }

    private func confirmMenuEdit(_ request: ShellLuauConfirmation) async throws -> Bool {
        if barEditor?.isEditing != true { editBar() }
        guard let barEditor, barEditor.isEditing else { throw request }
        return try await barEditor.confirmation.confirm(request)
    }

    func beginRename(workspaceId: WorkspaceDescriptor.ID, monitorId: Monitor.ID) -> Bool {
        guard let island = islandContexts(on: monitorId).first?.island else { return false }
        return beginRename(workspaceId: workspaceId, monitorId: monitorId, anchor: island.panel.frame)
    }

    @discardableResult
    private func beginRename(workspaceId: WorkspaceDescriptor.ID, monitorId: Monitor.ID, anchor: CGRect) -> Bool {
        guard let controller,
              let rawName = controller.workspaceManager.descriptor(for: workspaceId)?.name,
              let (instance, island) = islandContexts(on: monitorId).first,
              let screen = island.panel.screen
        else {
            return false
        }
        let panel = renamePanel ?? WorkspaceBarRenamePanel(
            ownedWindowRegistry: controller.ownedWindowRegistry,
            focusPolicyEngine: controller.focusPolicyEngine
        )
        renamePanel = panel
        panel.onVisibilityChanged = { [weak self] in self?.refreshAutoHide() }
        panel.isExemptWindow = { [weak self] in self?.isWorkspaceBarWindow($0) == true }
        let configuredName = controller.settings.workspaces.configurations
            .first { $0.name == rawName }?.displayName
        renameMonitorId = monitorId
        panel.show(
            currentName: configuredName ?? "",
            placeholder: rawName,
            attachment: PopupAttachment(
                sourceFrame: island.panel.frame,
                edge: controller.settings.workspaceBar.resolved(for: instance.monitor).position.popupEdge,
                alignment: CGPoint(x: anchor.midX, y: anchor.midY)
            ),
            visibleFrame: screen.visibleFrame
        ) { [weak controller] name in
            _ = controller?.setWorkspaceDisplayName(
                name.trimmingCharacters(in: .whitespacesAndNewlines),
                forWorkspaceNamed: rawName
            )
        }
        return true
    }
}

extension WorkspaceBarSnapshot {
    func windowItem(workspaceId: WorkspaceDescriptor.ID, token: WindowToken) -> WorkspaceBarWindowItem? {
        items.first { $0.id == workspaceId }?.windows.first { $0.id == token }
    }
}
