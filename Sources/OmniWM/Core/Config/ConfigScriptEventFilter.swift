// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

#if OMNIWM_SCRIPT_ARC_AUDIT
    import ScriptARCCounters
#endif

struct ConfigScriptEventFilter: Equatable, Sendable {
    var bundleIDs: [[UInt8]] = []
    var workspaces: [[UInt8]] = []
    var monitors: [[UInt8]] = []

    borrowing func matchesBundle(_ bundle: borrowing String?) -> Bool {
        Self.matches(bundle, anyOf: bundleIDs)
    }

    borrowing func matches(_ kind: ConfigScriptEventKind, event: borrowing ConfigScriptNativeEvent) -> Bool {
        guard matchesBundle(event.bundleId) else { return false }
        if workspaces.isEmpty, monitors.isEmpty { return true }
        return matchesLocation(kind, event: event)
    }

    @inline(never)
    private borrowing func matchesLocation(
        _ kind: ConfigScriptEventKind,
        event: borrowing ConfigScriptNativeEvent
    ) -> Bool {
        if !workspaces.isEmpty {
            switch kind {
            case .windowOpen,
                 .windowClose,
                 .windowMoveToWorkspace:
                guard case let .workspace(_, name, _, _) = event.edge,
                      Self.matches(name, anyOf: workspaces)
                else { return false }
            default:
                guard Self.matches(event.name, anyOf: workspaces) else { return false }
            }
        }
        if !monitors.isEmpty {
            if kind == .workspaceMoveToMonitor {
                guard case let .monitor(_, name, _, _) = event.edge else { return false }
                return Self.matches(name, anyOf: monitors)
            }
            return Self.matches(event.name, anyOf: monitors)
        }
        return true
    }

    private static func matches(_ value: borrowing String?, anyOf candidates: borrowing [[UInt8]]) -> Bool {
        if candidates.isEmpty { return true }
        guard value != nil else { return false }
        return matchesBytes(value!, anyOf: candidates)
    }

    private static func matchesBytes(_ value: borrowing String, anyOf candidates: borrowing [[UInt8]]) -> Bool {
        let bytes = value.utf8
        for index in candidates.indices where bytes.elementsEqual(candidates[index]) { return true }
        return false
    }
}

struct ConfigScriptEventFiltering: ~Copyable {
    struct Sample: ~Copyable {
        var applied = false
        var excludesAll = false
        var excluded: ConfigScriptListenerMask?
    }

    struct ResidentMask {
        private var value = ConfigScriptListenerMask()
        private var present = false

        var readsMask: ConfigScriptListenerMask? {
            present ? value : nil
        }

        @inline(never)
        borrowing func contains(_ index: Int) -> Bool {
            if !present { return false }
            return value.contains(index)
        }

        mutating func clear() {
            present = false
        }

        mutating func store(_ mask: ConfigScriptListenerMask?) -> Bool {
            if let mask {
                value = mask
                present = true
            } else {
                present = false
            }
            return present
        }

        mutating func take(into target: inout Self) -> Bool {
            guard present else { return false }
            target.value = value
            target.present = true
            present = false
            return true
        }
    }

    private struct Plan {
        let range: Range<Int>
        let listenerCount: Int
    }

    private struct Rule {
        let index: Int
        let filter: ConfigScriptEventFilter
    }

    private let plans: [Plan?]
    private let rules: [Rule]
    private var samples: [ResidentMask]

    init(events: [ConfigScriptEventListener], capacity: Int) {
        var plans: [ConfigScriptEventKind: [Rule]] = [:]
        for (index, event) in events.enumerated() {
            if let filter = event.filter {
                plans[event.kind, default: []].append(Rule(index: index, filter: filter))
            }
        }
        guard !plans.isEmpty else {
            self.plans = []
            rules = []
            samples = []
            return
        }
        let count = ConfigScriptEventKind.allCases.count
        var listenerCounts = Array(repeating: 0, count: count)
        for event in events { listenerCounts[event.kind.filterPlanIndex] += 1 }
        var compiled = [Plan?](repeating: nil, count: count)
        var rules: [Rule] = []
        for (kind, group) in plans {
            let start = rules.count
            let index = kind.filterPlanIndex
            rules.append(contentsOf: group)
            compiled[index] = Plan(range: start ..< rules.count, listenerCount: listenerCounts[index])
        }
        self.plans = compiled
        self.rules = rules
        samples = Array(repeating: ResidentMask(), count: capacity)
    }

    func exclusions(
        for kind: ConfigScriptEventKind, matching: (borrowing ConfigScriptEventFilter) -> Bool
    ) -> Sample {
        guard !plans.isEmpty, let plan = plans[kind.filterPlanIndex] else { return Sample() }
        return Self.exclusions(in: rules.span, plan: plan, matching: matching)
    }

    private static func exclusions(
        in rules: borrowing Span<Rule>, plan: Plan,
        matching: (borrowing ConfigScriptEventFilter) -> Bool
    ) -> Sample {
        var sample = Sample(applied: true)
        var misses = 0
        for position in plan.range where !matching(rules[position].filter) {
            if sample.excluded == nil { sample.excluded = ConfigScriptListenerMask() }
            sample.excluded?.insert(rules[position].index)
            misses += 1
        }
        sample.excludesAll = misses == plan.listenerCount
        return sample
    }

    mutating func store(_ sample: consuming Sample, at slot: Int) {
        guard sample.applied else { return }
        if samples[slot].store(sample.excluded) {
            #if OMNIWM_SCRIPT_ARC_AUDIT
                script_arc_event_filter_mask_stored()
            #endif
        }
    }

    mutating func retire() {
        samples.removeAll()
    }

    mutating func take(at slot: Int, into target: inout ResidentMask) {
        guard !samples.isEmpty else { return }
        if samples[slot].take(into: &target) {
            #if OMNIWM_SCRIPT_ARC_AUDIT
                script_arc_event_filter_mask_taken()
            #endif
        }
    }
}

extension ConfigScriptEventKind {
    fileprivate var filterPlanIndex: Int {
        switch self {
        case .workspaceActive: 0
        case .windowActive: 1
        case .monitorFocused: 2
        case .keybindsSubmap: 3
        case .configReloaded: 4
        case .layoutChanged: 5
        case .windowOpen: 6
        case .windowClose: 7
        case .windowMoveToWorkspace: 8
        case .workspaceCreated: 9
        case .workspaceRemoved: 10
        case .workspaceMoveToMonitor: 11
        case .monitorAdded: 12
        case .monitorRemoved: 13
        case .monitorLayoutChanged: 14
        case .windowTitle: 15
        case .windowMinimize: 16
        case .windowFullscreen: 17
        case .windowUpdateState: 18
        case .appActivated: 19
        case .appDeactivated: 20
        case .appHidden: 21
        case .appShown: 22
        case .appLaunched: 23
        case .appQuit: 24
        case .systemSleep: 25
        case .systemWake: 26
        case .systemTheme: 27
        case .windowMoved: 28
        case .windowResized: 29
        }
    }
}
