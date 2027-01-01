// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class WelcomeSetupTests: XCTestCase {
    func testALayoutAndASetPersistTogetherAndCanBeUndone() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }

        fixture.controller.observeConfirmedSettingsEdits()
        let manager = fixture.controller.workspaceManager
        let workspaceName = try XCTUnwrap(fixture.settings.workspaces.configurations.first?.name)
        let workspace = try XCTUnwrap(manager.workspaceId(for: workspaceName, createIfMissing: true))
        let vim = HotkeySet(directions: .vim), arrows = HotkeySet()

        let first = WelcomeSetup(settings: fixture.settings)
        XCTAssertTrue(first.apply(preset(.tiling), shortcuts: WelcomeShortcuts(set: vim)), first.errorMessage ?? "")
        XCTAssertEqual(manager.activeLayoutKind(for: workspace), .dwindle)
        let tiling = fixture.reloadSettings()
        XCTAssertEqual(tiling.workspaces.layoutType(for: workspaceName), .dwindle)
        XCTAssertEqual(tiling.hotkeySet, vim)
        XCTAssertEqual(globals(tiling), globals(HotkeyBindingRegistry.defaults(in: vim)))

        let reopened = WelcomeSetup(settings: tiling)
        XCTAssertTrue(
            reopened.apply(preset(.scrolling), shortcuts: WelcomeShortcuts(set: arrows)), reopened.errorMessage ?? ""
        )
        let scrolling = fixture.reloadSettings()
        XCTAssertEqual(scrolling.workspaces.layoutType(for: workspaceName), .niri)
        XCTAssertEqual(globals(scrolling), globals(HotkeyBindingRegistry.defaults(in: arrows)))

        let displayName = "Writing"
        let index = try XCTUnwrap(tiling.workspaces.configurations.firstIndex { $0.name == workspaceName })
        tiling.workspaces.configurations[index].displayName = displayName
        XCTAssertTrue(reopened.undo(), reopened.errorMessage ?? "")
        let restored = fixture.reloadSettings()
        XCTAssertEqual(restored.workspaces.layoutType(for: workspaceName), .dwindle)
        XCTAssertEqual(restored.workspaces.configurations.first { $0.name == workspaceName }?.displayName, displayName)
        XCTAssertEqual(restored.hotkeySet, vim)
        XCTAssertEqual(globals(restored), globals(HotkeyBindingRegistry.defaults(in: vim)))
    }

    func testOwnShortcutsOutliveASetAndItsUndo() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let set = try XCTUnwrap(fixture.settings.hotkeySet)
        let left = set.trigger(for: "focus.left"), right = set.trigger(for: "focus.right")
        fixture.settings.updateTrigger(for: "focus.left", newTrigger: right)
        fixture.settings.updateTrigger(for: "focus.right", newTrigger: left)
        fixture.settings.updateTrigger(for: "overview.nextDisplay", newTrigger: set.trigger(for: "focus.up"))
        fixture.settings.flushNow()
        let before = fixture.reloadSettings().hotkeyBindings

        let setup = WelcomeSetup(settings: fixture.reloadSettings())
        let vim = WelcomeShortcuts(set: HotkeySet(directions: .vim))
        XCTAssertTrue(setup.apply(preset(.scrolling), shortcuts: vim), setup.errorMessage ?? "")
        let applied = fixture.reloadSettings().hotkeyBindings
        XCTAssertEqual(applied.first { $0.id == "focus.left" }?.binding, right)
        XCTAssertEqual(applied.first { $0.id == "focus.right" }?.binding, left)
        XCTAssertEqual(applied.first { $0.id == "focus.up" }?.binding, vim.set.trigger(for: "focus.up"))
        XCTAssertEqual(
            applied.filter(\.command.isPresentationLocal), before.filter(\.command.isPresentationLocal)
        )

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.reloadSettings().hotkeyBindings, before)
    }

    func testShortcutsCanStayOff() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let setup = WelcomeSetup(settings: fixture.settings)

        XCTAssertTrue(setup.apply(preset(.macOS), shortcuts: WelcomeShortcuts(isOn: false)), setup.errorMessage ?? "")
        XCTAssertFalse(fixture.reloadSettings().hotkeysEnabled)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        XCTAssertTrue(fixture.reloadSettings().hotkeysEnabled)
    }

    func testRejectedPresetLeavesSettingsUntouched() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let url = fixture.settings.settingsFileURL
        let formula = Data("return { gaps = { size = 4 * 3 } }".utf8)
        try formula.write(to: url, options: .atomic)
        let store = fixture.reloadSettings()
        let before = store.toExport()
        let setup = WelcomeSetup(settings: store)

        XCTAssertFalse(setup.apply(preset(.macOS)))
        XCTAssertNotNil(setup.errorMessage)
        XCTAssertFalse(setup.canUndo)
        XCTAssertEqual(store.toExport(), before)
        XCTAssertEqual(try Data(contentsOf: url), formula)
    }

    func testUndoTakesBackEverythingThePracticeChanged() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let before = fixture.settings.toExport()
        let setup = WelcomeSetup(settings: fixture.settings)
        let display = fixture.display
        let model = WelcomePracticeModel(display: display, setup: setup)
        let start = model.gap

        setup.apply(preset(.tiling))
        for look in WelcomeLook.allCases { model.use(look) }
        model.dragGap(to: 0)
        model.dragGap(to: start)
        model.endGapDrag()
        model.widthPercent = WelcomePracticeModel.widthRange.lowerBound
        model.keepWidth()
        XCTAssertNotEqual(fixture.settings.toExport(), before)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")
        XCTAssertEqual(fixture.settings.toExport(), before)
        XCTAssertFalse(setup.canUndo)
    }

    func testAChoiceOnlyChangesTheLayoutOfAFileThatSaysMore() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let left = try XCTUnwrap(HotkeyBindingRegistry.defaultBinding(for: "focus.left"))
        fixture.settings.updateTrigger(for: left.id, newTrigger: .unassigned)
        fixture.settings.animationsEnabled = false
        fixture.settings.workspaceBar.enabled = false
        fixture.settings.niri.centerFocusedColumn = .always
        for (profile, layout) in [(WelcomeProfile.tiling, LayoutType.dwindle), (.scrolling, .niri)] {
            var expected = fixture.settings.toExport()
            WelcomePreset.setLayout(layout, in: &expected)

            XCTAssertTrue(WelcomeSetup(settings: fixture.settings).apply(WelcomePreset(profile)))

            XCTAssertEqual(fixture.settings.toExport(), expected, "\(profile)")
        }
    }

    func testUndoLeavesWhatWasChangedElsewhere() throws {
        let fixture = Fixture(displays: 2)
        defer { fixture.cleanup() }
        let setup = WelcomeSetup(settings: fixture.settings)
        let model = WelcomePracticeModel(display: fixture.display, setup: setup)
        let other = WelcomeDisplay(fixture.monitors[1], of: fixture.controller)
        let look = WelcomeLook.airy, own = look.values.gap + 1, width = look.values.width + 1
        let before = fixture.settings.borders.color
        model.use(look)
        XCTAssertEqual(fixture.settings.borders.color, look.values.color)

        other.gap = own
        fixture.settings.borders.width = width
        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")

        XCTAssertNil(fixture.settings.gaps.settings(for: fixture.monitors[0]))
        XCTAssertEqual(fixture.settings.gaps.settings(for: fixture.monitors[1])?.innerGap, own)
        XCTAssertEqual(fixture.settings.borders.color, before)
        XCTAssertEqual(fixture.settings.borders.width, width)
    }

    func testUndoLeavesTheRestOfAGlowAndADimmingAlone() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let setup = WelcomeSetup(settings: fixture.settings)
        WelcomePracticeModel(display: fixture.display, setup: setup).use(.neon)
        var glow = try XCTUnwrap(fixture.settings.borders.glow)
        XCTAssertTrue(glow.enabled)
        XCTAssertTrue(fixture.settings.borders.inactiveWindowDimming.enabled)
        glow.radius += 1
        fixture.settings.borders.glow = glow

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")

        XCTAssertEqual(fixture.settings.borders.glow?.enabled, false)
        XCTAssertEqual(fixture.settings.borders.glow?.radius, glow.radius)
        XCTAssertFalse(fixture.settings.borders.inactiveWindowDimming.enabled)
    }

    func testUndoLeavesNoEmptyRowBehind() {
        let fixture = Fixture(displays: 2, layout: .dwindle)
        defer { fixture.cleanup() }
        fixture.settings.dwindle.useGlobalGaps = false
        let before = fixture.settings.toExport()
        let setup = WelcomeSetup(settings: fixture.settings)
        setup.write { fixture.display.setFit(SingleWindowFit(mode: .widthPercent, widthPercent: 60)) }
        setup.write { fixture.display.gap += 1 }
        XCTAssertFalse(fixture.settings.dwindle.monitorOverrides.isEmpty)

        XCTAssertTrue(setup.undo(), setup.errorMessage ?? "")

        XCTAssertEqual(fixture.settings.toExport(), before)
    }

    func testTheGapGoesWhereTheDisplayTakesItFrom() {
        for (layout, sharesGap, hasOwn) in [
            (LayoutType.niri, true, false), (.niri, true, true), (.dwindle, true, false), (.dwindle, false, false)
        ] {
            let fixture = Fixture(layout: layout)
            defer { fixture.cleanup() }
            fixture.settings.dwindle.useGlobalGaps = sharesGap
            if hasOwn {
                var row = MonitorGapSettings(monitorName: "")
                row.innerGap = fixture.settings.gaps.size + 1
                fixture.settings.gaps.update(row, for: fixture.monitors[0])
            }
            let shared = fixture.settings.gaps.size, next = shared + 5

            fixture.display.gap = next

            let label = "\(layout) \(sharesGap) \(hasOwn)"
            XCTAssertEqual(fixture.display.gap, next, label)
            XCTAssertEqual(fixture.settings.gaps.size, sharesGap && !hasOwn ? next : shared, label)
            XCTAssertEqual(
                fixture.settings.gaps.settings(for: fixture.monitors[0])?.innerGap, hasOwn ? next : nil, label
            )
            XCTAssertEqual(
                fixture.settings.dwindle.settings(for: fixture.monitors[0])?.innerGap, sharesGap ? nil : next, label
            )
        }
    }

    func testPullingTheGapSavesOnceAtTheEnd() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let model = WelcomePracticeModel(display: fixture.display, setup: WelcomeSetup(settings: fixture.settings))
        let start = model.gap
        model.dragGap(to: 0)
        for moved in 1 ... 5 { model.dragGap(to: CGFloat(moved)) }
        XCTAssertEqual(fixture.reloadSettings().gaps.size, start)

        model.endGapDrag()

        XCTAssertEqual(fixture.reloadSettings().gaps.size, start + 5)
    }

    func testTheSummaryTellsWhenShortcutsAreOff() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let desk = WelcomeDesk(
            setup: WelcomeSetup(settings: fixture.settings), display: fixture.display, adjust: { _ in }
        )
        fixture.settings.hotkeysEnabled = false
        let keys = desk.sentences.joined().compactMap { piece in
            if case let .word(word, _) = piece, word.id == "keys" { word } else { nil }
        }
        XCTAssertEqual(keys.map(\.text), ["a click"])
    }

    func testTheSummaryNamesTheKeyThatReallyOpensOverview() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let desk = WelcomeDesk(
            setup: WelcomeSetup(settings: fixture.settings), display: fixture.display, adjust: { _ in }
        )
        let written = try XCTUnwrap(fixture.settings.hotkeyBindings.first { $0.command == .presentation(.overview) })
        let other = try XCTUnwrap(fixture.settings.hotkeyBindings.first {
            !$0.binding.isUnassigned && $0.binding != written.binding
        })
        var registered = written
        registered.binding = other.binding

        for (bindings, expected) in [([written], written.binding), ([registered], other.binding), ([], nil)] {
            fixture.display.controller.updateHotkeyBindings(bindings, force: true)
            let named = desk.sentences.joined().contains { piece in
                guard case let .words(text) = piece, let key = expected?.humanReadableString else { return false }
                return text.contains(key)
            }
            XCTAssertEqual(named, expected != nil)
        }
        XCTAssertNotEqual(written.binding.humanReadableString, other.binding.humanReadableString)
    }

    func testTheGapFollowsThePointerWithinItsRange() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let range = WelcomePracticeModel.gapRange
        let model = WelcomePracticeModel(display: fixture.display, setup: WelcomeSetup(settings: fixture.settings))
        let start = model.gap, pointer: CGFloat = 500

        for (moved, expected) in [
            (0, start), (5, start + 5), (-range.upperBound, range.lowerBound), (range.upperBound, range.upperBound),
            (1, start + 1)
        ] {
            model.dragGap(to: pointer + moved)
            XCTAssertEqual(model.gap, expected, "\(moved)")
            XCTAssertEqual(fixture.display.gap, expected, "\(moved)")
        }
    }

    func testALookSetsWhatItsPictureShows() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let setup = WelcomeSetup(settings: fixture.settings)
        let model = WelcomePracticeModel(display: fixture.display, setup: setup)

        for look in WelcomeLook.allCases {
            model.use(look)
            let borders = fixture.settings.borders, values = look.values
            XCTAssertEqual(model.look, look)
            XCTAssertEqual(fixture.display.gap, values.gap, look.title)
            XCTAssertTrue(borders.enabled, look.title)
            XCTAssertEqual(borders.width, values.width, look.title)
            XCTAssertEqual(borders.color, values.color, look.title)
            XCTAssertEqual(borders.darkColor, values.darkColor, look.title)
            XCTAssertEqual(borders.glow?.enabled, values.glow, look.title)
            XCTAssertEqual(borders.inactiveWindowDimming.enabled, values.dimming != nil, look.title)
            if let dimming = values.dimming {
                XCTAssertEqual(borders.inactiveWindowDimming.strength, dimming, look.title)
            }
        }
    }

    func testTheKeptWidthHoldsInBothLayouts() {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let model = WelcomePracticeModel(display: fixture.display, setup: WelcomeSetup(settings: fixture.settings))
        let area = fixture.display.area
        let range = WelcomePracticeModel.widthRange

        for (share, fit) in [
            (0.6, SingleWindowFit(mode: .widthPercent, widthPercent: 60)), (1, SingleWindowFit(mode: .fill)),
            (0.1, SingleWindowFit(mode: .widthPercent, widthPercent: range.lowerBound))
        ] {
            model.setWidth(from: area.midX, to: area.midX - area.width * share / 2)
            model.keepWidth()
            for kept in [fixture.settings.niri.singleWindowFit, fixture.settings.dwindle.singleWindowFit] {
                XCTAssertEqual(kept.mode, fit.mode, "\(share)")
                if fit.mode == .widthPercent { XCTAssertEqual(kept.widthPercent, fit.widthPercent, "\(share)") }
            }
        }
    }

    func testEveryWordChangesWhatItSays() throws {
        let fixture = Fixture()
        defer { fixture.cleanup() }
        let desk = WelcomeDesk(
            setup: WelcomeSetup(settings: fixture.settings), display: fixture.display, adjust: { _ in }
        )
        func words() -> [WelcomeWord] {
            desk.sentences.joined().compactMap { piece in
                if case let .word(word, _) = piece { word } else { nil }
            }
        }

        XCTAssertEqual(Set(words().map(\.id)).count, words().count)
        for id in words().map(\.id) {
            for title in try XCTUnwrap(words().first { $0.id == id }).choices.map(\.title) {
                try XCTUnwrap(words().first { $0.id == id }?.choices.first { $0.title == title }).choose()
                let word = try XCTUnwrap(words().first { $0.id == id })
                XCTAssertEqual(word.choices.filter(\.isOn).map(\.title), [title], id)
            }
        }
    }

    private func preset(_ profile: WelcomeProfile) -> WelcomePreset {
        WelcomePreset(profile, animations: true)
    }

    private func globals(_ settings: SettingsStore) -> [String: HotkeyTrigger] {
        globals(settings.hotkeyBindings)
    }

    private func globals(_ rows: [HotkeyBinding]) -> [String: HotkeyTrigger] {
        Dictionary(uniqueKeysWithValues: rows.filter { !$0.command.isPresentationLocal }.map { ($0.id, $0.binding) })
    }
}

@MainActor
private final class Fixture {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("OmniWMWelcomeSetup-\(UUID().uuidString)", isDirectory: true)
    let settings: SettingsStore
    let controller: WMController
    let monitors: [Monitor]
    let display: WelcomeDisplay

    init(displays: Int = 1, layout: LayoutType = .niri) {
        settings = Self.settings(in: root)
        WelcomeSetup(settings: settings).adjust { WelcomePreset.setLayout(layout, in: &$0) }
        controller = WMController(
            settings: settings,
            clipboardHistoryDirectory: root.appendingPathComponent("clipboard"),
            diagnosticsDirectory: root.appendingPathComponent("diagnostics"),
            ownedWindowRegistry: OwnedWindowRegistry()
        )
        monitors = (1 ... displays).map { id in
            let frame = CGRect(x: CGFloat(id) * 1_600, y: 0, width: 1_600, height: 1_000)
            return Monitor(
                id: .init(displayId: CGDirectDisplayID(id)), displayId: CGDirectDisplayID(id), frame: frame,
                visibleFrame: frame, hasNotch: false, name: "Display \(id)"
            )
        }
        controller.workspaceManager.applyMonitorConfigurationChange(monitors)
        controller.workspaceManager.applySettings()
        display = WelcomeDisplay(monitors[0], of: controller)
    }

    func reloadSettings() -> SettingsStore {
        Self.settings(in: root)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }

    private static func settings(in root: URL) -> SettingsStore {
        SettingsStore(
            persistence: SettingsFilePersistence(
                directory: root.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: root.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: true
        )
    }
}
