// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsControlKey: String, CaseIterable, Codable, Sendable {
    case space, margins, fullScreenMargins
    case visibleColumns, newColumn, shrinkToFit, stackMoved
    case oneWindow, centerSingle, centering, clickWithoutScrolling
    case loop, keepEnds, peek, edgePreviews
    case overscroll, edgeSpace
    case keepOpenSizes, keepPulledSizes, keepMovedSizes, keepChangedSizes
    case resizeStep, widthPresets
    case smartSplit, stableRoot, splitRatio, splitWidth, splitOneWindow, splitSharedSpace, splitSpace, splitResizeStep
    case animations, feel, speed, slidePictures, slideWorkspaces, slideDirection
    case tabRails, tabRailPosition, tabRailIcons
    case borderOn, borderWidth, borderStyle, borderColor, borderGradient, borderDirection, borderAbove
    case borderFade, borderFadeTime, floatingColor
    case inactiveBorderOn, inactiveBorderColor
    case glowOn, glowRadius, glowStrength, glowColor
    case dimOn, dimDirection, dimStrength
    case mouseFocus, mouseRaise, mouseOnlyVisible, mouseLock, mouseEdge, mouseEdgeTime, edgeMasks
    case mouseMove, mouseResize, groupDrag, titleBarClick
    case scrollStyle, scrollSpeed, wheelModifier, wheelSpeed, swipeSpeed, swipeEnds
    case moveSpeed, resizeSpeed, naturalDirection
    case overviewOn, overviewZoom, overviewInvert, overviewWheel, overviewButton
    case overviewBackdrop, overviewNormal, overviewHovered, overviewMatch, overviewSelected
    case switcherOn, switcherCommandTab, switcherOptionTab, switcherScope, switcherLook, switcherOrder, switcherFooter
    case paletteExpanded, paletteUnified, palettePasteOnEnter
    case quakeOn, quakeProvider, quakePosition, quakeDisplay, quakeWidth, quakeHeight
    case quakeEffect, quakeOpacity, quakeBlur, quakeTime, quakeAutoHide
    case quakeOwnPlace, quakeOwnOpacity, quakeDim
    case tileSettings, updateChecks
    case weatherService, lyricsService, externalClaims, automation
    case launcherShell, launcherTerminal, terminalColors
    case statusItem, statusShows, statusAllDisplays, statusBadges, statusNumber, statusAppName, statusLayout, statusIcon
    case menuControls, menuControlHelp, menuItems
    case workspaceLayout, workspaceWrap, workspaceBack, restoreWindows, scratchpadHide, scratchpadBlur
    case arrangeDisplays, focusAcross, moveAcross, followWindow, mouseWarp, lineUp, warpMargin, constrainPointer
    case customMap
    case shortcuts, hyperTrigger, hyperModifiers, capsLockTap, pauseTimeout, pausePaste, explainSecure
    case barOn, barPosition, barFullWidth, barOverDock, barThickness, barReserve
    case barLevel, barOffsetX, barOffsetY, barNotch, barNotchZone, barNotchFill
    case barAutoHide, barEdge, barShowDelay, barHideDelay, barHold, barHoldDelay, barFullScreen
    case barBackground, barOpacity, barItemBoxes, barHighlights, barOtherIcons, barAccent, barText
    case barLabels, barHideEmpty, barFloating, barGroupApps, barPreviews, barBadges, barBadgeTime, barStats, islandOn

    struct Info: Sendable {
        let title: String
        var short: String?
        let icon: String
        let undo: String
        let anchors: [String]
        var words: [String] = []
        var caption: String?
        var section = SettingsSection.layouts
        var tab: String?
        var tint: SettingsTint?
    }

    static let edges = ["Left", "Right", "Top", "Bottom"]

    var info: Info {
        switch self {
        case .space: Info(
                title: "Window gap", icon: "arrow.left.and.right.square", undo: "Window Gap",
                anchors: ["Inner Gaps", "Layout"],
                words: ["gap", "gaps", "space", "spacing", "air", "room", "distance", "between windows"]
            )
        case .margins: Info(
                title: "Screen margins", icon: "inset.filled.rectangle", undo: "Margins",
                anchors: ["Outer Margins"] + Self.edges,
                words: ["outer gaps", "padding", "border", "space around", "spacing", "edges"]
            )
        case .fullScreenMargins: Info(
                title: "Keep the margins in full screen", short: "Margins in full screen",
                icon: "arrow.up.left.and.arrow.down.right.rectangle", undo: "Margins",
                anchors: ["Keep Outer Margins in Full Screen"], words: ["spacing"],
                caption: "For OmniWM’s own full screen and a single window that fills the screen."
            )
        case .visibleColumns: Info(
                title: "Visible columns", icon: "rectangle.split.3x1", undo: "Columns",
                anchors: ["Visible Containers", "Niri Layout"], words: ["columns", "count", "fit", "side by side"],
                caption: "With fewer windows, they grow to fill the display. Off keeps their own widths."
            )
        case .newColumn: Info(
                title: "New columns", icon: "rectangle.lefthalf.inset.filled",
                undo: "Width", anchors: ["Default New Container Primary Span", "Span Mode", "Custom Span"],
                words: ["column", "default width", "size", "width of new columns"]
            )
        case .shrinkToFit: Info(
                title: "Shrink columns to fit", icon: "arrow.right.and.line.vertical.and.arrow.left",
                undo: "Shrinking", anchors: ["Shrink Columns to Fit"],
                caption: "When you resize one, the others on screen adjust to it."
            )
        case .stackMoved: Info(
                title: "Moving a window stacks it in the next column", short: "Stack when moving",
                icon: "square.stack", undo: "Stacking", anchors: ["Stack Moved Window Into Adjacent Column"],
                caption: "Off gives it a column of its own."
            )
        case .oneWindow,
             .splitOneWindow: Info(
                title: "When one window is left", icon: "rectangle.inset.filled", undo: "One Window",
                anchors: ["Single Window"],
                words: ["single", "alone", "only", "last", "half", "third", "width", "full", "one window"]
            )
        case .centerSingle: Info(
                title: "Center columns that all fit", short: "Center what fits", icon: "align.horizontal.center",
                undo: "Centering", anchors: ["Always Center Single Column"], words: ["center", "middle", "focused"]
            )
        case .centering: Info(
                title: "The window you’re in", short: "Focused column", icon: "scope", undo: "Centering",
                anchors: ["Center Focused Column"], words: ["center", "middle", "focused"]
            )
        case .clickWithoutScrolling: Info(
                title: "A click doesn’t scroll", icon: "cursorarrow.click", undo: "Clicking",
                anchors: ["Focus Clicked Windows Without Scrolling"],
                caption: "Clicking a window that is partly off screen leaves everything where it is, unless it’s always centered."
            )
        default: navigationInfo
        }
    }

    private var navigationInfo: Info {
        switch self {
        case .loop: Info(
                title: "After the last one, start again", short: "Loop navigation",
                icon: "arrow.triangle.2.circlepath", undo: "Loop", anchors: ["Infinite Loop Navigation"],
                words: ["wrap", "around", "infinite"]
            )
        case .keepEnds: Info(
                title: "No empty space past the ends", icon: "arrow.right.to.line.compact", undo: "Ends",
                anchors: ["Keep Strip Ends on Screen"]
            )
        case .peek: Info(
                title: "The next window peeks in", short: "Show next window",
                icon: "rectangle.trailinghalf.inset.filled",
                undo: "Next Window", anchors: ["Peripheral Vision"], words: [
                    "neighbor",
                    "edge",
                    "hint",
                    "show next window"
                ],
                caption: "Shows a strip of the next window when there are more."
            )
        case .edgePreviews: Info(
                title: "Show pictures between two displays", short: "Pictures between displays",
                icon: "photo.on.rectangle",
                undo: "Pictures", anchors: ["Show Previews at Shared Display Edges"]
            )
        case .overscroll: Info(
                title: "Scroll past the ends", icon: "arrow.right.square", undo: "Scrolling",
                anchors: ["Allow Overscroll", "Overscroll Visible Strip"],
                caption: "Shows the desktop past the first and last window."
            )
        case .edgeSpace: Info(
                title: "Window gap at the screen edges", short: "Gap at the edges", icon: "rectangle.dashed",
                undo: "Edges", anchors: ["Gaps at Screen Edges"]
            )
        case .keepOpenSizes: Info(
                title: "Windows that are already open", short: "Keep sizes of open windows",
                icon: "macwindow.on.rectangle",
                undo: "Kept Sizes", anchors: ["Keep Existing Window Sizes", "Kept Sizes"],
                caption: "When OmniWM arranges them for the first time."
            )
        case .keepPulledSizes: Info(
                title: "Windows pulled out or gathered", short: "Keep sizes when pulled out",
                icon: "rectangle.portrait.and.arrow.right", undo: "Kept Sizes",
                anchors: ["Keep Size When Pulling Out or Gathering"], caption: "Out of a stack, or into a new column."
            )
        case .keepMovedSizes: Info(
                title: "Workspaces moved to another display", short: "Keep sizes on another display", icon: "display.2",
                undo: "Kept Sizes", anchors: ["Keep Sizes When Moving a Workspace to Another Display"]
            )
        case .keepChangedSizes: Info(
                title: "When these settings change", short: "Keep sizes when settings change", icon: "lock.rectangle",
                undo: "Kept Sizes", anchors: ["Keep Sizes When Layout Settings Change"],
                caption: "Open columns stay as they are when you change the numbers above."
            )
        case .resizeStep,
             .splitResizeStep: Info(
                title: "One key press resizes by", short: "Resize step", icon: "arrow.left.and.right",
                undo: "Resizing",
                anchors: ["Resize Increment"], words: ["resize", "increment"]
            )
        case .widthPresets: Info(
                title: "Widths to switch through", short: "Column widths", icon: "slider.horizontal.below.rectangle",
                undo: "Widths", anchors: ["Add Preset", "Reset Cycle Presets", "Container Primary Span Presets"],
                words: ["preset", "cycle"]
            )
        default: splitInfo
        }
    }

    private var splitInfo: Info {
        switch self {
        case .smartSplit: Info(
                title: "Choose the direction by itself", short: "Smart split", icon: "square.split.2x1", undo: "Splits",
                anchors: ["Smart Split", "Dwindle Layout"]
            )
        case .stableRoot: Info(
                title: "Stay on the same side when moved to the top", short: "Same side when moved",
                icon: "arrow.up.to.line", undo: "Splits", anchors: ["Move to Root: Stable"]
            )
        case .splitRatio: Info(
                title: "Size of the first half", icon: "rectangle.lefthalf.filled", undo: "Splits",
                anchors: ["Default Split Ratio"], caption: "1 splits in equal halves. Less makes the first one smaller."
            )
        case .splitWidth: Info(
                title: "Split top and bottom sooner", short: "Top and bottom", icon: "square.split.1x2", undo: "Splits",
                anchors: ["Split Width Multiplier"], caption: "1 does it when the space is taller than wide."
            )
        case .splitSharedSpace: Info(
                title: "Same gap as columns", icon: "equal.square", undo: "Window Gap",
                anchors: ["Use Global Gap Settings"], words: ["gap", "gaps", "spacing"]
            )
        case .splitSpace: Info(
                title: "Gap between split windows", short: "Gap in splits", icon: "square.split.2x2",
                undo: "Window Gap", anchors: ["Inner Gap", "Dwindle Gaps"], words: ["gap", "gaps", "spacing"]
            )
        default:
            Self.others[self] ?? Info(title: rawValue, icon: "questionmark", undo: rawValue, anchors: [rawValue])
        }
    }
}

extension SettingsControlKey {
    var title: String {
        info.title
    }

    var searchTitle: String {
        isForWindows ? title : shortTitle
    }

    var shortTitle: String {
        info.short ?? info.title
    }

    static let others = [looks, mouse, trackpad, tools, places, keyboard, menuBar, bar].reduce(into: [:]) { all, part in
        all.merge(part) { first, _ in first }
    }

    var topic: SettingsTopic {
        SettingsTopic.containing(route())
    }

    var isForWindows: Bool {
        info.section == .layouts
    }

    var tint: SettingsTint {
        if let tint = info.tint { return tint }
        return switch self {
        case .space,
             .margins,
             .fullScreenMargins,
             .splitSharedSpace,
             .splitSpace: .mint
        case .centering,
             .centerSingle,
             .clickWithoutScrolling,
             .loop: .purple
        case .keepEnds,
             .peek,
             .edgePreviews,
             .overscroll,
             .edgeSpace: .coral
        case .keepOpenSizes,
             .keepPulledSizes,
             .keepMovedSizes,
             .keepChangedSizes: .pink
        case .resizeStep,
             .widthPresets,
             .splitResizeStep: .yellow
        default: .blue
        }
    }

    func route(on display: OutputId? = nil) -> SettingsRoute {
        let info = info
        return SettingsRoute(
            section: info.section, tab: info.tab ?? tab, anchor: info.anchors[0], itemID: display?.routeID
        )
    }

    var layout: LayoutType? {
        guard isForWindows else { return nil }
        return switch self {
        case .space,
             .margins,
             .fullScreenMargins: nil
        case .smartSplit,
             .stableRoot,
             .splitRatio,
             .splitWidth,
             .splitOneWindow,
             .splitSharedSpace,
             .splitSpace,
             .splitResizeStep: .dwindle
        default: .niri
        }
    }

    var tab: String? {
        layout.map { $0 == .dwindle ? "dwindle" : "niri" }
    }

    var needsDisplay: Bool {
        self == .splitSpace
    }

    var isShared: Bool {
        guard isForWindows else { return !Self.barDisplayKeys.contains(self) }
        return switch self {
        case .shrinkToFit,
             .stackMoved,
             .clickWithoutScrolling,
             .keepEnds,
             .edgePreviews,
             .edgeSpace,
             .keepOpenSizes,
             .keepPulledSizes,
             .keepMovedSizes,
             .keepChangedSizes,
             .resizeStep,
             .widthPresets,
             .stableRoot,
             .splitResizeStep: true
        default: false
        }
    }

    func display(_ target: MonitorOverrideTarget?) -> OutputId? {
        isShared ? nil : target?.output
    }

    func canPin(on target: MonitorOverrideTarget?) -> Bool {
        guard let target, !isShared else { return !needsDisplay }
        return target.isIdentified
    }
}
