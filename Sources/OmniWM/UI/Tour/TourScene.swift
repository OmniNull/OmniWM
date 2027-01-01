// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct TourScene: Equatable {
    enum Window: CaseIterable {
        case story, photo, mail, calendar, notes, list, music

        var app: String {
            switch self {
            case .story: "Reader"
            case .photo: "Photos"
            case .mail: "Mail"
            case .calendar: "Calendar"
            case .notes,
                 .list: "Notes"
            case .music: "Music"
            }
        }

        var title: String {
            switch self {
            case .story: "The last ferry"
            case .photo: "Crossings"
            case .mail: "Inbox"
            case .calendar: "This month"
            case .notes: "Weekend"
            case .list: "Groceries"
            case .music: "Listen Now"
            }
        }
    }

    struct Column {
        let share: CGFloat
        let windows: [Window]
        var tab: Window?

        init(_ share: CGFloat, _ windows: Window..., tab: Window? = nil) {
            self.share = share
            self.windows = windows
            self.tab = tab
        }
    }

    struct Tabs: Equatable {
        let frame: CGRect
        let count: Int
        let current: Int
    }

    struct Display: Equatable {
        var frame: CGRect
        var workspaces: [String]
        var current = 0
        var bar = TourScene.menuBar
        var additions: Set<TourStore.Item> = []
    }

    enum Panel: Equatable {
        case windows(String)
        case commands(String)
        case switcher(WindowSwitcherLook, Window)
        case terminal(String, staysOnTop: Bool = false)
        case menu(TourMenu.Content)
        case pins(TourPins.Content)
        case widgets(TourWidgets.Content)
        case store(TourStore.Content)
        case sponsors(TourSponsors.Content)
    }

    static let size = CGSize(width: 752, height: 432)
    static let menuBar: CGFloat = 20
    static let gap: CGFloat = 10
    static let tabWidth: CGFloat = 8
    private static let smallestTerminal = CGSize(width: 300, height: 130)

    private(set) var frames: [Window: CGRect] = [:]
    private(set) var focused: Window?
    private(set) var tabs: [Tabs] = []
    var displays = [Display(frame: CGRect(origin: .zero, size: size), workspaces: ["1", "2", "3"])]
    var panel: Panel?
    var listsAll = false
    var searchesAll = false
    var terminal = QuakePlacementOverride(
        position: .center, widthPercent: QuakeTerminalGeometryPolicy.defaultDimensionPercent,
        heightPercent: QuakeTerminalGeometryPolicy.defaultDimensionPercent
    )
    var caption: String?
    var pointer: CGPoint?
    var isHolding = false
    var dimsOthers = false

    var terminalFrame: CGRect {
        let room = CGRect(x: 0, y: 0, width: Self.size.width, height: Self.size.height - Self.menuBar)
        let wanted = QuakeTerminalGeometryPolicy.configuredFrameSize(
            visibleFrame: room, widthPercent: terminal.widthPercent, heightPercent: terminal.heightPercent
        )
        let size = CGSize(
            width: max(wanted.width, Self.smallestTerminal.width),
            height: max(wanted.height, Self.smallestTerminal.height)
        )
        let origin = terminal.position.finalOrigin(visibleFrame: room, windowSize: size)
        return CGRect(origin: CGPoint(x: origin.x, y: Self.size.height - origin.y - size.height), size: size)
    }

    static func area(of display: Display) -> CGRect {
        display.frame.divided(atDistance: display.bar, from: .minYEdge).remainder.insetBy(dx: gap, dy: gap)
    }

    mutating func arrange(
        _ columns: [Column], from first: Int = 0, focus: Window? = nil, runsAcross: Bool = true, on display: Int = 0,
        clears: Bool = true
    ) {
        if clears {
            tabs = []
            frames = [:]
        }
        if let focus { focused = focus }
        let area = Self.area(of: displays[display])
        let length = runsAcross ? area.width : area.height, depth = runsAcross ? area.height : area.width
        func place(_ along: CGFloat, _ span: CGFloat, _ across: CGFloat, _ height: CGFloat) -> CGRect {
            let start = along.rounded(), end = (along + span).rounded()
            let top = across.rounded(), bottom = (across + height).rounded()
            guard !runsAcross else {
                return CGRect(x: area.minX + start, y: area.minY + top, width: end - start, height: bottom - top)
            }
            let hidden = area.maxY - start <= area.minY ? displays[display].bar + Self.gap : 0
            return CGRect(
                x: area.minX + top, y: area.maxY - end - hidden, width: bottom - top, height: end - start
            )
        }
        var start = -columns.prefix(first).reduce(0) { $0 + (length + Self.gap) * $1.share }
        for column in columns {
            let span = (length + Self.gap) * column.share - Self.gap
            let height = (depth + Self.gap) / CGFloat(column.windows.count) - Self.gap
            if let tab = column.tab, let current = column.windows.firstIndex(of: tab) {
                let (rail, rest) = place(start, span, 0, depth).divided(atDistance: Self.tabWidth, from: .minXEdge)
                tabs.append(Tabs(frame: rail, count: column.windows.count, current: current))
                for window in column.windows { frames[window] = rest.divided(atDistance: 4, from: .minXEdge).remainder }
            } else {
                for (index, window) in column.windows.enumerated() {
                    frames[window] = place(start, span, CGFloat(index) * (height + Self.gap), height)
                }
            }
            start += span + Self.gap
        }
    }

    mutating func keepReady(_ columns: [Column], runsAcross: Bool) {
        let here = frames
        arrange(columns, runsAcross: runsAcross)
        moveAll(runsAcross: runsAcross, by: 1)
        frames.merge(here) { $1 }
    }

    mutating func changeWorkspace(to index: Int, focus: Window, runsAcross: Bool) {
        displays[0].current = index
        focused = focus
        moveAll(runsAcross: runsAcross, by: -1)
    }

    private mutating func moveAll(runsAcross: Bool, by displays: CGFloat) {
        let offset = runsAcross ? CGVector(dx: 0, dy: Self.size.height * displays)
            : CGVector(dx: Self.size.width * displays, dy: 0)
        frames = frames.mapValues { $0.offsetBy(dx: offset.dx, dy: offset.dy) }
    }

    mutating func waitOutside(_ window: Window, runsAcross: Bool) {
        let area = Self.area(of: displays[0])
        let edge: CGRectEdge = runsAcross ? .maxXEdge : .minYEdge
        let half = area.divided(atDistance: (runsAcross ? area.width : area.height) / 2, from: edge).slice
        frames[window] = runsAcross ? half.offsetBy(dx: Self.size.width / 2, dy: 0)
            : half.offsetBy(dx: 0, dy: -half.maxY)
    }
}
