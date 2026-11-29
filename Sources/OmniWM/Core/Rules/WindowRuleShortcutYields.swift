// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
struct WindowRuleShortcutYields: ~Copyable {
    private struct Rule {
        let matcher: CompiledWindowRule
        let chords: [KeyBinding]
    }

    private var rules: [Rule] = []
    private var chordsByWindow: [WindowToken: [KeyBinding]] = [:]
    private var appNamesByWindow: [WindowToken: String] = [:]
    private var pending: [KeyBinding] = []
    private(set) var hyperMask: UInt32?
    private(set) var needsAppNames = false

    var isEmpty: Bool {
        rules.isEmpty
    }

    mutating func rebuild(from compiledRules: borrowing [CompiledWindowRule], hyperMask: UInt32) -> Int {
        var distinct = Set<KeyBinding>()
        rules.removeAll(keepingCapacity: true)
        chordsByWindow.removeAll(keepingCapacity: true)
        needsAppNames = false
        let compiled = compiledRules.span
        for index in compiled.indices {
            let rule = compiled[index]
            let chords = rule.rule.passThrough.resolve(hyperMask: hyperMask)
            guard !chords.isEmpty else { continue }
            distinct.formUnion(chords)
            rules.append(Rule(matcher: rule, chords: chords))
            needsAppNames = needsAppNames || rule.rule.appNameSubstring?.isEmpty == false
        }
        if !needsAppNames { appNamesByWindow.removeAll() }
        pending.reserveCapacity(distinct.count)
        self.hyperMask = distinct.isEmpty ? nil : hyperMask
        return distinct.count
    }

    mutating func update(
        for token: WindowToken,
        app: (bundleId: String?, name: String?), title: String?, role: String?, subrole: String?
    ) -> Bool {
        pending.removeAll(keepingCapacity: true)
        let appName = if needsAppNames { currentAppName(app.name, for: token) } else { nil as String? }
        for index in rules.indices {
            guard rules[index].matcher.matches(
                bundleId: app.bundleId, appName: appName, title: title, role: role, subrole: subrole
            ) else { continue }
            for chord in rules[index].chords where !pending.contains(chord) {
                pending.append(chord)
            }
        }
        if pending.isEmpty { return chordsByWindow.removeValue(forKey: token) != nil }
        if let index = chordsByWindow.index(forKey: token), chordsByWindow.values[index] == pending {
            return false
        }
        chordsByWindow[token] = pending.map { $0 }
        return true
    }

    @discardableResult
    mutating func remove(_ token: WindowToken) -> Bool {
        appNamesByWindow.removeValue(forKey: token)
        return chordsByWindow.removeValue(forKey: token) != nil
    }

    func hasAppName(for token: WindowToken) -> Bool {
        appNamesByWindow.index(forKey: token) != nil
    }

    private mutating func currentAppName(_ observed: String?, for token: WindowToken) -> String? {
        let previous = appNamesByWindow[token]
        guard let observed, previous != observed else { return previous }
        appNamesByWindow[token] = observed
        return observed
    }

    mutating func apply(for token: WindowToken?, to hotkeys: borrowing HotkeyCenter) {
        guard let token, let index = chordsByWindow.index(forKey: token) else {
            hotkeys.setRuleShortcutChords([])
            return
        }
        func applyChords(_ chords: inout [KeyBinding]) {
            hotkeys.setRuleShortcutChords(chords)
        }
        applyChords(&chordsByWindow.values[index])
    }
}
