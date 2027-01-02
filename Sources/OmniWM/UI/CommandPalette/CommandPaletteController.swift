// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import ApplicationServices
import Carbon
import Observation

@MainActor
@Observable
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private(set) var isVisible = false
    private(set) var isExpanded = false
    var actionFeedbackText: String?
    var applicationActions: CommandPaletteApplicationActions?
    var searchText = "" {
        didSet {
            if searchText != oldValue { actionFeedbackText = nil }
            if isVisible, isUnifiedSearch {
                unifiedSearchTextDidChange(from: oldValue)
            } else if isVisible, isLauncherMode {
                launcherSearchTextDidChange(from: oldValue)
            } else {
                if selectedMode == .windows, searchText != oldValue {
                    selectedItemID = nil
                }
                filterInputDidChange()
            }
            if !searchText.isEmpty {
                expandResults()
            }
        }
    }

    var isUnifiedSearch = false
    var offersUnifiedSearch = false
    var unifiedSearchedModes: [CommandPaletteMode] = []
    var unifiedResults = UnifiedSearchResults()
    var unifiedLearnedPicks: [UnifiedSearchPickKey] = []
    var unifiedSelectionFollowsFirstRow = true
    var unifiedPendingSearches: Set<CommandPaletteMode> = []
    var pendingUnifiedSelection: PendingUnifiedSelection?

    var selectedMode: CommandPaletteMode = .windows {
        didSet { if selectedMode != oldValue { activateSelectedMode() } }
    }

    var selectedItemID: CommandPaletteSelectionID? {
        didSet {
            if selectedItemID != oldValue {
                applicationActions = nil
                actionFeedbackText = nil
                loadSelectedClipboardPreview()
            }
        }
    }

    var windows: [CommandPaletteWindowItem] = [] {
        didSet {
            windowActionHint = nil
            shellRowCache.removeAll(keepingCapacity: true)
            filterInputDidChange()
        }
    }

    private(set) var menuItems: [MenuItemModel] = [] {
        didSet {
            shellMenuRowCache.removeAll(keepingCapacity: true)
            filterInputDidChange()
        }
    }

    private(set) var isMenuLoading = false
    var clipboardItems: [ClipboardPaletteItem] = [] {
        didSet {
            if case let .current(trigger, true, nil)? = pendingUnifiedSelection,
               unifiedSearchedModes.contains(.clipboard),
               clipboardItems != oldValue
            {
                pendingUnifiedSelection = .current(trigger, fromKeyboard: true, priorClipboardItems: oldValue)
            }
            shellClipboardRowCache.removeAll(keepingCapacity: true)
            filterInputDidChange()
        }
    }

    private(set) var commandItems: [CommandPaletteCommandItem] = [] {
        didSet {
            shellCommandRowCache.removeAll(keepingCapacity: true)
            filterInputDidChange()
        }
    }

    private(set) var filteredItems = CommandPaletteFilteredItems.windows([])

    var isClipboardHistoryEnabled = false
    var clipboardPreview: ClipboardPalettePreview?
    var clipboardPreviewImage: NSImage?
    var isClipboardPreviewLoading = false
    var clipboardErrorText: String?
    var selectionScrollRequest = 0

    var applicationSections: [LauncherSection<LauncherApplicationResult>] = [] {
        didSet { shellUnifiedRowCache.removeAll(keepingCapacity: true) }
    }

    var launcherFilter: LauncherFilter = .all
    var savedApplications: [UUID: LauncherApplicationResult] = [:]
    private var runningApplicationPaths: Set<String> = []
    var fileSections: [LauncherSection<LauncherFileResult>] = [] {
        didSet { shellUnifiedRowCache.removeAll(keepingCapacity: true) }
    }

    var applicationChips: [LauncherChip] = []
    var fileChips: [LauncherChip] = []
    var selectedApplicationChip: LauncherChip?
    var selectedFileChip: LauncherChip?
    var applicationViewStyle: LauncherViewStyle = .grid
    var fileViewStyle: LauncherViewStyle = .grid
    var isApplicationLoading = false
    var isFileLoading = false
    @ObservationIgnored var launcherColumnCount = 1
    var launcherScopeChipIndex = 0
    var launcherResultsFocused = false
    var launcherShowsPaths = false
    var isLauncherPreviewVisible = false
    var launcherRequestGeneration = 0
    var launcherPublishedGeneration = -1
    var pendingLauncherSelection: (generation: Int, trigger: CommandPaletteSelectionTrigger)?

    let environment: CommandPaletteEnvironment
    let presentation: CommandPalettePanel
    private var eventMonitor: Any?
    @ObservationIgnored private var runningApplicationsObservation: NSKeyValueObservation?
    @ObservationIgnored private(set) var keyboardTakenAt: TimeInterval = 0

    weak var wmController: WMController?
    let focusSession: CommandPaletteFocusSession
    let actionExecutor: CommandPaletteActionExecutor
    private let menuSession: CommandPaletteMenuSession
    private var isProgrammaticDismiss = false
    var isConfirmingClipboardClear = false
    var isPresentingModalPrompt = false
    var clipboardPreviewGeneration = 0
    @ObservationIgnored var shellObservationGeneration = 0
    @ObservationIgnored var windowActionHint: (token: WindowToken, available: Bool)?
    @ObservationIgnored var shellRowCache: [WindowToken: ShellCommandPaletteData.Row] = [:]
    @ObservationIgnored var shellCommandRowCache: [String: ShellCommandPaletteData.Row] = [:]
    @ObservationIgnored var shellMenuRowCache: [UUID: ShellCommandPaletteData.Row] = [:]
    @ObservationIgnored var shellClipboardRowCache: [UUID: ShellCommandPaletteData.Row] = [:]
    @ObservationIgnored let nativeMenu = CommandPaletteNativeMenu()
    @ObservationIgnored var shellPreviewCache: CommandPaletteShellPreviewCache?
    @ObservationIgnored var shellUnifiedRowCache: [CommandPaletteSelectionID: ShellCommandPaletteData.Row] = [:]
    @ObservationIgnored var shellRowKeys: [CommandPaletteSelectionID: String] = [:]
    @ObservationIgnored var shellUnifiedKeySequence = 0
    @ObservationIgnored var shellSelectionIndex: [String: CommandPaletteSelectionID] = [:]
    @ObservationIgnored var shellImageCache: [CommandPaletteSelectionID: CommandPaletteShellImage] = [:]
    @ObservationIgnored var shellImageSequence = 0
    @ObservationIgnored var shellFileIconRequests: [CommandPaletteShellFileIconRequest] = []
    @ObservationIgnored var shortcuts: PresentationShortcuts = .defaults
    @ObservationIgnored var shellHeaderCache: CommandPaletteShellHeader?
    @ObservationIgnored var shellLauncherRowCache: [CommandPaletteSelectionID: CommandPaletteShellLauncherRow] = [:]
    @ObservationIgnored var shellGridKeys: [String: String] = [:]
    @ObservationIgnored var shellLauncherToolbarCache: CommandPaletteShellLauncherToolbar?
    @ObservationIgnored var shellFilePreviewCache: CommandPaletteShellFilePreviewCache?
    @ObservationIgnored var launcherQuickLook: ShellDesktopPlatform.Presentation?
    @ObservationIgnored var launcherPreviewReservation: ShellDesktopPresentations.Reservation?
    @ObservationIgnored var shellDesktopFocus: UInt64?
    @ObservationIgnored weak var deferredShellSource: WorkspaceBarManager?

    enum DismissReason {
        case cancel
        case selection
        case deactivation
        case superseded
        case failure
    }

    init(
        motionPolicy: MotionPolicy,
        environment: CommandPaletteEnvironment = .init(),
        ownedWindowRegistry: OwnedWindowRegistry = .shared,
        pointer: CommandPalettePanel.Pointer = .init()
    ) {
        self.environment = environment
        menuSession = CommandPaletteMenuSession(environment: environment)
        let focusSession = CommandPaletteFocusSession(environment: environment)
        self.focusSession = focusSession
        actionExecutor = CommandPaletteActionExecutor(environment: environment, focusSession: focusSession)
        presentation = CommandPalettePanel(motionPolicy: motionPolicy, registry: ownedWindowRegistry, pointer: pointer)
        super.init()
    }

    func toggle(wmController: WMController, mode: CommandPaletteMode? = nil) {
        guard isVisible else {
            show(wmController: wmController, mode: mode)
            return
        }
        if let mode, wmController.settings.commandPalette.disabledModes.contains(mode) { return }
        if let mode, isUnifiedSearch {
            leaveUnifiedSearch(to: mode)
        } else if let mode, mode != selectedMode {
            selectedMode = mode
        } else {
            dismiss(reason: .cancel)
        }
    }

    func show(wmController: WMController, mode: CommandPaletteMode? = nil) {
        if let mode, wmController.settings.commandPalette.disabledModes.contains(mode) { return }
        actionExecutor.cancelPendingCommand()
        if isVisible {
            dismiss(reason: .superseded)
        }

        guard let initialMode = beginFocusSession(wmController: wmController, requestedMode: mode) else { return }
        windows = CommandPaletteSearch.buildWindowItems(
            from: wmController, focusedWindow: focusSession.restoreFocusTarget
        )
        menuItems = []
        isClipboardHistoryEnabled = environment.isClipboardHistoryEnabled(wmController)
        clipboardItems = isClipboardHistoryEnabled ? environment.clipboardItems(wmController) : []
        clipboardErrorText = nil
        CommandPaletteSearch.observeCommandItems(from: wmController) { [weak self] in self?.commandItems = $0 }
        menuSession.resetCache()
        isMenuLoading = false
        resetLauncherState(settings: wmController.settings)
        beginUnifiedSearchSession(requestedMode: mode, settings: wmController.settings)
        searchText = ""
        selectedItemID = nil
        menuSession.invalidate()

        guard let panel = preparePresentation(wmController) else { return }
        presentation.shell?.beginSession()

        presentation.position(panel)
        isExpanded = false

        if !isUnifiedSearch {
            selectedMode = initialMode
            if mode != nil { wmController.settings.commandPaletteLastMode = initialMode }
        }

        installEventMonitor()
        syncLauncherPaths()

        isVisible = true
        claimPaletteInput(wmController)
        environment.observeClipboardItems(wmController) { [weak self] items in
            guard let self, self.isVisible else { return }
            self.isClipboardHistoryEnabled = self.environment.isClipboardHistoryEnabled(wmController)
            self.clipboardItems = self.isClipboardHistoryEnabled ? items : []
        }
        updateSelectionAfterFilterChange()
        loadSelectedClipboardPreview()
        syncShellContent()
        panel.orderFrontRegardless()
        takeKeyboard(panel)
        presentation.reveal(panel)

        let opensExpanded = wmController.settings.commandPalette.openExpanded
        let searchesLauncher = isLauncherMode && !isUnifiedSearch
        if isUnifiedSearch || selectedMode == .menu { loadMenuItemsIfNeeded() }
        if searchesLauncher || (opensExpanded && (!isUnifiedSearch || showsUnifiedWindowList)) { expandResults() }
        if searchesLauncher { startLauncherSearch() }
    }

    private func preparePresentation(_ wmController: WMController) -> NSPanel? {
        if presentation.panel == nil {
            presentation.create(controller: self)
        }
        guard presentation.prepareShell(from: wmController.workspaceBarManager, controller: self, checksFiles: false)
        else {
            dismiss(reason: .failure)
            return nil
        }
        return presentation.panel
    }

    func activateSelectedMode() {
        applicationActions = nil
        guard let mode = resolvedInitialMode(selectedMode) else {
            dismiss(reason: .superseded)
            return
        }
        guard mode == selectedMode else { selectedMode = mode
            return
        }
        closeLauncherQuickLook()
        presentation.shell?.beginSession()
        finishShellFileIconDemand([])
        refreshFilteredItems()
        invalidateLauncherSearch()
        launcherResultsFocused = false
        selectedItemID = nil
        expandResults()
        wmController?.settings.commandPaletteLastMode = selectedMode
        if selectedMode == .menu {
            loadMenuItemsIfNeeded()
        } else if selectedMode == .clipboard {
            refreshClipboardItems()
        } else if isLauncherMode {
            startLauncherSearch()
        }
        updateSelectionAfterFilterChange()
        if isVisible { syncShellContent() }
    }
}

extension CommandPaletteController {
    func filterInputDidChange() {
        if isUnifiedSearch {
            refreshUnifiedResults()
        } else {
            refreshFilteredItems()
        }
        updateSelectionAfterFilterChange()
    }

    private func refreshFilteredItems() {
        filteredItems = switch selectedMode {
        case .windows:
            .windows(CommandPaletteSearch.filterWindowItems(windows, query: searchText))
        case .menu:
            .menu(CommandPaletteSearch.filterMenuItems(menuItems, query: searchText))
        case .clipboard:
            .clipboard(CommandPaletteSearch.filterClipboardItems(clipboardItems, query: searchText))
        case .commands:
            .commands(CommandPaletteSearch.filterCommandItems(commandItems, query: searchText))
        case .applications,
             .files:
            .launcher
        }
    }

    func loadMenuItemsIfNeeded() {
        guard isVisible, isMenuSearched else { return }
        guard isMenuModeAvailable else {
            menuItems = []
            isMenuLoading = false
            return
        }
        menuSession.load(target: focusSession.menuFocusTarget, canStart: { [weak self] in
            self?.isVisible == true && self?.isMenuSearched == true
        }, canPublish: { [weak self] in
            self?.isVisible == true
        }, publish: { [weak self] publication in
            guard let self else { return }
            switch publication {
            case .loading:
                self.isMenuLoading = true
                self.menuItems = []
            case let .loaded(items):
                self.menuItems = items
                self.isMenuLoading = false
            }
        })
    }

    func dismissForLauncherSelection() {
        dismiss(reason: .selection)
    }

    func expandResults() {
        guard isVisible, !isExpanded, let panel = presentation.panel else { return }
        isExpanded = true
        presentation.expand(panel)
    }

    func dismiss(reason: DismissReason) {
        let wasVisible = isVisible
        if reason == .failure { deferredShellSource = nil }
        nativeMenu.cancel()
        applicationActions = nil
        shellPreviewCache = nil
        shellImageCache.removeAll(keepingCapacity: true)
        finishShellFileIconDemand([])
        removeEventMonitor()
        invalidateLauncherSearch()
        isVisible = false
        runningApplicationsObservation = nil
        runningApplicationPaths = []
        closeLauncherQuickLook()
        clipboardPreviewGeneration &+= 1
        clipboardPreview = nil
        clipboardPreviewImage = nil
        isClipboardPreviewLoading = false
        isMenuLoading = false
        menuSession.invalidate()
        if let wmController {
            releasePaletteSession(wmController)
        }
        if let shell = presentation.shell {
            shell.publish(shellData(size: presentation.shellLayoutSize(expanded: false)))
            shell.setVisible(false)
        }

        var defersContentClear = false
        if let panel = presentation.panel {
            presentation.rememberPlacement(panel, expanded: isExpanded)
            isProgrammaticDismiss = true
            if case .cancel = reason, presentation.animatesPresentation {
                defersContentClear = true
                isExpanded = false
                presentation.dismiss(panel) { [weak self] in
                    self?.clearPresentedContent()
                }
            } else {
                panel.orderOut(nil)
                isExpanded = false
            }
            isProgrammaticDismiss = false
        }

        let restoresFocus = reason == .cancel || (reason == .failure && wasVisible)
        let restoreTarget = restoresFocus ? focusSession.restoreFocusTarget : nil

        focusSession.clear()
        wmController = nil
        if !defersContentClear {
            clearPresentedContent()
        }

        if let restoreTarget {
            _ = focusSession.focus(target: restoreTarget)
        }
    }

    private func claimPaletteInput(_ wmController: WMController) {
        wmController.focusPolicyEngine.beginLease(owner: .commandPalette, reason: "command_palette", duration: nil)
        updatePaletteShortcuts(for: wmController)
    }

    private func releasePaletteSession(_ wmController: WMController) {
        wmController.configScript?.onCommandsChanged = nil
        environment.observeClipboardItems(wmController, nil)
        wmController.focusPolicyEngine.endLease(owner: .commandPalette)
        wmController.hotkeys.setPaletteShortcutChords([])
    }

    private func clearPresentedContent() {
        menuSession.resetCache()
        actionFeedbackText = nil
        searchText = ""
        selectedItemID = nil
        windows = []
        menuItems = []
        clipboardItems = []
        commandItems = []
        shellRowKeys.removeAll(keepingCapacity: true)
        shellGridKeys.removeAll(keepingCapacity: true)
        clearShellLauncherRows()
        isClipboardHistoryEnabled = false
        if let source = deferredShellSource {
            prewarmShell(from: source)
        }
    }

    func isRunning(_ application: LauncherApplicationResult) -> Bool {
        if runningApplicationsObservation == nil { observeRunningApplications() }
        return runningApplicationPaths.contains(application.resolvedBundlePath)
    }

    private func observeRunningApplications() {
        runningApplicationsObservation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, isVisible else { return }
                runningApplicationPaths = environment.runningApplicationPaths()
            }
        }
        runningApplicationPaths = environment.runningApplicationPaths()
    }

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.localEvents) { [weak self] event in
            guard let self, isVisible else { return event }
            return consumesLocalEvent(event) ? nil : event
        }
    }

    func handlesLocalKey(_ event: NSEvent) -> Bool {
        !isPresentingModalPrompt && !nativeMenu.isTracking
            && ((launcherQuickLook == nil && shellDesktopFocus == nil) || event.window === presentation.panel)
    }

    private func removeEventMonitor() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    func restoreKeyWindowAfterModalPrompt() {
        if isVisible, let panel = presentation.panel { takeKeyboard(panel) }
    }

    func takeKeyboard(_ window: NSWindow) {
        keyboardTakenAt = ProcessInfo.processInfo.systemUptime
        window.makeKey()
    }
}

extension CommandPaletteController {
    func windowDidChangeBackingProperties(_: Notification) {
        guard let panel = presentation.panel else { return }
        presentation.backingPropertiesChanged(panel)
        if isVisible { publishShellData() }
    }

    func windowDidResize(_: Notification) {
        guard isVisible, let panel = presentation.panel else { return }
        presentation.liveResized(panel, expanded: isExpanded)
        publishShellData()
    }

    func windowDidResignKey(_: Notification) {
        guard isVisible, !isProgrammaticDismiss, !isConfirmingClipboardClear, !isPresentingModalPrompt,
              !nativeMenu.isTracking, launcherQuickLook == nil, shellDesktopFocus == nil
        else {
            return
        }
        dismiss(reason: .deactivation)
    }
}
