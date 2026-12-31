// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

struct WindowSwitcherItem: Equatable {
    let handle: WindowHandle
    private(set) var token: WindowToken
    var title: String
    let appName: String
    let icon: NSImage?
    var workspace: WindowSwitcherWorkspace
    var isMinimized: Bool

    init(
        handle: WindowHandle, title: String, appName: String, icon: NSImage?, workspace: WindowSwitcherWorkspace,
        isMinimized: Bool
    ) {
        self.handle = handle
        token = handle.id
        self.title = title
        self.appName = appName
        self.icon = icon
        self.workspace = workspace
        self.isMinimized = isMinimized
    }

    mutating func refreshToken() {
        token = handle.id
    }

    static func == (first: Self, second: Self) -> Bool {
        first.handle === second.handle && first.token == second.token && first.icon === second.icon
            && first.title == second.title && first.appName == second.appName
            && first.workspace == second.workspace && first.isMinimized == second.isMinimized
    }
}

@MainActor
final class WindowSwitcherController {
    private weak var controller: WMController?
    private let panel: WindowSwitcherPanel
    private let capture: OverviewThumbnailCapture
    private var previews = WindowSwitcherPreviews()
    private var isReconcilingPreviews = false
    private var isCapturing = false
    private var items: [WindowSwitcherItem] = []
    private var listed: [WindowSwitcherItem] = []
    private var selection = WindowSwitcherSelection()
    private let marker: WindowSwitcherMarker
    private let hasCaptureAccess: () -> Bool
    private let closeWindow: @MainActor (WMController, WindowHandle) -> Bool
    private var workspaceId: WorkspaceDescriptor.ID?
    private var visibleWorkspaceIds: Set<WorkspaceDescriptor.ID> = []
    private var look = WindowSwitcherLook.picture
    private var scope = WindowSwitcherScope.allWorkspaces
    private var current: WindowHandle?
    private var screenFrame = CGRect.zero
    private var scale: CGFloat = 2
    private let dismissalMonitor = PanelDismissalMonitor()
    private var generation: UInt64 = 0
    private let modifierFlags: () -> CGEventFlags
    private let armExternalSession: @MainActor (HotkeyCenter, CGEventFlags) -> UInt64?
    private(set) var isVisible = false

    init(
        controller: WMController,
        previewCapture: OverviewThumbnailCapture? = nil,
        marker: WindowSwitcherMarker = WindowSwitcherMarker(
            ring: WindowSwitcherRing(), spotlight: WindowSwitcherSpotlight()
        ),
        hasCaptureAccess: @escaping () -> Bool = { ScreenCapturePermissionMonitor.shared.isGranted },
        closeWindow: @escaping @MainActor (WMController, WindowHandle) -> Bool = {
            $0.windowActionHandler.closeWindow(handle: $1)
        },
        modifierFlags: @escaping () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) },
        armExternalSession: @escaping @MainActor (HotkeyCenter, CGEventFlags) -> UInt64? = {
            $0.beginExternalWindowSwitcherSession(holding: $1)
        }
    ) {
        self.controller = controller
        self.marker = marker
        self.hasCaptureAccess = hasCaptureAccess
        self.closeWindow = closeWindow
        self.modifierFlags = modifierFlags
        self.armExternalSession = armExternalSession
        panel = WindowSwitcherPanel(ownedWindowRegistry: controller.ownedWindowRegistry)
        capture = previewCapture ?? OverviewThumbnailCapture(consumer: .windowSwitcher)
        capture.onPreview = { [weak self] handle, frame in
            guard let self, isVisible, frame == nil || self.hasCaptureAccess() else { return }
            show(frame, for: handle)
        }
        capture.onReadinessChange = { [weak self] in self?.showReadiness() }
        panel.onSelect = { [weak self] token in
            guard let self, isVisible else { return }
            reconcileItems()
            guard selection.select(token) else { return render() }
            commit(focusOrigin: .pointerSelection)
        }
        marker.spotlight.onPictureClick = { [weak self] in self?.commit(focusOrigin: .pointerSelection) }
        panel.onCycleScope = { [weak self] in self?.handle(.cycleScope) }
        panel.onClose = { [weak self] token in self?.close(token) }
        panel.onVisibleItemsChanged = { [weak self] displayed in self?.captureVisibleItems(displayed) }
    }

    func handle(_ action: WindowSwitcherAction, generation: UInt64? = nil) {
        if case .begin = action {
            if isVisible { dismiss() }
            if let generation { self.generation = generation }
        } else if let generation, generation != self.generation {
            return
        }
        switch action {
        case let .begin(reverse, initialScope):
            begin(reverse: reverse, initialScope: initialScope)
        case let .cycle(reverse):
            cycle(reverse: reverse)
        case .cycleScope:
            guard isVisible else { return }
            scope = scope.next(offeringVisibleWorkspaces: visibleScopeAddsWorkspaces)
            controller?.settings.windowSwitcher.scope = scope
            reconcileItems()
            render()
        case let .moveRow(reverse):
            guard isVisible else { return }
            reconcileItems()
            selection.moveRow(columns: panel.columns, reverse: reverse)
            render()
        case .close:
            if let token = selection.selected { close(token) }
        case .commit:
            commit(focusOrigin: .keyboardOrProgrammatic)
        case .cancel:
            dismiss()
        }
    }

    func shutdown() {
        dismiss()
        capture.releaseCache(reason: .shutdown)
        marker.spotlight.shutdown()
        panel.close()
    }

    func dismiss() {
        controller?.hotkeys.cancelWindowSwitcherSession(generation: generation)
        capture.clear()
        isCapturing = false
        if controller?.settings.windowSwitcher.enabled != true || controller?.isLockScreenActive == true {
            capture.releaseCache()
        }
        items.removeAll()
        listed.removeAll()
        current = nil
        previews.removeAll()
        selection = WindowSwitcherSelection()
        guard isVisible else { return }
        isVisible = false
        controller?.surfaceReconciler.onPlacesChanged = nil
        marker.close()
        panel.hide()
        controller?.focusPolicyEngine.endLease(owner: .windowSwitcher)
        dismissalMonitor.stop()
    }
}

extension WindowSwitcherController {
    private func begin(reverse: Bool, initialScope: WindowSwitcherScope?) {
        guard let controller, controller.settings.windowSwitcher.enabled,
              !controller.isLockScreenActive, !controller.isOverviewOpen(),
              !controller.commandPaletteController.isVisible,
              let monitor = controller.monitorForInteraction()
        else {
            dismiss()
            return
        }
        prepareSelection(reverse: reverse, initialScope: initialScope, controller: controller, monitor: monitor)
        show(controller: controller)
    }

    @discardableResult
    private func prepareSelection(
        reverse: Bool, initialScope: WindowSwitcherScope?, controller: WMController, monitor: Monitor
    ) -> WindowToken? {
        workspaceId = controller.workspaceManager.activeWorkspaceOrFirst(on: monitor.id)?.id
        visibleWorkspaceIds = controller.workspaceManager.visibleWorkspaceIds()
        look = controller.settings.windowSwitcher.look
        scope = initialScope ?? controller.settings.windowSwitcher.scope
        screenFrame = monitor.visibleFrame
        scale = NSScreen.screens.first { $0.displayId == monitor.displayId }?.backingScaleFactor ?? 2
        let current = controller.focusedOrFrontmostWindowTokenForAutomation(
            preferFrontmostWhenExternalOrOwnedFocusActive: true
        ).map { listedToken($0, manager: controller.workspaceManager) }
        self.current = current.flatMap { controller.workspaceManager.handle(for: $0) }
        items = buildItems(controller: controller)
        listed = scopedItems()
        selection.begin(
            tokens: listed.map { $0.handle.id }, current: current, reverse: reverse,
            recent: listedRecency(manager: controller.workspaceManager)
        )
        return current
    }

    private func show(controller: WMController) {
        isVisible = true
        controller.focusPolicyEngine.beginLease(owner: .windowSwitcher, reason: "window_switcher", duration: nil)
        marker.ring.takeAccentColor()
        render()
        panel.present()
        dismissalMonitor.start(
            panels: [panel] + marker.spotlight.panels,
            isExemptWindow: { _ in false },
            containsPanelPoint: { [weak self] in
                $0 is WindowSwitcherPanel || self?.marker.spotlight.showsPicture(at: $1) == true
            },
            onDismiss: { [weak self] in self?.dismiss() }
        )
        controller.surfaceReconciler.onPlacesChanged = { [weak self] in self?.placesChanged(isAnimationTick: $0) }
    }

    private func buildItems(controller: WMController) -> [WindowSwitcherItem] {
        return controller.workspaceManager.allEntries().compactMap { entry -> WindowSwitcherItem? in
            guard !entry.observedState.isNativeWithdrawn || entry.observedState.isMinimized,
                  entry.target.hostedMetadata?.role.isSheet != true,
                  let handle = controller.workspaceManager.handle(for: entry.token),
                  controller.workspaceManager.descriptor(for: entry.workspaceId) != nil
            else { return nil }
            let presentation = controller.appInfoCache.presentation(
                for: entry, title: AXWindowService.titlePreferFast(windowId: UInt32(entry.windowId))
            )
            let title = presentation.title ?? ""
            return WindowSwitcherItem(
                handle: handle,
                title: title.isEmpty ? (presentation.name ?? "Window") : title,
                appName: presentation.name ?? "Unknown",
                icon: presentation.icon,
                workspace: WindowSwitcherWorkspace(),
                isMinimized: entry.observedState.isMinimized
            )
        }
    }

    private func scopedItems() -> [WindowSwitcherItem] {
        guard let controller else { return [] }
        let manager = controller.workspaceManager
        let byToken = Dictionary(uniqueKeysWithValues: items.map { ($0.handle.id, $0) })
        let scoped = manager.workspaces.enumerated().filter { _, workspace in
            switch scope {
            case .allWorkspaces: true
            case .visibleWorkspaces: visibleWorkspaceIds.contains(workspace.id)
            case .activeWorkspace: workspace.id == workspaceId
            }
        }
        .flatMap { position, workspace in
            let shownWorkspace = WindowSwitcherWorkspace(
                rawName: workspace.name, name: controller.settings.workspaces.displayName(for: workspace.name),
                index: position
            )
            return orderedEntries(in: workspace.id, manager: manager).compactMap { entry -> WindowSwitcherItem? in
                guard !entry.observedState.isNativeWithdrawn || entry.observedState.isMinimized,
                      var item = byToken[entry.token],
                      manager.handle(for: entry.token) === item.handle
                else { return nil }
                item.refreshToken()
                item.workspace = shownWorkspace
                item.isMinimized = entry.observedState.isMinimized
                if let metadata = entry.target.hostedMetadata {
                    item.title = metadata.title
                    if metadata.role == .main,
                       controller.shellAppWindowManager.activeSheet(for: entry.token) != nil
                    {
                        item.title += " — " + "Dialog open"
                    }
                }
                return item
            }
        }
        guard controller.settings.windowSwitcher.order == .lastUsed else { return scoped }
        return WindowSwitcherOrder.lastUsed.orderedItems(scoped, recent: listedRecency(manager: manager))
    }

    private func listedToken(_ token: WindowToken, manager: WorkspaceManager) -> WindowToken {
        guard let role = manager.entry(for: token)?.target.hostedMetadata?.role, role.isSheet else { return token }
        return manager.hostedFamilyRoot(for: token) ?? token
    }

    private func listedRecency(manager: WorkspaceManager) -> [WindowToken] {
        var seen: Set<WindowToken> = []
        return manager.windowFocusRecencyOrder.map { listedToken($0, manager: manager) }
            .filter { seen.insert($0).inserted }
    }

    private func orderedEntries(in workspaceId: WorkspaceDescriptor.ID, manager: WorkspaceManager) -> [WindowState] {
        let entries = manager.entries(in: workspaceId)
        if manager.activeLayoutKind(for: workspaceId) == .dwindle,
           let root = manager.dwindleEngine?.root(for: workspaceId)
        {
            let byToken = Dictionary(uniqueKeysWithValues: entries.map { ($0.token, $0) })
            var seen: Set<WindowToken> = []
            return (root.collectAllWindows() + entries.map(\.token)).compactMap { token in
                guard seen.insert(token).inserted else { return nil }
                return byToken[token]
            }
        }
        return WorkspaceEntryOrdering.orderedEntries(
            consume entries,
            topology: manager.layoutTopology(for: workspaceId)
        )
    }

    private func reconcileItems() {
        listed = scopedItems()
        selection.reconcile(tokens: listed.map { $0.handle.id })
    }

    @discardableResult
    private func cycle(reverse: Bool) -> ExternalCommandResult {
        guard isVisible else { return .noChange }
        let previous = selection.selected
        reconcileItems()
        if selection.selected == previous { selection.cycle(reverse: reverse) }
        render()
        guard selection.selected != nil else { return .notFound }
        return selection.selected == previous ? .noChange : .executed
    }

    private func render() {
        guard let controller else { return }
        panel.prepare(
            content: WindowSwitcherPanel.Content(
                look: look,
                items: listed,
                selected: selection.selected,
                scope: scope,
                current: current,
                hasCaptureAccess: hasCaptureAccess(),
                showsFooter: controller.settings.windowSwitcher.showFooter
            ),
            screenFrame: screenFrame
        )
        markSelection(controller)
    }

    private func markSelection(_ controller: WMController) {
        marker.mark(panel.tile(for: selection.selected), look: look, panel: panel, controller: controller)
        captureElsewhere(controller)
    }

    private func placesChanged(isAnimationTick: Bool) {
        guard isVisible, let controller else { return }
        guard isAnimationTick else { return markSelection(controller) }
        let tile = panel.tile(for: selection.selected)
        guard marker.follow(tile, look: look, panel: panel, controller: controller) else { return }
        captureElsewhere(controller, includesNext: false)
    }

    private func captureVisibleItems(_ displayed: [WindowSwitcherItem]) {
        guard let controller, let picture = panel.layout?.shape.picture, picture.width > 0 else { return }
        let manager = controller.workspaceManager
        capture(displayed, keeping: Set(manager.allEntries().compactMap { manager.handle(for: $0.token) })) { _ in
            picture
        }
    }

    private func captureElsewhere(_ controller: WMController, includesNext: Bool = true) {
        guard look == .place, let index = listed.firstIndex(where: { $0.handle.id == selection.selected })
        else { return }
        let chosen = listed[index], next = listed[(index + 1) % listed.count]
        let previous = listed[(index + listed.count - 1) % listed.count]
        let wanted = (marker.spotlight.target?.place == nil ? [chosen] : [])
            + (includesNext && listed.count > 1 && !marker.isOnScreen(next, controller: controller) ? [next] : [])
        guard !wanted.isEmpty || isCapturing else { return }
        capture(wanted, keeping: Set([previous, chosen, next].map(\.handle))) { [marker] in
            marker.pictureSize(of: $0, controller: controller)
        }
    }

    private func capture(
        _ wanted: [WindowSwitcherItem], keeping kept: Set<WindowHandle>, size: (WindowSwitcherItem) -> CGSize?
    ) {
        guard isVisible else { return }
        guard hasCaptureAccess() else {
            isCapturing = false
            capture.clear()
            capture.releaseCache()
            return showReadiness()
        }
        let requests = wanted.filter { !$0.isMinimized }.compactMap { item in
            size(item).map {
                OverviewPreviewRequest(
                    handle: item.handle, pixelWidth: Int($0.width * scale), pixelHeight: Int($0.height * scale)
                )
            }
        }
        guard !requests.isEmpty || isCapturing else { return }
        isReconcilingPreviews = true
        defer {
            isReconcilingPreviews = false
            showReadiness()
        }
        isCapturing = !requests.isEmpty
        previews.expect(requests)
        for request in requests { show(capture.preview(for: request.handle), for: request.handle) }
        capture.reconcile(
            represented: kept, visible: requests,
            prioritizing: requests.first { $0.handle.id == selection.selected }?.handle, firstFrameOnly: true
        )
    }

    private func show(_ candidate: OverviewPreviewFrame?, for handle: WindowHandle) {
        if look != .place {
            panel.updatePreview(previews.preview(for: handle, candidate: candidate), for: handle)
        } else if let candidate {
            marker.spotlight.fill(candidate, for: handle)
        }
    }

    private func showReadiness() {
        guard isVisible, !isReconcilingPreviews else { return }
        if !hasCaptureAccess() {
            previews.removeAll()
            panel.forgetPictures()
            marker.spotlight.forgetPicture()
        }
        panel.setCapturePending(capture.hasPendingFirstFrames)
    }

    func refreshWindows() {
        guard isVisible else { return }
        reconcileItems()
        render()
    }

    private func close(_ token: WindowToken) {
        guard isVisible, let controller else { return }
        reconcileItems()
        let target = selection.select(token) ? selectedHandle() : nil
        render()
        guard let target else { return }
        if !closeWindow(controller, target) { NSSound.beep() }
    }

    private func commit(focusOrigin: ManagedFocusOrigin) {
        guard isVisible else { return }
        let target = selectedHandle()
        dismiss()
        guard let target else { return }
        activate(target, focusOrigin: focusOrigin)
    }

    private func selectedHandle() -> WindowHandle? {
        listed.first { $0.handle.id == selection.selected }?.handle
    }

    @discardableResult
    private func activate(_ target: WindowHandle, focusOrigin: ManagedFocusOrigin) -> ExternalCommandResult {
        guard let controller else { return .ignoredDisabled }
        if controller.windowActionHandler
            .focusWindowFromBar(handle: target, focusOrigin: focusOrigin) { return .executed }
        NSSound.beep()
        return .windowActionFailed
    }

    private var visibleScopeAddsWorkspaces: Bool {
        if let workspaceId, visibleWorkspaceIds.contains(workspaceId) {
            return visibleWorkspaceIds.count > 1
        }
        return !visibleWorkspaceIds.isEmpty
    }

    func advanceFromAutomation(reverse: Bool, scope: WindowSwitcherScope?) -> ExternalCommandResult {
        guard let controller, controller.settings.windowSwitcher.enabled, !controller.isLockScreenActive
        else { return .ignoredDisabled }
        guard !controller.commandPaletteController.isVisible else { return .noChange }
        if isVisible { return cycle(reverse: reverse) }
        guard let monitor = controller.monitorForInteraction() else { return .notFound }

        let held = modifierFlags().intersection(WindowSwitcherInput.releaseModifiers)
        let current = prepareSelection(reverse: reverse, initialScope: scope, controller: controller, monitor: monitor)
        if !held.isEmpty, modifierFlags().contains(held),
           let sessionGeneration = armExternalSession(controller.hotkeys, held)
        {
            generation = sessionGeneration
            if modifierFlags().contains(held) {
                show(controller: controller)
                return .executed
            }
        }

        let target = selectedHandle()
        dismiss()
        guard let target else { return .notFound }
        if target.id == current, controller.workspaceManager.nativeManagedFocusToken == target.id,
           controller.workspaceManager.pendingFocusedToken == nil
        {
            return .noChange
        }
        return activate(target, focusOrigin: .keyboardOrProgrammatic)
    }
}
