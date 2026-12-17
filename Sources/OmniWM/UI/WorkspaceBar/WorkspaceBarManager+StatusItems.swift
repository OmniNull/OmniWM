// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WorkspaceBarManager {
    func configureStatusItemBridge(for host: ShellWidgetHost) {
        host.onStatusItemsDemandChange = { [weak self] shown in
            self?.setShownStatusItems(shown)
        }
    }

    func setShownStatusItems(_ shown: Set<String>) {
        guard !shown.isEmpty || statusItemBridge != nil else { return }
        statusItems().setShown(shown)
    }

    func stopStatusItems() {
        statusItemBridge?.stop()
        statusItemBridge = nil
        statusItemBitmaps = ShellBitmapSet()
    }

    private func statusItems() -> StatusItemBridgeController {
        if let statusItemBridge { return statusItemBridge }
        let hiddenBar = controller?.hiddenBarController
        var windows: (@MainActor (MenuBarItemService) -> StatusItemWindows)?
        if let controller {
            windows = { StatusItemWindows.live(controller: controller, service: $0) }
        }
        let bridge = StatusItemBridgeController(
            access: .init(
                hiddenByBar: { [weak self] in self?.menuBarHold?.hidesMenuBar == true },
                autoHides: { [weak self] in self?.menuBarHold?.systemAutoHides == true },
                reveal: { [weak self] in await self?.menuBarHold?.beginStatusItemAccess(on: $0) == true },
                release: { [weak self] in self?.menuBarHold?.endStatusItemAccess() }
            ),
            reveal: { [weak hiddenBar] in hiddenBar?.beginRevealLease($0, ownerPID: $1) == true },
            conceal: { [weak hiddenBar] in hiddenBar?.endRevealLease($0) },
            windows: windows
        )
        bridge.onPublish = { [weak self] in self?.publishShellStatusItems($0) }
        bridge.onCursorWarp = { [weak self] in self?.controller?.mouseWarpHandler.noteProgrammaticCursorMove(to: $0) }
        statusItemBridge = bridge
        if let config = shellHost?.config { bridge.updateTargets(from: config) }
        return bridge
    }

    private func publishShellStatusItems(_ publication: StatusItemPublication) {
        guard let host = shellHost else { return }
        statusItemBitmaps.publish(publication.bitmaps) { host.resources.setBitmap($0, for: $1) }
        host.updateStatusItems(ShellStatusItemsData(items: publication.items))
    }

    func activateStatusItem(target raw: String, mode: StatusItemClickMode, reanchor: Bool, origin: ShellCommandOrigin) {
        let report = statusItemFailureReport(origin)
        guard origin.event.mouseClick else { return report("requires_click") }
        guard let target = StatusItemTarget(raw) else { return report("invalid_target") }
        let button: CGMouseButton = origin.event.button == .right ? .right : .left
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
            target: target, candidates: candidates, displayID: display, display: CGDisplayBounds(display),
            button: button, mode: mode, placement: reanchor ? statusItemPlacement(for: origin) : nil
        )
        request.concealed = isConcealed(target.bundleID)
        if let isCurrent = origin.isCurrent { request.isSourceCurrent = isCurrent }
        let menu = button == .left && mode == .menu ? statusItemMenu(for: origin) : nil
        statusItems().open(request, menu: menu, report: report)
    }

    private func isConcealed(_ bundleID: String) -> Bool {
        guard let controller else { return false }
        return controller.settings.effectiveHiddenBarEnabled && controller.hiddenBarController.isHidingAvailable
            && controller.settings.hiddenBar.hiddenBundleIDs.contains(bundleID)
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
