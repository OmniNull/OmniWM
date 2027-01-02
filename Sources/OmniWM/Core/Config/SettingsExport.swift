// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMIPC

struct SettingsExport: Equatable {
    var hotkeysEnabled: Bool
    var capsLockTapEnabled = true
    var focus: Focus
    var mouseWarp: MouseWarp
    var routing: Routing
    var monitorRanking: [OutputId] = []
    var unmanagedMonitors: [OutputId] = []
    var arrangesMonitorsAutomatically = false
    var gaps: Gaps

    var niri: Niri

    var workspaceConfigurations: [WorkspaceConfiguration]
    var defaultLayoutType: LayoutType

    var borders: Borders

    var overview: Overview
    var windowSwitcher = WindowSwitcher()
    var keyboardModes = KeyboardModes()
    var workspaceAutoBackAndForth = false
    var workspaceSwitchWrapAround = true
    var restoreReopenedAppWindows = false

    var hotkeySet: HotkeySet?
    var hotkeyBindings: [HotkeyBinding]
    var systemHyperTrigger: SystemHyperTrigger
    var hyperKeyModifiers: HyperKeyModifiers

    var workspaceBar: WorkspaceBar
    var island: Island
    var scratchpads: Scratchpads
    var monitorBarSettings: [MonitorBarSettings]

    var appRules: [AppRule]
    var monitorOrientationSettings: [MonitorOrientationSettings]
    var monitorNiriSettings: [MonitorNiriSettings]

    var dwindle: Dwindle
    var monitorDwindleSettings: [MonitorDwindleSettings]

    var monitorGapSettings: [MonitorGapSettings]
    var monitorBorderSettings: [MonitorBorderSettings] = []

    var preventSleepEnabled: Bool
    var updateChecksEnabled: Bool
    var tileSettingsWindow = false
    var ipcEnabled: Bool
    var externalClaimsEnabled = false
    var gestures: Gestures
    var statusBar: StatusBar
    var statusMenu = StatusMenu.defaults()
    var hiddenBar: HiddenBar
    var animationsEnabled: Bool
    var animationFeel: MotionFeel
    var animationSpeed: Double
    var slideWorkspaceSwitches = false
    var workspaceSlideDirection = WorkspaceSlideDirection.swipe
    var focusBorderFadeIn = false
    var focusBorderFadeInDuration = FocusBorderFadeDuration.defaultValue
    var pausePalettePasteDuringSecureInput = true
    var showSecureInputExplanation = true

    var launcher = LauncherConfiguration()
    var commandPalette = CommandPalette()

    var clipboard: Clipboard

    var quakeTerminal: QuakeTerminal
    var appTheming = AppTheming()

    var tabRailAppIcons = false
    var tabRailMode = TabRailMode.reserved
    var tabRailPosition = TabRailPosition.left
    var shellPermissions = ShellPermissionDecisions()

    struct Island: Codable, Equatable {
        var enabled: Bool
    }

    struct Focus: Codable, Equatable {
        var followsMouse: Bool
        var followsMouseOnlyFullyVisible: Bool = false
        var clickFocusWithoutScrolling: Bool = false
        var parkingEdgeMasksEnabled: Bool = true
        var edgeNavigationEnabled: Bool = true
        var edgeNavigationInterval: Double
        var raiseOnMouseFocus: Bool
        var lockModifier: FocusLockModifier
        var moveMouseToFocusedWindow: Bool
        var followsWindowToMonitor: Bool
        var crossesMonitorAtEdge: Bool
        var moveCrossesMonitorAtEdge: Bool
    }

    struct MouseWarp: Codable, Equatable {
        var margin: Int
        var enabled: Bool
        var constrainToArrangement: Bool
        var crossingAlignment: MouseWarpAlignment
    }

    struct Routing: Codable, Equatable {
        var mode: MonitorRoutingMode
        var arrangements: [MonitorArrangement]
    }

    struct Gaps: Codable, Equatable {
        var size: Double
        var fullscreenUsesOuterGaps: Bool
        var outer: OuterGaps
    }

    struct OuterGaps: Codable, Equatable {
        var left: Double
        var right: Double
        var top: Double
        var bottom: Double
    }

    struct Niri: Codable, Equatable {
        var visibleContainerCount: Int
        var infiniteLoop: Bool
        var centerFocusedColumn: CenterFocusedColumn
        var alwaysCenterSingleColumn: Bool
        var singleWindowFit: SingleWindowFit
        var containerPrimarySpanPresets: [Double]?
        var defaultContainerPrimarySpan: NiriContainerPrimarySpanOverride?
        var edgeGaps: Bool?
        var resizeStepPercent: Int?
        var moveWindowStacksIntoColumn: Bool?
        var allowOverscroll: Bool?
        var overscrollVisibleStripPercent: Int?
        var shrinkToFit: Bool?
        var edgePeekPercent: Double?
        var fitToVisibleContainerCount: Bool?
        var keepExistingWindowWidth: Bool?
        var keepSizeOnUnstack: Bool?
        var keepSizesOnDisplayMove: Bool?
        var keepSizesOnSettingsChange: Bool?
        var keepStripEndsOnScreen: Bool?
        var showSharedEdgePreviews: Bool?
        var picturesWhileSliding: Bool?
    }

    struct Dwindle: Codable, Equatable {
        var smartSplit: Bool
        var defaultSplitRatio: Double
        var splitWidthMultiplier: Double
        var singleWindowFit: SingleWindowFit
        var useGlobalGaps: Bool
        var moveToRootStable: Bool
        var resizeStepPercent: Int?
    }

    struct Overview: Codable, Equatable {
        var enabled: Bool?
        var zoom: Double
        var backdrop: SettingsColor
        var windowBorders: OverviewWindowBorders
        var matchFocusBorder: Bool?
        var invertScrollDirection: Bool?
        var mouseScrollSpeed: Double?
        var mouseButton: Int64?
    }

    struct OverviewWindowBorders: Codable, Equatable {
        var normal: SettingsColor
        var hovered: SettingsColor
        var selected: SettingsColor
    }

    struct QuakeTerminal: Codable, Equatable {
        var enabled: Bool
        var position: QuakeTerminalPosition
        var widthPercent: Double
        var heightPercent: Double
        var animationDuration: Double
        var autoHide: Bool
        var opacity: Double?
        var backgroundEffect: QuakeTerminalBackgroundEffect
        var backgroundBlurRadius: Int?
        var monitorMode: QuakeTerminalMonitorMode?
        var provider: QuakeTerminalProvider?
        var kitty: KittyQuakeSettings?
        var foot: FootQuakeSettings?
    }

    struct Borders: Codable, Equatable {
        var enabled: Bool
        var width: Double
        var color: SettingsColor
        var darkColor: SettingsColor?
        var gradient: BorderGradient?
        var glow: BorderGlow?
        var floatingColor: SettingsColor?
        var floatingDarkColor: SettingsColor?
        var inactiveEnabled: Bool?
        var inactiveColor: SettingsColor?
        var inactiveDarkColor: SettingsColor?
        var aboveWindows: Bool?
        var inactiveWindowDimming: InactiveWindowDimming?
    }

    struct Gestures: Codable, Equatable {
        static let defaultMoveSensitivity = 2.0
        static let defaultResizeSensitivity = 1.0
        static let defaultWorkspaceSwipeSensitivity = 1.0

        var scrollEnabled: Bool
        var scrollSensitivity: Double
        var scrollModifierKey: ScrollModifierKey
        var fingerCount: ThreeOrFourFingerCount
        var invertDirection: Bool
        var trackpadScrollStyle: TrackpadScrollStyle
        var workspaceSwipeEnabled: Bool
        var workspaceSwipeFingerCount: GestureFingerCount
        var workspaceSwipeAxis: WorkspaceSwipeAxis
        var workspaceSwipeEdgeBehavior: WorkspaceSwipeEdgeBehavior? = .cycle
        var workspaceSwipeSensitivity: Double? = defaultWorkspaceSwipeSensitivity
        var overviewGestureEnabled: Bool? = false
        var overviewGestureFingerCount: ThreeOrFourFingerCount? = .four
        var windowMoveEnabled: Bool? = false
        var windowMoveFingerCount: GestureFingerCount? = .four
        var windowResizeEnabled: Bool? = false
        var windowResizeFingerCount: GestureFingerCount? = .three
        var windowMoveSensitivity: Double? = defaultMoveSensitivity
        var windowGestureSensitivity: Double? = defaultResizeSensitivity
        var dwindleGroupDragAcrossDisplays: DwindleGroupDrag? = .group
        var titleBarDoubleClick: Bool? = true
        var mouseMoveModifier: ModifierChord? = .off
        var mouseResizeModifier: ModifierChord? = .off
        var mouseWheelSensitivity: Double? = 1.0
    }

    struct StatusBar: Codable, Equatable {
        var showWorkspaceName: Bool
        var showAppNames: Bool
        var useWorkspaceId: Bool
        var showIcon: Bool? = true
        var showLayout: Bool? = false
        var enabled: Bool? = true
        var pillStyle: Bool? = false
        var showAllMonitors: Bool? = false
        var showStateBadges: Bool? = true
    }

    struct StatusMenu: Codable, Equatable {
        var showControls: Bool?
        var showControlHelp: Bool?
        var showMenuItems: Bool?
        var hiddenControls: [String]?
        var hiddenMenuItems: [String]?
        var tiles: [String]?

        static func defaults() -> Self {
            Self(
                showControls: true,
                showControlHelp: true,
                showMenuItems: true,
                hiddenControls: [],
                hiddenMenuItems: [],
                tiles: StatusMenuTile.all.map(\.rawValue)
            )
        }
    }

    struct HiddenBar: Codable, Equatable {
        var enabled: Bool
        var hiddenBundleIDs: [String]
        var nativeMenuBundleIDs: [String]
        var rehideIntervalSeconds: Double
    }

    struct Scratchpads: Codable, Equatable {
        var labels: [String: String]
        var autoHide = false
        var backdrop: ScratchpadBackdropSettings?
    }

    struct Clipboard: Codable, Equatable {
        var historyEnabled: Bool
        var maxItems: Int
        var maxItemBytes: Int
        var maxTotalBytes: Int
        var ignoredTypes: [String]

        init(
            historyEnabled: Bool,
            maxItems: Int,
            maxItemBytes: Int,
            maxTotalBytes: Int,
            ignoredTypes: [String] = []
        ) {
            self.historyEnabled = historyEnabled
            self.maxItems = maxItems
            self.maxItemBytes = maxItemBytes
            self.maxTotalBytes = maxTotalBytes
            self.ignoredTypes = ignoredTypes
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: ClipboardCodingKey.self)
            historyEnabled = try container.decode(Bool.self, forKey: .historyEnabled)
            maxItems = try container.decode(Int.self, forKey: .maxItems)
            maxItemBytes = try container.decode(Int.self, forKey: .maxItemBytes)
            maxTotalBytes = try container.decode(Int.self, forKey: .maxTotalBytes)
            ignoredTypes = try container.decodeIfPresent([String].self, forKey: .ignoredTypes) ?? []
        }
    }
}

private enum ClipboardCodingKey: String, CodingKey {
    case historyEnabled
    case maxItems
    case maxItemBytes
    case maxTotalBytes
    case ignoredTypes
}

extension SettingsExport.MouseWarp {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        margin = try container.decode(Int.self, forKey: .margin)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        constrainToArrangement = try container.decode(Bool.self, forKey: .constrainToArrangement)
        crossingAlignment = try container.decodeIfPresent(MouseWarpAlignment.self, forKey: .crossingAlignment)
            ?? Self.defaults().crossingAlignment
    }
}

extension SettingsExport.Scratchpads {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        labels = try container.decode([String: String].self, forKey: .labels)
        autoHide = try container.decodeIfPresent(Bool.self, forKey: .autoHide) ?? false
        backdrop = try container.decodeIfPresent(ScratchpadBackdropSettings.self, forKey: .backdrop)
    }
}

extension SettingsExport.Focus {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        followsMouse = try container.decode(Bool.self, forKey: .followsMouse)
        followsMouseOnlyFullyVisible = try container.decodeIfPresent(Bool.self, forKey: .followsMouseOnlyFullyVisible)
            ?? Self.defaults().followsMouseOnlyFullyVisible
        clickFocusWithoutScrolling = try container.decodeIfPresent(Bool.self, forKey: .clickFocusWithoutScrolling)
            ?? Self.defaults().clickFocusWithoutScrolling
        parkingEdgeMasksEnabled = try container.decodeIfPresent(Bool.self, forKey: .parkingEdgeMasksEnabled)
            ?? Self.defaults().parkingEdgeMasksEnabled
        edgeNavigationEnabled = try container.decodeIfPresent(Bool.self, forKey: .edgeNavigationEnabled)
            ?? Self.defaults().edgeNavigationEnabled
        edgeNavigationInterval = try container.decodeIfPresent(Double.self, forKey: .edgeNavigationInterval)
            ?? Self.defaults().edgeNavigationInterval
        raiseOnMouseFocus = try container.decode(Bool.self, forKey: .raiseOnMouseFocus)
        lockModifier = try container.decode(FocusLockModifier.self, forKey: .lockModifier)
        moveMouseToFocusedWindow = try container.decode(Bool.self, forKey: .moveMouseToFocusedWindow)
        followsWindowToMonitor = try container.decode(Bool.self, forKey: .followsWindowToMonitor)
        crossesMonitorAtEdge = try container.decode(Bool.self, forKey: .crossesMonitorAtEdge)
        moveCrossesMonitorAtEdge = try container.decode(Bool.self, forKey: .moveCrossesMonitorAtEdge)
    }
}
