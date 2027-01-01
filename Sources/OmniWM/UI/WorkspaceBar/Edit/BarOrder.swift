// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

struct BarPlace: Equatable, Sendable {
    var lane: ShellLane
    var index: Int
}

struct BarOrder: Equatable, Sendable {
    private var leading: [String]
    private var center: [String]
    private var trailing: [String]

    init(leading: [String], center: [String] = [], trailing: [String]) {
        self.leading = leading
        self.center = center
        self.trailing = trailing
    }

    init(_ config: ShellConfig) {
        leading = config.leading
        center = config.center
        trailing = config.trailing
    }

    init(_ layout: ShellBarLayout) {
        leading = layout.leading
        center = layout.center
        trailing = layout.trailing
    }

    subscript(lane: ShellLane) -> [String] {
        get {
            switch lane {
            case .leading: leading
            case .center: center
            case .trailing: trailing
            }
        }
        set {
            switch lane {
            case .leading: leading = newValue
            case .center: center = newValue
            case .trailing: trailing = newValue
            }
        }
    }

    func place(of name: String) -> BarPlace? {
        for lane in ShellLane.allCases {
            if let index = self[lane].firstIndex(of: name) { return BarPlace(lane: lane, index: index) }
        }
        return nil
    }

    mutating func remove(_ name: String) {
        for lane in ShellLane.allCases where self[lane].contains(name) {
            self[lane].removeAll { $0 == name }
        }
    }

    mutating func put(_ name: String, at place: BarPlace) {
        remove(name)
        self[place.lane].insert(name, at: min(max(0, place.index), self[place.lane].count))
    }

    func write(to layout: inout ShellBarLayout) {
        layout.leading = leading
        layout.center = center
        layout.trailing = trailing
    }
}
