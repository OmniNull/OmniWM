// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC
import OmniWMScriptHost

enum ShellPlacement: Sendable {
    case bar
    case island
}

struct ShellBarKey: Hashable, Sendable {
    let monitor: Monitor.ID
    var island = WorkspaceBarIslandSlice.all
    var placement = ShellPlacement.bar
}

struct ShellCommandOrigin {
    let monitor: Monitor.ID
    var anchor: ShellAnchor?
    var event = ShellEvent()
    var widget: String?
    var command: String?
    var island = false
    var isCurrent: (@MainActor @Sendable () -> Bool)?
    var report: (@MainActor @Sendable (String) -> Void)?
}

enum StatusItemClickMode: String, Sendable {
    case menu
    case native
}

enum ShellRequest: Equatable, Sendable {
    static let statusMenuCommand = "shell menu"

    case command(IPCCommandRequest)
    case window(IPCWindowRequest)
    case statusMenu
    case menu(MenuContent)
    case moveFocusedWindow(target: String)
    case hiddenBarActivate(item: String)
    case statusItemActivate(target: String, mode: StatusItemClickMode, reanchor: Bool)

    init?(words: [String]) {
        if words == ["shell", "menu"] {
            self = .statusMenu
        } else if words == ["menu", "apple"] {
            self = .menu(.apple)
        } else if words == ["menu", "app"] {
            self = .menu(.application)
        } else if words.count == 3, words[0] == "hidden-bar", words[1] == "activate" {
            self = .hiddenBarActivate(item: words[2])
        } else if words.count >= 3, words.count <= 5, words[0] == "status-item", words[1] == "activate" {
            let mode: StatusItemClickMode
            if words.count >= 4 {
                guard let choice = StatusItemClickMode(rawValue: words[3]) else { return nil }
                mode = choice
            } else {
                mode = .menu
            }
            let reanchor = words.count >= 5 ? words[4] != "0" : true
            self = .statusItemActivate(target: words[2], mode: mode, reanchor: reanchor)
        } else if words.first == "window" {
            guard let request = IPCWindowRequest(actionWords: Array(words.dropFirst())) else { return nil }
            self = .window(request)
        } else {
            guard let request = IPCCommandRequest(commandWords: words) else { return nil }
            self = .command(request)
        }
    }
}

extension ShellRequest {
    var isHiddenBarActivation: Bool {
        if case .hiddenBarActivate = self { true } else { false }
    }
}

enum ShellSettingsPane: String, Sendable {
    case battery
    case inputSource = "input-source"
    case wifi
    case bluetooth
    case brightness
    case notifications
    case focus
    case screenshot
    case appearance

    var url: URL? {
        if self == .screenshot {
            return URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        }
        let pane = switch self {
        case .battery: "com.apple.Battery-Settings.extension"
        case .inputSource: "com.apple.Keyboard-Settings.extension"
        case .wifi: "com.apple.wifi-settings-extension"
        case .bluetooth: "com.apple.BluetoothSettings"
        case .brightness: "com.apple.Displays-Settings.extension"
        case .notifications: "com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles"
        case .focus: "com.apple.Focus-Settings.extension"
        case .screenshot: ""
        case .appearance: "com.apple.Appearance-Settings.extension"
        }
        return URL(string: "x-apple.systempreferences:\(pane)")
    }
}

enum ShellAction: Equatable, Sendable {
    case wm(ShellRequest)
    case volume(ShellVolumeCommand)
    case microphone(ShellMicrophoneCommand)
    case brightness(ShellBrightnessCommand)
    case nightShift(ShellNightShiftCommand)
    case awake(ShellAwakeCommand)
    case media(ShellMediaCommand)
    case calendar(ShellCalendarCommand)
    case reminders(ShellRemindersCommand)
    case notifications(ShellNotificationsCommand)
    case inputSource(ShellInputSourceCommand)
    case wifi(ShellWiFiCommand)
    case bluetooth(ShellBluetoothCommand)
    case session(ShellSessionCommand)
    case appearance(ShellAppearanceCommand)
    case settings(ShellSettingsPane)
    case toggle(widget: String)
    case trigger(widget: String, name: String, value: String?)

    private static let domains: [String: @Sendable ([String]) -> ShellAction?] = [
        "volume": { ShellVolumeCommand(words: $0).map(ShellAction.volume) },
        "microphone": { ShellMicrophoneCommand(words: $0).map(ShellAction.microphone) },
        "brightness": { ShellBrightnessCommand(words: $0).map(ShellAction.brightness) },
        "night-shift": { ShellNightShiftCommand(words: $0).map(ShellAction.nightShift) },
        "media": { ShellMediaCommand(words: $0).map(ShellAction.media) },
        "calendar": { ShellCalendarCommand(words: $0).map(ShellAction.calendar) },
        "reminders": { ShellRemindersCommand(words: $0).map(ShellAction.reminders) },
        "notifications": { ShellNotificationsCommand(words: $0).map(ShellAction.notifications) },
        "input-source": { ShellInputSourceCommand(words: $0).map(ShellAction.inputSource) },
        "wifi": { ShellWiFiCommand(words: $0).map(ShellAction.wifi) },
        "bluetooth": { ShellBluetoothCommand(words: $0).map(ShellAction.bluetooth) },
        "appearance": { ShellAppearanceCommand(words: $0).map(ShellAction.appearance) },
        "session": {
            ShellAwakeCommand(words: $0).map(ShellAction.awake)
                ?? ShellSessionCommand(words: $0).map(ShellAction.session)
        }
    ]

    init?(_ text: String) {
        if text == ShellRequest.statusMenuCommand {
            self = .wm(.statusMenu)
            return
        }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count == 3, words[0] == "shell", words[1] == "toggle" {
            self = .toggle(widget: words[2])
        } else if words.count >= 4, words[0] == "shell", words[1] == "trigger" {
            let value = words.count > 4 ? words[4...].joined(separator: " ") : nil
            guard IPCShellRequest.trigger(widget: words[2], name: words[3], value: value).isValid else { return nil }
            self = .trigger(widget: words[2], name: words[3], value: value)
        } else if words.count == 2, words[1] == "settings", let pane = ShellSettingsPane(rawValue: words[0]) {
            self = .settings(pane)
        } else if let parse = words.first.flatMap({ Self.domains[$0] }) {
            guard let action = parse(Array(words.dropFirst())) else { return nil }
            self = action
        } else {
            guard let request = ShellRequest(words: words) else { return nil }
            self = .wm(request)
        }
    }
}

struct ShellMenuRequest {
    let monitor: Monitor.ID
    let target: String
    let anchor: ShellAnchor
    var label: CGRect?
    let view: NSView
}

struct ShellWidgetMenuRequest {
    let widget: String
    let monitor: Monitor.ID
    let anchor: ShellAnchor
    let view: NSView
}

struct ShellPreviewRequest {
    let monitor: Monitor.ID
    let target: String?
    let anchor: ShellAnchor?
}

enum ShellDragRequest {
    case began(monitor: Monitor.ID, target: String, at: CGPoint)
    case moved(CGPoint)
    case ended(CGPoint)
    case cancelled
}

struct ShellDropTarget: Equatable {
    let target: String
    let frame: CGRect
    let drop: Bool
    var inIsland = false
    var visible: CGRect?
}

@MainActor
final class ShellWidgetHost {
    static let failureLimit = 5

    struct Trip {
        let source: URL
        let fingerprint: [String: SettingsFileAccess.Fingerprint]
        let failure: ShellScriptFailure
    }

    @MainActor
    final class InstanceState {
        var nodes: [UInt8] = []
        private(set) var unmountedLayout: ShellWidgetLayout?
        var size: CGSize = .zero
        var parts = ShellWidgetParts()
        var sequences = InlineArray<2, Int>(repeating: 0)
        var deps: UInt64 = 0
        var popoutDeps: UInt64 = 0
        var surface: ShellWidgetSurface? {
            didSet {
                if surface != nil {
                    unmountedLayout = nil
                }
            }
        }

        func apply(_ tree: ShellWidgetDelivery.Tree, text: ShellTextStore, gestureAcknowledgement: UInt64 = 0) -> Bool {
            nodes = tree.nodes
            deps = tree.demand
            let layout: ShellWidgetLayout
            if let surface {
                surface.sequence = tree.sequence
                guard surface.apply(tree.nodes, text: text, gestureAcknowledgement: gestureAcknowledgement)
                else { return false }
                layout = surface.layout
            } else {
                layout = unmountedLayout ?? ShellWidgetLayout()
                unmountedLayout = layout
                guard layout.apply(tree.nodes, text: text) else { return false }
            }
            sequences[ShellWidgetView.bar.rawValue] = tree.sequence
            let next = (size: layout.naturalSize, parts: layout.parts)
            guard next != (size, parts) else { return false }
            (size, parts) = next
            return true
        }

        func reset(text: ShellTextStore) {
            nodes = []
            if let surface {
                surface.scene.holdCommits()
                surface.reset(text: text)
            } else {
                unmountedLayout?.reset()
            }
        }
    }

    @MainActor
    final class WidgetState {
        let name: String
        let sourceURL: URL
        var package: ShellWidgetPackage?
        var loadingPackage: ShellWidgetPackage?
        var mailbox: AsyncStream<ShellWidgetMessage>.Continuation?
        var generation = 0
        var loadingGeneration = 0
        var loadingAdmissionGeneration: UInt64 = 0
        var loadingComponents: [ShellComponentInstance]?
        var renderedGeneration = 0
        var renderedEpoch = 0
        var fingerprint: [String: SettingsFileAccess.Fingerprint] = [:]
        var text = ShellTextStore()
        var instances: [ShellBarKey: InstanceState] = [:]
        var lastFailure: ShellScriptFailure?
        var failureStage = FailureStage.running
        var fallback: ShellScriptFailure?
        var failures = 0
        var failedDeps: UInt64 = 0
        var hasFailedTrees = false
        var failedTrees: [ShellTreeKey: ShellWidgetDelivery.FailedTree] = [:] {
            didSet { noteFailedTrees() }
        }

        var backgroundDemand: UInt64 = 0
        var declaration = ShellWidgetDeclaration()
        var assetPackages: [String: URL] = [:]
        var declaredHosts: Set<String> = []
        var componentDescriptors: [ShellComponentDescriptor] = []
        var rootConsent: ShellConsentIdentity?
        var rootNetworkSubject: ShellNetworkSubject?
        let isBarComponent: Bool

        init(name: String, sourceURL: URL) {
            self.name = name
            self.sourceURL = sourceURL
            isBarComponent = sourceURL.lastPathComponent == ShellComponentCatalog.sourceName
        }
    }

    let shellDirectory: URL
    let widgetsDirectory: URL
    let resources: ShellResources
    let resourceStore: ShellResourceStore
    private let desktopPresentations: ShellDesktopPresentations?
    lazy var desktopServices: ShellDesktopServices = {
        let services = ShellDesktopServices(
            resources: resourceStore, presentations: desktopPresentations ?? ShellDesktopPresentations()
        )
        services.linkAccess = { [weak self] consent in self?.allowsLink(consent) ?? false }
        return services
    }()

    lazy var dropIngress = ShellDropIngress(resources: resourceStore)
    let focusPolicyEngine: FocusPolicyEngine?
    let sessionToken: String
    let permissions: ShellNetworkPermissions
    var networkApprovals: [ShellNetworkApproval.Key: ShellNetworkApproval] = [:] {
        didSet { if networkApprovals != oldValue { onApprovalsChange?() } }
    }

    var providerApprovals: [ShellProviderApproval.Key: ShellProviderApproval] = [:] {
        didSet { if providerApprovals != oldValue { onApprovalsChange?() } }
    }

    var linkApprovals: Set<ShellWidgetPrincipal> = [] {
        didSet { if linkApprovals != oldValue { onApprovalsChange?() } }
    }

    var onApprovalsChange: (@MainActor () -> Void)?
    weak var desktopPrompts: ShellPermissionPrompts?
    var config = ShellConfig()
    var configVersions: SettingsFileVersions?
    var scanning = SourceScanning()
    let configurationCatalogLoader = ShellConfigurationCatalogLoader()
    var configurationCatalog: ShellConfigurationCatalog?
    var configurationCatalogError: String?
    var configurationCatalogRevision = 0
    var configurationCatalogLoading: Int?
    let configurationCoordinator: ShellConfigurationCoordinator
    let ownsConfigurationCoordinator: Bool
    var configurationWriter: ShellIslandConfigWriter? {
        get { configurationCoordinator.writer }
        set { configurationCoordinator.writer = newValue }
    }

    var pendingConfigurationEdits: [ConfigurationSubmission] = []
    var configurationProcessing = false
    var configurationWorkCount = 0
    var configurationEpoch = 0
    let world: @MainActor () -> ShellWorldData
    let vars: @MainActor () -> [String: String]
    let barData: @MainActor () -> [ShellBarKey: ShellBarData]
    let onLayoutChange: @MainActor () -> Void
    let onCommand: @MainActor (ShellRequest, ShellCommandOrigin) -> Void
    var onFlexCommand: (@MainActor (String) -> ConfigScriptWidgetCommandAdmission)?
    let onMenu: @MainActor (ShellMenuRequest) -> Void
    let onPreview: @MainActor (ShellPreviewRequest) -> Void
    let onDrag: @MainActor (ShellDragRequest) -> Void
    let onPopoutChange: @MainActor () -> Void
    let onTitleDemandChange: @MainActor (Bool) -> Void
    var demandsWindowTitles = false
    var demandsBarWindowLayout = false
    var demandsVisibleContainers = false
    var shownStatusItems: Set<String> = []
    var layoutGeneration: UInt64 = 0
    var widgets: [String: WidgetState] = [:]
    var trips: [String: Trip] = [:]
    var started = false
    var locked = false
    var displaysAsleep = false
    var nextGeneration = 0
    static var retiringTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    static var traceRetiringTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    static var sealedTraceCapture: UInt64 = 0
    var traceCaptureContext: ShellFrameTraceContext?
    var traceImagesBegin: Task<Void, Never>?
    var feed: ShellDataFeed?
    var observation: ShellDirectoryObservation?
    var systemColorsObserver: NSObjectProtocol?
    var powerStateObserver: NSObjectProtocol?
    var watchedPaths: [URL] = []
    var failedConfigHelpers: Set<URL> = []
    var barColors: (accent: SettingsColor?, foreground: SettingsColor?) = (nil, nil)
    let latestData = ShellLatestWidgetData()
    var outbox: ShellWidgetOutbox?
    var bars: [ShellBarKey: ShellBarData] = [:]
    var displayScaleRevision: UInt64?
    var displayScales: [Monitor.ID: CGFloat] = [:]
    var hasBarComponentPackages = false
    var barShaderViews: [ShellBarKey: ShellBarShaderView] = [:]
    var desiredIslands: [DesiredIslandSurface] = []
    var islandData: [ShellBarKey: ShellBarData] = [:]
    var hiddenBars: Set<Monitor.ID> = []
    var pickerFocus: ShellPickerFocus?
    weak var focusedSurface: ShellWidgetSurface?
    weak var focusedWindow: NSWindow?
    var focusedWindowSuppression: Bool?
    weak var shellPreviousKeyWindow: NSWindow?
    weak var shellPreviousFirstResponder: NSResponder?
    var islandInputMonitors: [Any]?
    var islandInputGeneration = 0
    var islandDragMonitor: ShellIslandDragMonitor?
    var islandWindows: [Monitor.ID: ShellIsland] = [:]
    var islandLevel = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
    var placedSlots: [Monitor.ID: [WorkspaceBarShellWidget]] = [:]
    var popout: ShellPopout?
    var hiddenBarMenu: ShellHiddenBarMenu?
    var hiddenBarMenuProgramKeys: Set<ShellProviderApproval.Key> = []
    var hiddenBarMenuHosts: Set<String> = []
    var hiddenBarMenuNetworkSubject: ShellNetworkSubject?
    var onHiddenBarMenuClose: (@MainActor () -> Void)?
    var closingPopout: ShellPopout?
    var drawer: ShellEdgeDrawer?
    var islandDrawer: (id: String, monitor: Monitor.ID)?
    var closingDrawer: ShellEdgeDrawer?
    var drawerKeys: [String: ShellBarKey] = [:]
    var onBadgesDemandChange: (@MainActor (Bool) -> Void)?
    var onBarWindowLayoutDemandChange: (@MainActor (Bool) -> Void)?
    var onVisibleContainersDemandChange: (@MainActor (Bool) -> Void)?
    var onSourceFilesChanged: (@MainActor () -> Void)?
    var onStatusItemsDemandChange: (@MainActor (Set<String>) -> Void)?
    var onConfigChange: (@MainActor (ShellConfig) -> Void)?
    var onPaletteChange: (@MainActor (ShellTheme) -> Void)?
    var onWidgetMenu: (@MainActor (ShellWidgetMenuRequest) -> Void)?
    var onToggleNamesChange: (@MainActor () -> Void)?
    var onWidgetsChange: (@MainActor () -> Void)?
    var publishedToggleNames: [String] = []
    var publishedReport: ShellWidgetReport?
    var configProblems: [String] = []
    var reportedMissing: Set<String> = []
    var ownWidgets: Set<String> = []
    var headless: (widget: String, key: ShellBarKey)?
    private(set) lazy var tooltip = ShellTooltip()

    init(
        configDirectory: URL,
        configurationCoordinator: ShellConfigurationCoordinator? = nil,
        resources: ShellResources,
        resourceStore: ShellResourceStore? = nil,
        desktopPresentations: ShellDesktopPresentations? = nil,
        focusPolicyEngine: FocusPolicyEngine? = nil,
        sessionToken: String = "",
        permissions: ShellNetworkPermissions = ShellNetworkPermissions(),
        world: @escaping @MainActor () -> ShellWorldData,
        vars: @escaping @MainActor () -> [String: String],
        bars: @escaping @MainActor () -> [ShellBarKey: ShellBarData],
        onLayoutChange: @escaping @MainActor () -> Void,
        onCommand: @escaping @MainActor (ShellRequest, ShellCommandOrigin) -> Void,
        onMenu: @escaping @MainActor (ShellMenuRequest) -> Void,
        onPreview: @escaping @MainActor (ShellPreviewRequest) -> Void,
        onDrag: @escaping @MainActor (ShellDragRequest) -> Void,
        onPopoutChange: @escaping @MainActor () -> Void,
        onTitleDemandChange: @escaping @MainActor (Bool) -> Void
    ) {
        shellDirectory = Self.shellDirectory(in: configDirectory)
        ownsConfigurationCoordinator = configurationCoordinator == nil
        self.configurationCoordinator = configurationCoordinator ?? ShellConfigurationCoordinator(
            shellDirectory: Self.shellDirectory(in: configDirectory)
        )
        widgetsDirectory = shellDirectory.appendingPathComponent("widgets", isDirectory: true)
        self.resources = resources
        self.desktopPresentations = desktopPresentations
        self
            .resourceStore = resourceStore ??
            ShellResourceStore(directory: OmniWMStoragePaths.live.stateDirectory.appendingPathComponent(
                "shell-resources",
                isDirectory: true
            ))
        self.focusPolicyEngine = focusPolicyEngine
        self.sessionToken = sessionToken
        self.permissions = permissions
        self.world = world
        self.vars = vars
        barData = bars
        self.onLayoutChange = onLayoutChange
        self.onCommand = onCommand
        self.onMenu = onMenu
        self.onPreview = onPreview
        self.onDrag = onDrag
        self.onPopoutChange = onPopoutChange
        self.onTitleDemandChange = onTitleDemandChange
    }

    static var definitionsURL: URL? {
        Bundle.module.url(forResource: "omniwm.d", withExtension: "luau")
    }

    nonisolated static func shellDirectory(in configDirectory: URL) -> URL {
        configDirectory.appendingPathComponent("shell", isDirectory: true)
    }
}
