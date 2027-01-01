// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Carbon
@testable import OmniWM
import XCTest

@MainActor
final class HotkeySetTests: XCTestCase {
    private static let listed = WelcomeAllShortcuts.lines.flatMap { $0.ids + $0.shifted } + WelcomeAllShortcuts.swaps

    private let sets = HotkeySet.Directions.allCases.flatMap { directions in
        HotkeySet.Hold.allCases.map { HotkeySet(directions: directions, hold: $0) }
    }

    func testEverySetRegistersEveryShortcutOnce() {
        for set in sets {
            let rows = HotkeyBindingRegistry.defaults(in: set)
            let assigned = globals(rows).filter { !$0.binding.isUnassigned }
            XCTAssertEqual(assigned.map(\.id).sorted(), Self.listed.sorted(), "\(set)")
            XCTAssertEqual(HotkeyCenter.registrationPlan(for: rows).failures, [:], "\(set)")
            for row in assigned {
                let held = WelcomeAllShortcuts.swaps.contains(row.id)
                    ? UInt32(controlKey | optionKey | cmdKey) : set.hold.modifiers
                XCTAssertEqual(
                    row.binding.chordBinding.map { $0.modifiers & ~UInt32(shiftKey) }, held, "\(set) \(row.id)"
                )
            }
        }
    }

    func testTheListInSetupPutsShiftBesideItsKey() throws {
        for set in sets {
            for line in WelcomeAllShortcuts.lines where !line.shifted.isEmpty {
                let plain = try line.ids.map { try XCTUnwrap(set.trigger(for: $0).chordBinding) }
                XCTAssertEqual(
                    line.shifted.map { set.trigger(for: $0).chordBinding },
                    plain.map { KeyBinding(keyCode: $0.keyCode, modifiers: $0.modifiers | UInt32(shiftKey)) }
                )
            }
        }
    }

    func testOnlyDirectionsDifferBetweenTheTwo() {
        let arrows = HotkeySet(), vim = HotkeySet(directions: .vim)
        let different = globals(HotkeyBindingRegistry.defaults()).map(\.id).filter {
            arrows.trigger(for: $0) != vim.trigger(for: $0)
        }
        let directions = ["left", "down", "up", "right"]
        XCTAssertEqual(
            Set(different), Set(directions.flatMap { ["focus.\($0)", "move.\($0)", "moveColumn.\($0)"] })
        )
    }

    func testANewFileStartsWithTheArrowKeysAndSaysSo() throws {
        try withSettings { directory in
            let store = reload(directory)
            XCTAssertEqual(store.hotkeySet, HotkeySet())
            XCTAssertEqual(globals(store.hotkeyBindings), globals(HotkeyBindingRegistry.defaults(in: HotkeySet())))
            XCTAssertTrue(SettingsFilePersistence.hasSettings(in: directory))
        }
    }

    func testAFileWithoutASetKeepsTheShortcutsItHad() throws {
        try withSettings("return { gaps = { size = 12 } }") { directory in
            let store = reload(directory)
            XCTAssertNil(store.hotkeySet)
            XCTAssertEqual(globals(store.hotkeyBindings), globals(HotkeyBindingRegistry.defaults()))

            store.gaps.size += 1
            store.flushNow()
            XCTAssertNil(reload(directory).hotkeySet)
            XCTAssertEqual(globals(reload(directory).hotkeyBindings), globals(HotkeyBindingRegistry.defaults()))
        }
    }

    func testAShortFileCanNameItsSet() throws {
        let set = HotkeySet(directions: .vim, hold: .option)
        let source = """
        return { general = { hotkeySet = "vim", hotkeySetModifiers = "Option" }, gaps = { size = 12 } }
        """
        try withSettings(source) { directory in
            let store = reload(directory)
            XCTAssertEqual(store.hotkeySet, set)
            XCTAssertEqual(globals(store.hotkeyBindings), globals(HotkeyBindingRegistry.defaults(in: set)))

            store.gaps.size += 1
            store.flushNow()
            let saved = try String(contentsOf: store.settingsFileURL, encoding: .utf8)
            XCTAssertEqual(saved, source.replacing("size = 12", with: "size = 13"))
        }
    }

    func testResetGoesBackToTheChosenSet() throws {
        try withSettings { directory in
            let store = reload(directory)
            for set in [nil] + sets.map(Optional.some) {
                store.hotkeySet = set
                let standard = HotkeyBindingRegistry.defaults(in: set)
                let own = HotkeyTrigger.chord(KeyBinding(keyCode: UInt32(kVK_F5), modifiers: 0))
                store.updateTrigger(for: "focus.left", newTrigger: own)
                store.resetBindings(for: "focus.left")
                XCTAssertEqual(
                    store.hotkeyBindings.first { $0.id == "focus.left" },
                    standard.first { $0.id == "focus.left" }
                )
                store.updateTrigger(for: "focus.left", newTrigger: own)
                store.resetHotkeysToDefaults()
                XCTAssertEqual(globals(store.hotkeyBindings), globals(standard))
                XCTAssertEqual(store.hotkeySet, set)
            }
        }
    }

    func testChangingTheSetReplacesOnlyWhatNobodyTouched() {
        for old in [nil] + sets.map(Optional.some) {
            for next in sets where next != old {
                var rows = HotkeyBindingRegistry.defaults(in: old)
                let own = HotkeyTrigger.chord(KeyBinding(keyCode: UInt32(kVK_F5), modifiers: 0))
                let mode = KeyBinding(keyCode: UInt32(kVK_ANSI_H), modifiers: 0)
                edit(&rows, "toggleOverview") { $0.binding = own }
                edit(&rows, "toggleFullscreen") { $0.binding = .unassigned }
                edit(&rows, "focus.left") { $0.modeKey = mode }
                edit(&rows, "palette.reveal") { $0.binding = next.trigger(for: "focus.up") }

                let change = HotkeySetChange(rows, from: old, to: next)
                var expected = HotkeyBindingRegistry.defaults(in: next)
                edit(&expected, "toggleOverview") { $0.binding = own }
                edit(&expected, "toggleFullscreen") { $0.binding = .unassigned }
                edit(&expected, "focus.left") { $0.modeKey = mode }
                edit(&expected, "palette.reveal") { $0.binding = next.trigger(for: "focus.up") }

                XCTAssertEqual(change.changed, expected, "\(String(describing: old)) to \(next)")
                XCTAssertEqual(change.rows.filter(\.isOwn).map(\.id).sorted(), ["toggleFullscreen", "toggleOverview"])
            }
        }
    }

    func testAnOwnShortcutIsNeverTakenByASet() throws {
        let old = HotkeySet(), next = HotkeySet(directions: .vim)
        var rows = HotkeyBindingRegistry.defaults(in: old)
        let taken = next.trigger(for: "focus.left")
        edit(&rows, "openSettings") { $0.binding = taken }

        let change = HotkeySetChange(rows, from: old, to: next), changed = change.changed

        XCTAssertEqual(change.rows.filter(\.isBlocked).map(\.id), ["focus.left"])
        XCTAssertEqual(changed.first { $0.id == "openSettings" }?.binding, taken)
        XCTAssertEqual(changed.first { $0.id == "focus.left" }?.binding, old.trigger(for: "focus.left"))
        XCTAssertEqual(changed.first { $0.id == "focus.right" }?.binding, next.trigger(for: "focus.right"))
        XCTAssertEqual(HotkeyCenter.registrationPlan(for: changed).failures, [:])
    }

    func testAKeyInsideThePaletteTakesNothingFromAGlobalShortcut() {
        let old = HotkeySet(), next = HotkeySet(directions: .vim)
        var rows = HotkeyBindingRegistry.defaults(in: old)
        edit(&rows, "openSettings") { $0.binding = next.trigger(for: "focus.left") }
        edit(&rows, "palette.reveal") { $0.binding = old.trigger(for: "focus.left") }

        let changed = HotkeySetChange(rows, from: old, to: next).changed

        XCTAssertEqual(changed.first { $0.id == "focus.left" }?.binding, old.trigger(for: "focus.left"))
        XCTAssertEqual(changed.first { $0.id == "palette.reveal" }?.binding, old.trigger(for: "focus.left"))
    }

    func testAShortcutWhoseOldKeyIsNeededElsewhereEndsUpWithoutOne() {
        let next = HotkeySet(hold: .option), terminal = next.trigger(for: "toggleQuakeTerminal")
        var rows = HotkeyBindingRegistry.defaults()
        XCTAssertEqual(rows.first { $0.id == "toggleColumnTabbed" }?.binding, terminal)
        edit(&rows, "openSettings") { $0.binding = next.trigger(for: "toggleColumnTabbed") }

        let change = HotkeySetChange(rows, from: nil, to: next), changed = change.changed

        XCTAssertEqual(change.rows.filter(\.isBlocked).map(\.id), ["toggleColumnTabbed"])
        XCTAssertEqual(changed.first { $0.id == "toggleColumnTabbed" }?.binding, .unassigned)
        XCTAssertEqual(changed.first { $0.id == "toggleQuakeTerminal" }?.binding, terminal)
        XCTAssertEqual(HotkeyCenter.registrationPlan(for: changed).failures, [:])
    }

    func testCapsLockCanStandInForBothHeldKeysInAnyOrder() throws {
        let prior = try XCTUnwrap(HyperKeyModifiers(carbonMask: KeySymbolMapper.hyperModifiers))
        defer { KeySymbolMapper.setHyperKeyModifiers(prior) }
        for flags in [[cmdKey, shiftKey], [shiftKey, cmdKey]] {
            for set in sets {
                try withSettings { directory in
                    let store = reload(directory)
                    store.hotkeySet = set
                    store.hotkeyBindings = HotkeyBindingRegistry.defaults(in: set)
                    let own = KeyBinding(keyCode: UInt32(kVK_F5), modifiers: store.hyperKeyModifiers.carbonMask)
                    store.updateBinding(for: "openSettings", newBinding: own)

                    for flag in flags {
                        store.hyperKeyModifiers = try XCTUnwrap(
                            store.hyperKeyModifiers.setting(UInt32(flag), included: false)
                        )
                    }

                    XCTAssertEqual(store.hyperKeyModifiers.carbonMask, UInt32(controlKey | optionKey))
                    var expected = HotkeyBindingRegistry.defaults(in: set)
                    edit(&expected, "openSettings") {
                        $0.binding = .chord(KeyBinding(
                            keyCode: own.keyCode, modifiers: store.hyperKeyModifiers.carbonMask
                        ))
                    }
                    store.flushNow()
                    XCTAssertEqual(globals(store.hotkeyBindings), globals(expected), "\(flags) \(set)")
                    XCTAssertEqual(globals(reload(directory).hotkeyBindings), globals(expected), "\(flags) \(set)")

                    store.hyperKeyModifiers = .default
                    edit(&expected, "openSettings") { $0.binding = .chord(own) }
                    XCTAssertEqual(globals(store.hotkeyBindings), globals(expected), "\(flags) \(set)")
                }
            }
        }
    }

    func testAShortcutSetBackToItsDefaultNoLongerFollowsHyper() throws {
        let prior = try XCTUnwrap(HyperKeyModifiers(carbonMask: KeySymbolMapper.hyperModifiers))
        defer { KeySymbolMapper.setHyperKeyModifiers(prior) }
        let set = HotkeySet(directions: .vim), id = "moveColumn.left"
        let ways: [(SettingsStore) -> Void] = [
            { $0.resetBindings(for: id) },
            { $0.resetHotkeysToDefaults() },
            {
                $0.updateTrigger(for: id, newTrigger: .unassigned)
                $0.resetBindings(for: id)
            }
        ]
        for reset in ways {
            try withSettings { directory in
                let store = reload(directory)
                store.hotkeySet = set
                store.hotkeyBindings = HotkeyBindingRegistry.defaults(in: set)
                store.updateBinding(
                    for: id, newBinding: KeyBinding(
                        keyCode: UInt32(kVK_ANSI_H), modifiers: store.hyperKeyModifiers.carbonMask
                    )
                )
                store.hyperKeyModifiers = try XCTUnwrap(
                    store.hyperKeyModifiers.setting(UInt32(shiftKey), included: false)
                )
                reset(store)
                store.hyperKeyModifiers = try XCTUnwrap(
                    store.hyperKeyModifiers.setting(UInt32(cmdKey), included: false)
                )

                XCTAssertEqual(store.hotkeyBindings, HotkeyBindingRegistry.defaults(in: set))
                XCTAssertEqual(HotkeyCenter.registrationPlan(for: store.hotkeyBindings).failures, [:])
            }
        }
    }

    func testAnOwnHyperShortcutFollowsHyperInAnyOrder() throws {
        let prior = try XCTUnwrap(HyperKeyModifiers(carbonMask: KeySymbolMapper.hyperModifiers))
        defer { KeySymbolMapper.setHyperKeyModifiers(prior) }
        let set = HotkeySet(directions: .vim, hold: .option), id = "moveColumn.left"
        for flags in [[cmdKey, shiftKey], [shiftKey, cmdKey]] {
            try withSettings { directory in
                let store = reload(directory)
                store.hotkeySet = set
                store.hotkeyBindings = HotkeyBindingRegistry.defaults(in: set)
                @MainActor func own() -> KeyBinding {
                    KeyBinding(keyCode: UInt32(kVK_ANSI_H), modifiers: store.hyperKeyModifiers.carbonMask)
                }
                store.updateBinding(for: id, newBinding: own())
                for flag in flags {
                    store.hyperKeyModifiers = try XCTUnwrap(
                        store.hyperKeyModifiers.setting(UInt32(flag), included: false)
                    )
                    XCTAssertEqual(store.hotkeyBindings.first { $0.id == id }?.binding, .chord(own()), "\(flags)")
                }
                XCTAssertEqual(
                    store.hotkeyBindings.filter { $0.id != id },
                    HotkeyBindingRegistry.defaults(in: set).filter { $0.id != id }
                )
            }
        }
    }

    private func globals(_ rows: [HotkeyBinding]) -> [HotkeyBinding] {
        rows.filter { !$0.command.isPresentationLocal }
    }

    private func edit(_ rows: inout [HotkeyBinding], _ id: String, _ change: (inout HotkeyBinding) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return XCTFail(id) }
        change(&rows[index])
    }

    private func withSettings(_ source: String? = nil, _ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OmniWMHotkeySet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(SettingsFilePersistence.hasSettings(in: directory))
        if let source {
            try Data(source.utf8).write(to: directory.appendingPathComponent(SettingsFilePersistence.fileName))
        }
        try test(directory)
    }

    private func reload(_ directory: URL) -> SettingsStore {
        SettingsStore(
            persistence: SettingsFilePersistence(directory: directory, startWatching: false, deferSaves: false),
            runtimeState: RuntimeStateStore(directory: directory, deferSaves: false)
        )
    }
}
