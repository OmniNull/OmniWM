// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import SwiftUI
import XCTest

@MainActor
final class SettingsBlockTests: XCTestCase {
    private func scene(_ pin: SettingsPin, _ fixture: SettingsControlFixture) -> SettingsBlockScene {
        let displays = SettingsBlockDisplays(
            context: fixture.context(), monitors: fixture.monitors, pinned: [pin.display].compactMap(\.self)
        )
        return SettingsBlockScene(
            pin: pin, context: displays.context(fixture.context(), for: pin), monitors: fixture.monitors,
            displays: displays, apps: SettingsApps(), open: {}, replace: { _ in }
        )
    }

    func testEveryBlockFitsItsSpace() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock", displays: ["Desk", "A display with a long name"])
        defer { fixture.close() }
        let settings = fixture.settings
        settings.appRules = [AppRule(bundleId: "com.example.app", layout: .float)]
        settings.dwindle.useGlobalGaps = false
        let board = 2 * SettingsGrid.narrowestColumn + SettingsGrid.spacing
        let longDisplay = OutputId(from: fixture.monitors[1])
        func check(_ view: some View, pin: SettingsPin) {
            let room = SettingsGrid.size(of: pin.size.span, in: board, rowHeight: SettingsPinnedView.rowHeight)
            let size = NSHostingController(rootView: view).sizeThatFits(in: room)
            let label = "\(pin.block) \(pin.size) display \(pin.display?.name ?? "all") in \(room)"
            XCTAssertLessThanOrEqual(Float(size.width), Float(room.width), label)
            XCTAssertLessThanOrEqual(Float(size.height), Float(room.height), label)
        }
        func checkSizes(of block: SettingsBlock, on display: OutputId?) {
            for size in block.sizes {
                let pin = SettingsPin(block, on: display, size: size)
                let scene = scene(pin, fixture)
                check(SettingsPinTile(scene: scene), pin: pin)
            }
        }
        for block in SettingsBlock.all(in: settings) {
            checkSizes(of: block, on: nil)
            if case .control = block { checkSizes(of: block, on: longDisplay) }
        }
        var gradient = BorderGradient.default
        gradient.enabled = true
        settings.borders.gradient = gradient
        checkSizes(of: .border, on: nil)
    }

    func testOnlySwitchesShrinkToAnIcon() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        var switches = Set(SettingsControlKey.allCases)
        for provider in QuakeTerminalProvider.allCases {
            fixture.settings.quakeTerminal.provider = provider
            switches = switches.filter { key in
                switch fixture.context().control(key).value(of: key) {
                case .toggle,
                     .overscroll: true
                default: false
                }
            }
        }
        XCTAssertEqual(SettingsControlKey.switches, switches)
        for key in SettingsControlKey.allCases {
            XCTAssertEqual(SettingsBlock.control(key).sizes.contains(.icon), switches.contains(key), key.rawValue)
        }
        for block in SettingsBlock.all(in: fixture.settings) {
            XCTAssertTrue(block.sizes.contains(block.bestSize), block.rawValue)
            XCTAssertTrue(block.sizes.contains(.mini), block.rawValue)
        }
        for pin in SettingsBlock.first(layout: .niri) + SettingsBlock.first(layout: .dwindle) {
            XCTAssertTrue(pin.block.sizes.contains(pin.size), pin.block.rawValue)
        }
    }

    func testALargeBlockHasMoreToShow() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        for block in SettingsBlock.all(in: fixture.settings) where block.sizes.contains(.large) {
            let related = block.related
            XCTAssertEqual(Set(related).count, related.count, "\(block)")
            if case let .control(key) = block { XCTAssertFalse(related.contains(key), "\(block)") }
            switch block {
            case .shortcut,
                 .appRule: XCTAssertTrue(related.isEmpty, "\(block)")
            default: XCTAssertTrue(block.picture != nil || !related.isEmpty, "\(block)")
            }
        }
    }

    func testAValueForAllDisplaysNamesTheOnesThatDiffer() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock", displays: ["Desk", "Side", "Wall"])
        defer { fixture.close() }
        let settings = fixture.settings
        let shared = settings.gaps.size
        let pin = SettingsPin(.control(.space))
        let scopes = ["All displays", "All but Desk", "All but 2", "Each has its own"]
        for (count, scope) in scopes.enumerated() {
            let own = fixture.monitors.prefix(count).map { MonitorOverrideTarget.connected($0) }
            XCTAssertEqual(fixture.context().exceptions(to: .space).map(\.id), own.map(\.id))
            XCTAssertEqual(scene(pin, fixture).scope, scope)
            guard count < fixture.monitors.count else { continue }
            fixture.setSpace(shared + 1, on: .connected(fixture.monitors[count]))
        }
        XCTAssertEqual(fixture.context().exceptions(to: .margins).count, 0)
        XCTAssertEqual(fixture.context(.connected(fixture.monitors[0])).exceptions(to: .space).count, 0)
        XCTAssertEqual(
            scene(SettingsPin(.control(.space), on: OutputId(from: fixture.monitors[1])), fixture).scope,
            "Side"
        )
        XCTAssertEqual(settings.gaps.size, shared)
    }

    func testEveryControlSaysItsValueInAFewWords() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        fixture.settings.dwindle.useGlobalGaps = false
        let target = MonitorOverrideTarget.connected(fixture.monitors[0])
        for key in SettingsControlKey.allCases {
            for target in [nil, target] {
                let value = fixture.context(target).control(key).value(of: key)
                XCTAssertFalse(value.summary.isEmpty, "\(key)")
                XCTAssertFalse(value.isOwn, "\(key)")
            }
        }
    }

    func testAShortcutIsRecordedInItsBlock() throws {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        let settings = fixture.settings
        func binding(_ id: String) -> HotkeyTrigger? {
            settings.hotkeyBindings.first { $0.id == id }?.binding
        }
        let before = try XCTUnwrap(binding("focus.right"))
        let taken = try XCTUnwrap(binding("focus.left"))
        let recorder = SettingsShortcutRecorder(id: "focus.right", context: fixture.context())
        recorder.start()
        XCTAssertTrue(recorder.isRecording)
        recorder.capture(taken)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(binding("focus.right"), before)
        XCTAssertNil(fixture.undo.current)
        try recorder.replaceConflict(XCTUnwrap(recorder.conflict))
        XCTAssertEqual(binding("focus.right"), taken)
        XCTAssertEqual(binding("focus.left"), .unassigned)
        fixture.undo.undo()
        XCTAssertEqual(binding("focus.right"), before)
        XCTAssertEqual(binding("focus.left"), taken)
        XCTAssertEqual(
            fixture.controller.hotkeys.configuration.bindings.first { $0.id == "focus.right" }?.binding, before
        )
    }

    func testARuleChangesItsWindowsAndGoesBack() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        let settings = fixture.settings
        let rules = [AppRule(bundleId: "com.example.one", layout: .float), AppRule(bundleId: "com.example.two")]
        settings.appRules = rules
        let context = fixture.context()
        for action in [WindowRuleLayoutAction.tile, .auto] {
            context.choose(action, in: context.layoutOfRule(rules[0].id))
            XCTAssertEqual(settings.appRules[0].effectiveLayoutAction, action)
            XCTAssertEqual(settings.appRules[1], rules[1])
            fixture.undo.undo()
            XCTAssertEqual(settings.appRules, rules)
        }
        let field = context.layoutOfRule(rules[0].id)
        settings.appRules.removeFirst()
        context.choose(.tile, in: field)
        XCTAssertEqual(settings.appRules, [rules[1]])
    }

    func testChoosingABorderColorFollowsTheAppearanceInUse() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        let borders = fixture.settings.borders
        let red = SettingsColor(red: 1, green: 0, blue: 0, alpha: 1)
        let green = SettingsColor(red: 0, green: 1, blue: 0, alpha: 1)
        let context = fixture.context()
        for (dark, isDark) in [(nil, true), (nil, false), (green, true), (green, false)] {
            borders.enabled = false
            borders.color = green
            borders.darkColor = dark
            borders.gradient = .default
            borders.gradient?.enabled = true
            var look = context.border.read()
            look.choose(red, isDark: isDark)
            context.choose(look, in: context.border)
            XCTAssertTrue(borders.enabled)
            XCTAssertEqual(borders.gradient?.enabled, false)
            XCTAssertEqual(borders.darkColor, isDark && dark != nil ? red : dark)
            XCTAssertEqual(borders.color, isDark && dark != nil ? green : red)
            fixture.undo.undo()
            XCTAssertFalse(borders.enabled)
            XCTAssertEqual(borders.color, green)
            XCTAssertEqual(borders.gradient?.enabled, true)
        }
        var look = context.border.read()
        look.gradient?.dark = BorderGradientColors(start: green, end: nil)
        look.setEnds(end: red, isDark: true)
        XCTAssertEqual(look.ends(isDark: true).start, green)
        XCTAssertEqual(look.ends(isDark: true).end, red)
        XCTAssertEqual(look.ends(isDark: false).end, BorderGradient.default.end)
        look.setEnds(start: red, isDark: false)
        XCTAssertEqual(look.ends(isDark: false).start, red)
        XCTAssertEqual(look.ends(isDark: true).start, green)
    }

    func testTheUsualLayoutIsTheOneEveryWorkspaceUses() {
        let fixture = SettingsControlFixture(prefix: "SettingsBlock")
        defer { fixture.close() }
        let workspaces = fixture.settings.workspaces
        func use(_ layouts: [LayoutType]) {
            workspaces.configurations = layouts.enumerated().map { index, layout in
                WorkspaceConfiguration(name: "\(index + 1)", layoutType: layout)
            }
        }
        workspaces.defaultLayoutType = .niri
        for (layouts, usual) in [
            ([LayoutType.dwindle, .dwindle], LayoutType.dwindle), ([.dwindle, .niri], .niri),
            ([.defaultLayout, .niri], .niri)
        ] {
            use(layouts)
            XCTAssertEqual(workspaces.usualLayout, usual, "\(layouts)")
        }
        workspaces.defaultLayoutType = .dwindle
        use([.dwindle, .niri])
        XCTAssertEqual(workspaces.usualLayout, .dwindle)
    }
}
