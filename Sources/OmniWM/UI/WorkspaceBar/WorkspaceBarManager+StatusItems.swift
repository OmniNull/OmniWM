// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    func configureStatusItemBridge(for host: ShellWidgetHost) {
        statusItemBridge.onPublish = { [weak self] graphics in
            self?.publishShellStatusItems(graphics)
        }
        statusItemBridge.onCursorWarp = { [weak self] point in
            self?.controller?.mouseWarpHandler.noteProgrammaticCursorMove(to: point)
        }
        host.onStatusItemsDemandChange = { [weak self] demanded in
            self?.setShellStatusItemsDemand(demanded)
        }
        statusItemBridge.updateTargets(from: host.config)
    }

    func setShellStatusItemsDemand(_ demanded: Bool) {
        statusItemBridge.setDemand(demanded)
    }

    func publishShellStatusItems(_ graphics: [BridgedStatusItemGraphic]) {
        guard let host = shellHost else { return }
        var bitmaps: Set<String> = []
        let items = graphics.map { entry -> ShellStatusItemSnapshot in
            var mirrorID: String?
            if let mirror = entry.mirror {
                let id = "status-item/\(entry.snapshot.id)/\(mirror.image.width)x\(mirror.image.height)"
                host.resources.setBitmap(mirror.image, for: id)
                bitmaps.insert(id)
                mirrorID = id
            }
            return ShellStatusItemSnapshot(
                id: entry.snapshot.id,
                bundleID: entry.snapshot.bundleID,
                ordinal: entry.snapshot.ordinal,
                appName: entry.snapshot.appName,
                identifier: entry.snapshot.identifier,
                title: entry.snapshot.title,
                detail: entry.snapshot.detail,
                mirrorImage: mirrorID,
                mirrorWidth: entry.snapshot.mirrorWidth,
                mirrorHeight: entry.snapshot.mirrorHeight,
                running: entry.snapshot.running
            )
        }
        for id in statusItemBridge.bitmaps.replace(with: bitmaps) {
            host.resources.setBitmap(nil, for: id)
        }
        host.updateStatusItems(ShellStatusItemsData(items: items))
    }

    func activateStatusItem(target: String, mode: String, reanchor: Bool, origin: ShellCommandOrigin) {
        guard let parsed = StatusItemBridgeController.parseTarget(target) else { return }
        if controller?.settings.effectiveHiddenBarEnabled == true,
           controller?.settings.hiddenBar.hiddenBundleIDs.contains(parsed.bundleID) == true
        {
            showHiddenBarMenu(MenuBarItemKey(bundleID: parsed.bundleID, ordinal: parsed.ordinal), origin: origin)
            return
        }
        let running = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == parsed.bundleID }
        if !running {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parsed.bundleID) {
                NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }
        let placement = statusItemPlacement(for: origin)
        let preferredBandY = preferredMenuBarBandY(for: origin.monitor)
        let isRightClick = origin.event.button == .right
        Task { @MainActor [weak self] in
            guard let self else { return }
            let access = await beginStatusItemMenuAccess(bundleID: parsed.bundleID)
            guard let resolved = await statusItemBridge.resolvedItem(
                matching: target,
                preferredBandY: preferredBandY
            ) else {
                endStatusItemMenuAccess(access)
                return
            }
            if mode == "native" || isRightClick {
                await forwardStatusItemClick(
                    resolved, rightClick: isRightClick, reanchor: reanchor, placement: placement, access: access
                )
                return
            }
            presentOrForwardStatusItem(resolved, mode: mode, reanchor: reanchor, origin: origin, access: access)
        }
    }

    private func beginStatusItemMenuAccess(bundleID: String) async -> UUID? {
        guard let hold = menuBarHold, hold.hidesMenuBar,
              hold.setMenuAccess(true, for: .statusItems)
        else { return nil }
        let token = UUID()
        statusItemBridge.menuAccessToken = token
        if let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier {
            await StatusItemBridgeController.waitForExtrasMenuBar(pid: pid)
        }
        return token
    }

    private func endStatusItemMenuAccess(_ token: UUID?) {
        guard let token, statusItemBridge.menuAccessToken == token else { return }
        statusItemBridge.menuAccessToken = nil
        menuBarHold?.setMenuAccess(false, for: .statusItems)
    }

    private func forwardStatusItemClick(
        _ resolved: ResolvedMenuBarItem,
        rightClick: Bool = false,
        reanchor: Bool,
        placement: StatusItemPopoverAnchor.Placement?,
        access: UUID?
    ) async {
        await statusItemBridge.forwardClick(
            to: resolved, rightClick: rightClick, reanchor: reanchor, placement: placement
        )
        guard let access else { return }
        try? await Task.sleep(for: .milliseconds(300))
        let deadline = ContinuousClock.now.advanced(by: .seconds(120))
        while statusItemBridge.menuAccessToken == access, ContinuousClock.now < deadline,
              await statusItemBridge.itemService.isMenuOpen(ownerPIDs: [resolved.pid]) == true
        {
            try? await Task.sleep(for: .milliseconds(300))
        }
        endStatusItemMenuAccess(access)
    }

    private func preferredMenuBarBandY(for monitorID: Monitor.ID) -> CGFloat? {
        guard let monitor = controller?.workspaceManager.monitor(byId: monitorID) else { return nil }
        return CGDisplayBounds(monitor.displayId).minY
    }

    private func presentOrForwardStatusItem(
        _ resolved: ResolvedMenuBarItem,
        mode: String,
        reanchor: Bool,
        origin: ShellCommandOrigin,
        access: UUID?
    ) {
        let placement = statusItemPlacement(for: origin)
        guard let host = shellHost, let anchor = origin.anchor else {
            Task { @MainActor [weak self] in
                await self?.forwardStatusItemClick(resolved, reanchor: reanchor, placement: placement, access: access)
            }
            return
        }
        let session = statusItemBridge.menuSession
        session.acquire(
            target: .init(key: resolved.key, ownerPID: resolved.pid, cachedItems: [resolved]),
            resolve: { [resolved] in [resolved] },
            release: { _ in },
            onOpen: { [weak self, weak host, weak session] result in
                guard let self, let host, let session else { return }
                switch result {
                case .menu:
                    if !presentResolvedMenu(
                        session: session, host: host, anchor: anchor, monitor: origin.monitor, access: access
                    ) {
                        endStatusItemMenuAccess(access)
                    }
                case .noMenu,
                     .unavailable:
                    session.close()
                    guard mode != "menu" else { return endStatusItemMenuAccess(access) }
                    Task { @MainActor [weak self] in
                        await self?.forwardStatusItemClick(
                            resolved, reanchor: reanchor, placement: placement, access: access
                        )
                    }
                }
            }
        )
    }

    private func presentResolvedMenu(
        session: HiddenBarMenuSession,
        host: ShellWidgetHost,
        anchor: ShellAnchor,
        monitor: Monitor.ID,
        access: UUID?
    ) -> Bool {
        guard let page = session.page else { return false }
        return host.showHiddenBarMenu(
            page,
            anchor: anchor,
            on: monitor,
            onSelect: { [weak host, weak session] id in
                guard let host, let session else { return }
                switch session.select(id: id) {
                case .updated:
                    if let nextPage = session.page { host.hiddenBarMenu?.update(page: nextPage) }
                case .performed:
                    host.closeHiddenBarMenu()
                case .unavailable,
                     .ignored:
                    break
                }
            },
            onClose: { [weak self, weak session] in
                session?.close()
                self?.endStatusItemMenuAccess(access)
            }
        )
    }

    private func statusItemPlacement(for origin: ShellCommandOrigin) -> StatusItemPopoverAnchor.Placement? {
        guard let controller, let anchor = origin.anchor,
              let monitor = controller.workspaceManager.monitor(byId: origin.monitor)
        else { return nil }
        let edge = popupEdge(for: origin, frame: anchor.frame, monitor: monitor, controller: controller)
        return StatusItemPopoverAnchor.Placement(
            anchorFrame: anchor.frame,
            visibleFrame: monitor.visibleFrame,
            edge: edge
        )
    }
}
