// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import QuartzCore

@MainActor
final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var menuHost: StatusMenuHost?
    private var scrollMonitor: Any?
    private var menuBarAppearanceObservation: NSKeyValueObservation?
    private var menuBarColorsObservation: NSObjectProtocol?
    private var displayedWorkspace: WMController.StatusBarWorkspaceSummary?
    private var workspacePillImageCache: (key: WorkspacePillImageKey, image: NSImage)?

    private let hiddenBarController: HiddenBarController
    private let settings: SettingsStore
    private let cliManager: AppCLIManager?
    private let updateCoordinator: (any AppUpdateCoordinating)?
    private let statusItemDefaults: UserDefaults
    private let communityService: CommunityCatalogService
    private let recordingPulseKey = "omniwm.recordingPulse"
    private weak var controller: WMController?
    private(set) var communityBadge = StatusBadgeCache<StatusIconKey>()
    private var communityUpdatesWaiting = false

    var settingsMenuModel: StatusMenuModel? {
        menuHost?.model
    }

    var statusButton: NSStatusBarButton? {
        statusItem?.button
    }

    init(
        settings: SettingsStore,
        controller: WMController,
        hiddenBarController: HiddenBarController,
        cliManager: AppCLIManager? = nil,
        updateCoordinator: (any AppUpdateCoordinating)? = nil,
        statusItemDefaults: UserDefaults = .standard,
        communityService: CommunityCatalogService = .shared
    ) {
        self.hiddenBarController = hiddenBarController
        self.settings = settings
        self.cliManager = cliManager
        self.updateCoordinator = updateCoordinator
        self.statusItemDefaults = statusItemDefaults
        self.communityService = communityService
        self.controller = controller
        super.init()
    }

    func setup() {
        guard menuHost == nil else { return }
        installOwnedStatusItems()
    }

    static let maxStatusBarAppNameLength = 15

    private func installOwnedStatusItems() {
        guard menuHost == nil, let controller else { return }

        StatusItemPersistence.repairOwnedRestoreState(
            defaults: statusItemDefaults,
            screenFrames: NSScreen.screens.map(\.frame)
        )

        let model = StatusMenuModel(settings: settings, controller: controller, communityService: communityService)
        model.ipcMenuEnabled = cliManager != nil
        model.cliManager = cliManager
        model.updateCoordinator = updateCoordinator
        model.checkForUpdatesAction = { [weak self] in
            self?.updateCoordinator?.checkForUpdatesManually()
        }
        let host = StatusMenuHost(model: model, controller: controller)
        host.isExemptWindow = { [weak hiddenBarController] in
            hiddenBarController?.statusItems.ownsStatusItemWindow($0) == true
                || WorkspaceBarMenuButton.contains(NSApp.currentEvent, in: $0)
        }
        menuHost = host
        communityUpdatesWaiting = communityService.updateCount > 0
        communityService.onUpdateCountChange = { [weak self] count in
            guard let self, communityUpdatesWaiting != (count > 0) else { return }
            communityUpdatesWaiting = count > 0
            refreshWorkspaces()
        }

        hiddenBarController.setup()
        if settings.statusBar.enabled { installStatusItem() }
        updateMenuBarAppearance()
    }

    enum StatusItemClickRoute {
        case hiddenIconsBar
        case menu
    }

    nonisolated static func clickRoute(isRightClick: Bool, optionHeld: Bool) -> StatusItemClickRoute {
        isRightClick || optionHeld ? .hiddenIconsBar : .menu
    }

    nonisolated static func labeledImagePosition(
        showIcon: Bool,
        hasStateIcon: Bool,
        showLayout: Bool = false
    ) -> NSControl.ImagePosition {
        showIcon || hasStateIcon || showLayout ? .imageLeft : .noImage
    }

    @objc private func handleClick(_ button: NSStatusBarButton) {
        routeClick(event: NSApp.currentEvent, anchor: button)
    }

    static func scrollOffset(for event: NSEvent, over button: NSStatusBarButton) -> Int? {
        guard let window = button.window, event.window === window,
              button.bounds.contains(button.convert(event.locationInWindow, from: nil)),
              event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]),
              event.phase.isEmpty, event.momentumPhase.isEmpty,
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        else { return nil }
        let dy = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        return dy < 0 ? 1 : -1
    }

    func routeClick(
        event: NSEvent?,
        anchor: NSView,
        edge: PopupAttachment.Edge = .below,
        monitorId: Monitor.ID? = nil
    ) {
        guard let window = anchor.window else { return }
        routeClick(
            route: Self.clickRoute(
                isRightClick: event?.type == .rightMouseUp,
                optionHeld: event?.modifierFlags.contains(.option) == true
            ),
            anchorFrame: window.convertToScreen(anchor.convert(anchor.bounds, to: nil)),
            screen: window.screen,
            edge: edge,
            monitorId: monitorId
        )
    }

    func routeClick(
        route: StatusItemClickRoute,
        anchorFrame: CGRect,
        screen: NSScreen?,
        edge: PopupAttachment.Edge,
        monitorId: Monitor.ID?
    ) {
        switch route {
        case .hiddenIconsBar:
            controller?.toggleHiddenBarPanel(
                on: monitorId,
                attachment: PopupAttachment(sourceFrame: anchorFrame, edge: edge)
            )
        case .menu:
            hiddenBarController.dismissPanel()
            menuHost?.toggle(anchorFrame: anchorFrame, screen: screen, edge: edge)
        }
    }

    func dismissPanel() {
        menuHost?.dismiss()
    }

    func openSettings(section: SettingsSection, anchor: String? = nil) {
        guard let controller else { return }
        SettingsWindowController.shared.show(
            settings: settings,
            controller: controller,
            updateCoordinator: updateCoordinator,
            section: section,
            anchor: anchor
        )
    }

    func handleTraceCaptureStateChange() {
        refreshWorkspaces()
    }

    private func updateButtonAppearance(
        _ button: NSStatusBarButton,
        controller: WMController?,
        summary: WMController.StatusBarWorkspaceSummary?,
        hasStateIcon: Bool,
        pills: [StatusBarWorkspacePill]
    ) {
        button.wantsLayer = true
        button.contentTintColor = nil
        let layout = settings.statusBar.showLayout ? summary?.layout : nil
        let hasLayoutBadge = layout == .dwindle && pills.contains { $0.isFocused && $0.badges.contains(.dwindle) }
        let icon = StatusIconKey(
            profile: controller?.traceCaptureStatus.profile,
            secureInput: controller?.isSecureInputIndicated == true,
            inputUnavailable: controller?.inputTapIssue != nil,
            mode: controller?.keyboardModeKind ?? .normal,
            modeName: controller?.keyboardModeName,
            layout: hasLayoutBadge ? nil : layout,
            showIcon: settings.statusBar.showIcon,
            hasStateIcon: hasStateIcon
        )
        if icon.profile == .problem {
            applyRecordingPulse(to: button, animationsEnabled: controller?.motionPolicy.animationsEnabled != false)
        } else {
            button.layer?.removeAnimation(forKey: recordingPulseKey)
            button.layer?.opacity = 1
        }
        let image = workspacePillImage(pills, icon: icon, appearance: button.effectiveAppearance)
        if button.image !== image { button.image = image }
        button.toolTip = Self.statusToolTip(icon)
        updateButtonAccessibility(button, controller: controller, summary: summary, layout: icon.layout, pills: pills)
    }

    private func applyRecordingPulse(to button: NSStatusBarButton, animationsEnabled: Bool) {
        guard animationsEnabled else {
            button.layer?.removeAnimation(forKey: recordingPulseKey)
            button.layer?.opacity = 1
            return
        }
        guard button.layer?.animation(forKey: recordingPulseKey) == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1.0
        pulse.toValue = 0.3
        pulse.duration = 0.7
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        button.layer?.add(pulse, forKey: recordingPulseKey)
    }

    static func truncatedStatusBarAppName(_ appName: String) -> String {
        guard appName.count > maxStatusBarAppNameLength else { return appName }
        return String(appName.prefix(maxStatusBarAppNameLength)) + "\u{2026}"
    }

    private func updateButtonAccessibility(
        _ button: NSStatusBarButton,
        controller: WMController?,
        summary: WMController.StatusBarWorkspaceSummary?,
        layout: ActiveLayoutKind?,
        pills: [StatusBarWorkspacePill]
    ) {
        let workspaceLabel = settings.statusBar.showsWorkspace ? summary.map {
            settings.statusBar.useWorkspaceId ? $0.workspaceRawName : $0.workspaceLabel
        } : nil
        button.setAccessibilityLabel("OmniWM")
        button.setAccessibilityValue(
            Self.statusButtonAccessibilityValue(
                workspaceLabel: workspaceLabel,
                focusedAppName: summary?.focusedAppName,
                isRecording: controller?.isTraceCaptureActive == true,
                isSecureInputActive: controller?.isSecureInputIndicated == true,
                layout: layout,
                pills: pills
            )
        )
        button.setAccessibilityHelp("Press to open OmniWM controls.")
    }

    func refreshWorkspaces(onlyIfWorkspaceChanged: Bool = false) {
        guard let button = statusButton else { return }

        let controller = controller
        let summary = settings.statusBar.showsWorkspace || settings.statusBar.showLayout
            ? controller?.activeStatusBarWorkspaceSummary()
            : nil
        let pills = settings.statusBar.pillStyle ? controller?.statusBarWorkspacePills() ?? [] : []
        if onlyIfWorkspaceChanged, displayedWorkspace == summary, pills == (workspacePillImageCache?.key.pills ?? []) {
            return
        }
        displayedWorkspace = summary
        let modeTitle = Self.keyboardModeTitle(
            controller?.keyboardModeKind ?? .normal,
            name: controller?.keyboardModeName
        )
        let hasStateIcon = controller?.traceCaptureStatus.profile != nil || controller?.isSecureInputIndicated == true
            || controller?.inputTapIssue != nil || modeTitle != nil
        updateButtonAppearance(
            button,
            controller: controller,
            summary: summary,
            hasStateIcon: hasStateIcon,
            pills: pills
        )

        if !pills.isEmpty {
            let appName = summary?.focusedAppName.map(Self.truncatedStatusBarAppName)
            let labels = [modeTitle, appName].compactMap { $0 }.joined(separator: " · ")
            button.title = labels.isEmpty ? "" : " \(labels)"
            button.imagePosition = labels.isEmpty ? .imageOnly : .imageLeft
            return
        }

        guard let summary else {
            button.title = modeTitle.map { " \($0)" } ?? ""
            button.imagePosition = modeTitle == nil ? .imageOnly : .imageLeft
            return
        }

        let workspaceLabel = settings.statusBar.showWorkspaceName
            ? (settings.statusBar.useWorkspaceId ? summary.workspaceRawName : summary.workspaceLabel) : nil
        let title = Self.statusButtonTitle(
            workspaceLabel: workspaceLabel,
            focusedAppName: summary.focusedAppName,
            modeTitle: modeTitle
        )
        button.title = title
        button.imagePosition = Self.labeledImagePosition(
            showIcon: settings.statusBar.showIcon,
            hasStateIcon: hasStateIcon,
            showLayout: settings.statusBar.showLayout
        )
    }

    func cleanup() {
        cleanupOwnedStatusItems()
    }

    private func cleanupOwnedStatusItems() {
        dismissPanel()
        menuHost = nil
        communityService.onUpdateCountChange = nil
        hiddenBarController.cleanup()
        controller?.workspaceBarManager.menuBarIsDark = false
        removeStatusItem()
    }
}

extension StatusBarController {
    func applyStatusItemVisibility() {
        guard menuHost != nil, settings.statusBar.enabled != (statusItem != nil) else { return }
        if settings.statusBar.enabled { installStatusItem() } else { removeStatusItem() }
        updateMenuBarAppearance()
    }

    private func installStatusItem() {
        guard statusItem == nil else { return }
        let ownedStatusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        StatusItemPersistence.configureMandatoryItem(ownedStatusItem, as: .main)
        statusItem = ownedStatusItem

        guard let button = statusButton else { return }
        button.image = OmniWMBrandMark.statusItemImage(pointSize: Self.statusIconPointSize)
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, menuHost?.isVisible == false, let controller, let button = statusButton,
                  let offset = Self.scrollOffset(for: event, over: button),
                  let displayId = button.window?.screen?.displayId
            else { return event }
            let monitor = Monitor.ID(displayId: displayId)
            return controller.workspaceNavigationHandler.scrollStatusItem(by: offset, on: monitor) ? nil : event
        }
        button.setAccessibilityElement(true)
        menuBarAppearanceObservation = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.updateMenuBarAppearance() }
        }
        menuBarColorsObservation = NotificationCenter.default.addObserver(
            forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.statusBar.pillStyle else { return }
                self.workspacePillImageCache = nil
                self.refreshWorkspaces()
            }
        }
        hiddenBarController.statusItems.bind(omniButton: button)
        refreshWorkspaces()
    }

    private func removeStatusItem() {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        menuBarAppearanceObservation = nil
        if let menuBarColorsObservation {
            NotificationCenter.default.removeObserver(menuBarColorsObservation)
            self.menuBarColorsObservation = nil
        }
        displayedWorkspace = nil
        workspacePillImageCache = nil
        guard let item = statusItem else { return }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
    }

    func updateMenuBarAppearance() {
        guard let manager = controller?.workspaceBarManager else { return }
        manager.menuBarIsDark = statusButton.map { WorkspaceBarManager.isDark($0.effectiveAppearance) }
            ?? WMController.effectiveAppearanceUsesDarkAqua
        manager.refreshMenuBarAppearance()
        if let cached = workspacePillImageCache, let button = statusButton,
           cached.key.appearance != button.effectiveAppearance.name
        {
            refreshWorkspaces()
        }
    }
}

extension StatusBarController {
    private struct WorkspacePillImageKey: Equatable {
        let pills: [StatusBarWorkspacePill]
        let icon: StatusIconKey
        let appearance: NSAppearance.Name
        let communityUpdatesWaiting: Bool
    }

    private func workspacePillImage(
        _ pills: [StatusBarWorkspacePill], icon: StatusIconKey, appearance: NSAppearance
    ) -> NSImage? {
        guard !pills.isEmpty else {
            workspacePillImageCache = nil
            return statusIconImage(icon)
        }
        let key = WorkspacePillImageKey(
            pills: pills, icon: icon, appearance: appearance.name, communityUpdatesWaiting: communityUpdatesWaiting
        )
        if let cached = workspacePillImageCache, cached.key == key { return cached.image }
        let leadingImage = icon.hasStateIcon || icon.showIcon || icon.layout != nil ? statusIconImage(icon) : nil
        let image = StatusBarWorkspacePill.image(pills: pills, leadingImage: leadingImage)
        workspacePillImageCache = (key, image)
        return image
    }

    private func statusIconImage(_ icon: StatusIconKey) -> NSImage? {
        communityUpdatesWaiting ? communityBadge.badged(key: icon) { Self.statusImage(icon) } : Self.statusImage(icon)
    }

    struct StatusIconKey: Equatable {
        let profile: TraceCaptureProfile?
        let secureInput: Bool
        var inputUnavailable = false
        let mode: KeyboardModeKind
        let modeName: String?
        let layout: ActiveLayoutKind?
        let showIcon: Bool
        let hasStateIcon: Bool
    }

    static func statusImage(_ icon: StatusIconKey) -> NSImage? {
        let base = statusBaseImage(icon)
        guard icon.hasStateIcon, let layout = icon.layout else { return base }
        return statusButtonImage(icon: base, layout: layout)
    }

    static func statusToolTip(_ icon: StatusIconKey) -> String? {
        switch icon.profile {
        case .problem: return "OmniWM — recording diagnostics (auto-stops in 10 min)"
        case .performance: return "OmniWM — measuring performance (auto-stops in 10 min)"
        case nil: break
        }
        if icon.inputUnavailable { return "Some input features are unavailable. Open Diagnostics for details." }
        if icon.secureInput { return "Secure Input is on: Option shortcuts are paused" }
        if icon.mode != .normal { return keyboardModeToolTip(icon.mode, name: icon.modeName) }
        return icon.layout.map(layoutDisplayName)
    }

    private static func statusBaseImage(_ icon: StatusIconKey) -> NSImage? {
        switch icon.profile {
        case .problem:
            return stateSymbol(
                "record.circle.fill", color: .systemRed,
                description: "OmniWM, recording diagnostics"
            )
        case .performance:
            return stateSymbol(
                "gauge.with.dots.needle.67percent", color: .systemBlue,
                description: "OmniWM, measuring performance"
            )
        case nil: break
        }
        if icon.inputUnavailable {
            return stateSymbol(
                "exclamationmark.triangle.fill", color: .systemOrange,
                description: "OmniWM, some input features are unavailable"
            )
        }
        if icon.secureInput {
            let image = OmniWMBrandMark.secureInputStatusImage(pointSize: statusIconPointSize, tint: .labelColor)
            image.accessibilityDescription = "OmniWM, Secure Input is on"
            return image
        }
        if icon.mode != .normal { return keyboardModeStatusImage(icon.mode, name: icon.modeName) }
        if let layout = icon.layout { return icon.showIcon ? brandedLayoutImage(layout) : layoutGlyph(layout) }
        return OmniWMBrandMark.statusItemImage(pointSize: statusIconPointSize)
    }

    private static func stateSymbol(_ name: String, color: NSColor, description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
        image?.isTemplate = false
        return image
    }
}
