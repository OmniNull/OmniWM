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
        var additions: Set<TourStore.Item> = []
    }

    enum Panel: Equatable {
        case windows(String)
        case commands(String)
        case switcher(WindowSwitcherLook, Window)
        case terminal(String)
        case menu(TourMenu.Content)
        case pins(TourPins.Content)
        case store(TourStore.Content)
        case sponsors(Int?)
    }

    static let size = CGSize(width: 752, height: 432)
    static let menuBar: CGFloat = 20
    static let gap: CGFloat = 10
    static let tabWidth: CGFloat = 8

    private(set) var frames: [Window: CGRect] = [:]
    private(set) var focused: Window?
    private(set) var tabs: [Tabs] = []
    var displays = [Display(frame: CGRect(origin: .zero, size: size), workspaces: ["1", "2", "3"])]
    var panel: Panel?
    var caption: String?
    var pointer: CGPoint?
    var dimsOthers = false

    static func area(of display: CGRect) -> CGRect {
        display.divided(atDistance: menuBar, from: .minYEdge).remainder.insetBy(dx: gap, dy: gap)
    }

    mutating func arrange(
        _ columns: [Column], focus: Window? = nil, runsAcross: Bool = true, on display: Int = 0, clears: Bool = true
    ) {
        if clears {
            tabs = []
            frames = [:]
        }
        if let focus { focused = focus }
        let area = Self.area(of: displays[display].frame)
        let length = runsAcross ? area.width : area.height, depth = runsAcross ? area.height : area.width
        func place(_ along: CGFloat, _ span: CGFloat, _ across: CGFloat, _ height: CGFloat) -> CGRect {
            let start = along.rounded(), end = (along + span).rounded()
            let top = across.rounded(), bottom = (across + height).rounded()
            guard !runsAcross else {
                return CGRect(x: area.minX + start, y: area.minY + top, width: end - start, height: bottom - top)
            }
            let hidden = area.maxY - start <= area.minY ? Self.menuBar + Self.gap : 0
            return CGRect(
                x: area.minX + top, y: area.maxY - end - hidden, width: bottom - top, height: end - start
            )
        }
        var start: CGFloat = 0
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

    mutating func waitOutside(_ window: Window, runsAcross: Bool) {
        let area = Self.area(of: displays[0].frame)
        let edge: CGRectEdge = runsAcross ? .maxXEdge : .minYEdge
        let half = area.divided(atDistance: (runsAcross ? area.width : area.height) / 2, from: edge).slice
        frames[window] = runsAcross ? half.offsetBy(dx: Self.size.width / 2, dy: 0)
            : half.offsetBy(dx: 0, dy: -half.maxY)
    }
}
