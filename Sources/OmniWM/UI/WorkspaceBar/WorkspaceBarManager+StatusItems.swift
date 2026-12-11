// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    func configureStatusItemBridge(for host: ShellWidgetHost) {
        host.onStatusItemsDemandChange = { [weak self] demanded in
            self?.setShellStatusItemsDemand(demanded)
        }
    }

    func setShellStatusItemsDemand(_ demanded: Bool) {
        guard demanded || statusItemBridge != nil else { return }
        statusItems().setDemand(demanded)
    }

    func stopStatusItems() {
        statusItemBridge?.stop()
        statusItemBridge = nil
        statusItemBitmaps = ShellBitmapSet()
    }

    private func statusItems() -> StatusItemBridgeController {
        if let statusItemBridge { return statusItemBridge }
        let bridge = StatusItemBridgeController(
            setMenuAccess: { [weak self] in self?.menuBarHold?.setMenuAccess($0, for: .statusItems) ?? false },
            menuBarHidden: { [weak self] in self?.menuBarHold?.hidesMenuBar == true }
        )
        bridge.onPublish = { [weak self] in self?.publishShellStatusItems($0) }
        bridge.onCursorWarp = { [weak self] in self?.controller?.mouseWarpHandler.noteProgrammaticCursorMove(to: $0) }
        statusItemBridge = bridge
        if let config = shellHost?.config { bridge.updateTargets(from: config) }
        return bridge
    }

    private func publishShellStatusItems(_ publication: StatusItemPublication) {
        guard let host = shellHost else { return }
        for (id, image) in publication.bitmaps {
            host.resources.setBitmap(image, for: id)
        }
        for id in statusItemBitmaps.replace(with: Set(publication.bitmaps.keys)) {
            host.resources.setBitmap(nil, for: id)
        }
        host.updateStatusItems(ShellStatusItemsData(items: publication.items))
    }

    func activateStatusItem(target raw: String, mode rawMode: String, reanchor: Bool, origin: ShellCommandOrigin) {
        let report = statusItemFailureReport(origin)
        guard origin.event.mouseClick else { return report("requires_click") }
        guard let target = StatusItemTarget(raw), let mode = StatusItemClickMode(rawValue: rawMode) else {
            return report("invalid_target")
        }
        let button: CGMouseButton = origin.event.button == .right ? .right : .left
        if openHiddenStatusItem(target, button: button, mode: mode, origin: origin, report: report) { return }
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID)
            .filter { !$0.isTerminated }
            .map { MenuBarAppCandidate(bundleID: target.bundleID, pid: $0.processIdentifier) }
        guard !candidates.isEmpty else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) else {
                return report("app_not_found")
            }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        guard let display = controller?.workspaceManager.monitor(byId: origin.monitor)?.displayId else {
            return report("monitor_unavailable")
        }
        var request = StatusItemSession.Request(
            target: target, candidates: candidates, display: CGDisplayBounds(display), button: button, mode: mode,
            placement: reanchor ? statusItemPlacement(for: origin) : nil
        )
        if let isCurrent = origin.isCurrent { request.isSourceCurrent = isCurrent }
        statusItems().open(request, menu: statusItemMenu(for: origin), report: report)
    }

    private func openHiddenStatusItem(
        _ target: StatusItemTarget,
        button: CGMouseButton,
        mode: StatusItemClickMode,
        origin: ShellCommandOrigin,
        report: @MainActor (String) -> Void
    ) -> Bool {
        guard let controller, controller.settings.effectiveHiddenBarEnabled,
              controller.hiddenBarController.isHidingAvailable,
              controller.settings.hiddenBar.hiddenBundleIDs.contains(target.bundleID)
        else { return false }
        let hiddenBar = controller.hiddenBarController
        guard let key = target.hiddenBarKey(in: hiddenBar.iconCache.resolvedSnapshot(for: target.bundleID)) else {
            report("item_not_found")
            return true
        }
        if button == .right || mode == .native {
            shellHost?.closeHiddenBarMenu()
            hiddenBar.activate(key, button: button)
        } else {
            showHiddenBarMenu(key, origin: origin)
        }
        return true
    }

    private func statusItemFailureReport(_ origin: ShellCommandOrigin) -> @MainActor (String) -> Void {
        { [weak self] reason in
            guard let command = origin.command else { return }
            let message = "\"\(command)\" failed: \(reason)"
            if let report = origin.report { report(message) }
            else if let widget = origin.widget { self?.shellHost?.logCommandFailure(message, widget: widget) }
        }
    }

    private func statusItemMenu(for origin: ShellCommandOrigin) -> StatusItemSession.Menu? {
        guard let host = shellHost, let anchor = origin.anchor else { return nil }
        return StatusItemSession.Menu(
            show: { [weak self, weak host] page, select, closed in
                guard let host else { return false }
                host.closeHiddenBarMenu()
                guard host.showHiddenBarMenu(
                    page,
                    anchor: anchor,
                    on: origin.monitor,
                    onSelect: select,
                    onClose: closed
                )
                else { return false }
                host.hiddenBarMenu?.commandManager = self
                return true
            },
            update: { [weak host] in host?.hiddenBarMenu?.update(page: $0) },
            close: { [weak host] in host?.closeHiddenBarMenu() }
        )
    }

    private func statusItemPlacement(for origin: ShellCommandOrigin) -> StatusItemPopoverAnchor.Placement? {
        guard let controller, let anchor = origin.anchor,
              let monitor = controller.workspaceManager.monitor(byId: origin.monitor)
        else { return nil }
        return StatusItemPopoverAnchor.Placement(
            appKitAnchor: anchor.frame,
            visibleFrame: monitor.visibleFrame,
            edge: popupEdge(for: origin, frame: anchor.frame, monitor: monitor, controller: controller)
        )
    }
}
