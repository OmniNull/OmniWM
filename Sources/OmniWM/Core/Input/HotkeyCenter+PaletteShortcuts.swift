// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension HotkeyCenter {
    func setPaletteShortcutChords(_ chords: [KeyBinding]) {
        guard paletteShortcutChords != chords else { return }
        paletteShortcutChords = chords
        updatePresentationShortcutYield()
    }

    func setOverviewShortcutChords(_ chords: [KeyBinding]) {
        guard overviewShortcutChords != chords else { return }
        overviewShortcutChords = chords
        updatePresentationShortcutYield()
    }

    private func updatePresentationShortcutYield() {
        let chords = if overviewShortcutChords.isEmpty {
            paletteShortcutChords
        } else if paletteShortcutChords.isEmpty {
            overviewShortcutChords
        } else {
            paletteShortcutChords + overviewShortcutChords
        }
        guard presentationShortcutChords != chords else { return }
        applyShortcutYieldChange(from: presentationShortcutChords, to: chords, keeping: ruleShortcutChords)
        presentationShortcutChords = chords
    }

    func setRuleShortcutChords(_ chords: borrowing [KeyBinding]) {
        func apply(_ previous: inout [KeyBinding], _ palette: inout [KeyBinding]) {
            guard !Self.sameChords(previous, chords) else { return }
            applyShortcutYieldChange(from: previous, to: chords, keeping: palette)
            previous.removeAll(keepingCapacity: true)
            let next = chords.span
            for index in next.indices { previous.append(next[index]) }
        }
        apply(&ruleShortcutChords, &presentationShortcutChords)
    }

    func reserveRuleShortcutChords(_ count: Int) {
        ruleShortcutChords.reserveCapacity(count)
    }

    func yieldsToPalette(_ binding: KeyBinding) -> Bool {
        Self.yields(binding, to: paletteShortcutChords)
    }

    func yieldsCommandShortcut(_ binding: KeyBinding) -> Bool {
        Self.yields(binding, to: presentationShortcutChords) || Self.yields(binding, to: ruleShortcutChords)
    }

    private static func sameChords(_ previous: borrowing [KeyBinding], _ next: borrowing [KeyBinding]) -> Bool {
        guard previous.count == next.count else { return false }
        for index in previous.indices where previous[index] != next[index] { return false }
        return true
    }

    private static func yields(_ binding: KeyBinding, to chords: borrowing [KeyBinding]) -> Bool {
        let span = chords.span
        for index in span.indices where span[index].conflicts(with: binding) { return true }
        return false
    }

    private func applyShortcutYieldChange(
        from previous: borrowing [KeyBinding],
        to next: borrowing [KeyBinding],
        keeping other: borrowing [KeyBinding]
    ) {
        heldTapKeys.retire { binding, _, source, _ in
            guard case .sided = source else { return false }
            return Self.yields(binding, to: next)
        }
        guard isRunning, !commandHotkeysSuspended else { return }
        updateCarbonYield(from: previous, to: next, keeping: other)
        if hyperTriggerTap != nil, updateSidedYield(from: previous, to: next, keeping: other) {
            updateEventTapEnablement()
        }
    }

    private func updateCarbonYield(
        from previous: borrowing [KeyBinding],
        to next: borrowing [KeyBinding],
        keeping other: borrowing [KeyBinding]
    ) {
        let registrations = commandRegistrationPlan.registrations.span
        for index in registrations.indices {
            let binding = registrations[index].binding
            guard !Self.yields(binding, to: other) else { continue }
            let wasYielding = Self.yields(binding, to: previous)
            let isYielding = Self.yields(binding, to: next)
            guard wasYielding != isYielding, isRegistrationAllowed(registrations[index].command) else { continue }
            if isYielding {
                carbonRegistrations.unregister(binding)
            } else {
                carbonRegistrations.register(registrations[index], failures: &registrationFailures)
            }
        }
    }

    private func updateSidedYield(
        from previous: borrowing [KeyBinding],
        to next: borrowing [KeyBinding],
        keeping other: borrowing [KeyBinding]
    ) -> Bool {
        var changed = false
        let registrations = commandRegistrationPlan.sideSpecificRegistrations.span
        for index in registrations.indices {
            let binding = registrations[index].binding
            guard !Self.yields(binding, to: other) else { continue }
            let wasYielding = Self.yields(binding, to: previous)
            let isYielding = Self.yields(binding, to: next)
            guard wasYielding != isYielding, isRegistrationAllowed(registrations[index].command) else { continue }
            changed = true
            if isYielding {
                sideSpecificDispatch.removeAll { $0.binding == binding }
            } else {
                sideSpecificDispatch.append(registrations[index].tapEntry)
            }
        }
        return changed
    }
}
