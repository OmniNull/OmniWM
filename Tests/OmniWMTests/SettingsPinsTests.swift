// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class SettingsPinsTests: XCTestCase {
    private let display = OutputId(displayUUID: UUID().uuidString, displayId: 7, name: "Desk")

    private func pins(
        in directory: URL = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsPins"),
        layout: LayoutType = .niri
    ) -> SettingsPins {
        SettingsPins(
            state: RuntimeStateStore(directory: directory, deferSaves: false), layout: layout, undo: SettingsUndo()
        )
    }

    func testPinsSurviveARestart() {
        let directory = TestTemporaryDirectory.makeProcessScoped(prefix: "SettingsPins")
        let first = pins(in: directory)
        first.removeAll()
        first.add(.control(.space))
        first.add(.control(.space), on: display)
        first.add(.border)
        first.resize(first.pins[2].id, to: .large)
        first.resize(first.pins[0].id, to: .wide)
        first.move(first.pins[2].id, before: first.pins[0].id)
        XCTAssertEqual(first.pins.map(\.block), [.border, .control(.space), .control(.space)])
        XCTAssertEqual(first.pins.map(\.size), [.large, .wide, SettingsBlock.control(.space).bestSize])
        let second = pins(in: directory)
        XCTAssertEqual(second.pins, first.pins)
        second.removeAll()
        XCTAssertEqual(pins(in: directory).pins, [])
    }

    func testAPinFromALaterVersionIsLeftOut() throws {
        let known = SavedSettingsPins([SettingsPin(.control(.peek)), SettingsPin(.control(.loop))])
        let text = try String(decoding: JSONEncoder().encode(known), as: UTF8.self)
        let later = text.replacingOccurrences(of: SettingsBlock.control(.peek).rawValue, with: "control:later")
        XCTAssertNotEqual(text, later)
        let read = try JSONDecoder().decode(SavedSettingsPins.self, from: Data(later.utf8))
        XCTAssertEqual(read.pins, known.pins.map { [$0[1]] })
        let unknown = later.replacingOccurrences(of: SettingsBlock.control(.loop).rawValue, with: "control:later")
        let unreadable = try JSONDecoder().decode(SavedSettingsPins.self, from: Data(unknown.utf8))
        XCTAssertNil(unreadable.pins)
        for saved in [unreadable, SavedSettingsPins([])] {
            let again = try JSONDecoder().decode(SavedSettingsPins.self, from: JSONEncoder().encode(saved))
            XCTAssertEqual(again, saved)
        }
    }

    func testASavedSizeTheBlockDoesNotHaveBecomesItsSmallest() throws {
        let tile = SettingsPin(.control(.loop), size: .icon)
        XCTAssertEqual(tile.size, .icon)
        let text = try String(decoding: JSONEncoder().encode(tile), as: UTF8.self)
        for block in [SettingsBlock.control(.quakeAutoHide), .control(.space), .shortcut("focus.right")] {
            let other = text.replacingOccurrences(of: tile.block.rawValue, with: block.rawValue)
            let read = try JSONDecoder().decode(SettingsPin.self, from: Data(other.utf8))
            XCTAssertEqual(read.block, block)
            XCTAssertEqual(read.size, block.sizes.first)
            XCTAssertNotEqual(read.size, .icon)
        }
    }

    func testPullingChangesOnlyThePulledPin() {
        let pins = pins().pins
        let pull = SettingsPinPull(pin: pins[1].id, start: pins[1].size, size: .large)
        let pulled = pins.pulled(pull)
        XCTAssertEqual(pulled[1].size, .large)
        XCTAssertEqual(pulled.map(\.id), pins.map(\.id))
        XCTAssertEqual(pulled.indices.filter { pulled[$0] != pins[$0] }, [1])
        XCTAssertEqual(pins.pulled(nil), pins)
    }

    func testTheFirstPinsBelongToTheLayoutInUse() {
        for (layout, key) in [
            (LayoutType.niri, SettingsControlKey.oneWindow), (.defaultLayout, .oneWindow), (.dwindle, .splitOneWindow)
        ] {
            let pins = pins(layout: layout)
            XCTAssertEqual(pins.pins.map(\.block), SettingsBlock.first(layout: layout).map(\.block))
            XCTAssertEqual(pins.pins.first?.block, .control(key))
            XCTAssertEqual(Set(pins.pins.map(\.block)).count, pins.pins.count)
        }
    }

    func testEveryChangeIsOneStepBack() {
        let pins = pins()
        let changes: [(SettingsPins) -> Void] = [
            { $0.add(.control(.loop)) }, { $0.remove($0.pins[0].id) },
            { $0.move($0.pins[3].id, before: $0.pins[1].id) },
            { $0.move($0.pins[0].id, before: nil) }, { $0.resize($0.pins[0].id, to: .large) },
            { $0.toggle(.control(.peek), on: nil) }, { $0.toggle(.control(.peek), on: self.display) },
            { $0.replace(self.pin($0.pins[1], on: self.display)) }, { $0.removeAll() }, { $0.putFirstPinsBack() }
        ]
        for (index, change) in changes.enumerated() {
            pins.putFirstPinsBack()
            pins.resize(pins.pins[0].id, to: .wide)
            if index == changes.count - 1 { pins.removeAll() }
            let before = pins.pins
            change(pins)
            XCTAssertNotEqual(pins.pins, before, "\(index)")
            XCTAssertNotNil(pins.undo.name)
            pins.undo.undo()
            XCTAssertEqual(pins.pins, before, "\(index)")
        }
    }

    private func pin(_ pin: SettingsPin, on display: OutputId) -> SettingsPin {
        var pin = pin
        pin.display = display
        return pin
    }

    func testABlockIsPinnedOncePerDisplay() {
        let pins = pins()
        pins.removeAll()
        pins.add(.control(.space))
        pins.add(.control(.space))
        XCTAssertEqual(pins.pins.count, 1)
        pins.add(.control(.space), on: display)
        let sameDisplay = OutputId(displayUUID: display.displayUUID, displayId: 8, name: "Moved")
        XCTAssertTrue(pins.isPinned(.control(.space), on: sameDisplay))
        let both = pins.pins
        pins.replace(pin(both[0], on: sameDisplay))
        XCTAssertEqual(pins.pins, both)
        pins.toggle(.control(.space), on: sameDisplay)
        XCTAssertEqual(pins.pins, [both[0]])
    }

    func testABlockKeepsTheSizeItIsMadeFor() {
        let pins = pins()
        pins.removeAll()
        pins.add(.control(.margins))
        pins.add(.focusFollowsMouse)
        let before = pins.pins
        XCTAssertEqual(before.map(\.size), before.map(\.block.bestSize))
        pins.resize(before[0].id, to: .small)
        XCTAssertEqual(pins.pins, before)
        for size in SettingsBlock.control(.margins).sizes.reversed() {
            pins.resize(before[0].id, to: size)
            XCTAssertEqual(pins.pins[0].size, size)
        }
    }

    func testAPinForSomethingThatIsGoneIsNotShown() {
        let fixture = SettingsControlFixture(prefix: "SettingsPins")
        defer { fixture.close() }
        let settings = fixture.settings
        let rule = AppRule(bundleId: "com.example.app", layout: .float)
        settings.appRules = [rule]
        let pins = pins()
        pins.removeAll()
        pins.add(.appRule(rule.id))
        pins.add(.shortcut("no.such.action"))
        XCTAssertEqual(pins.shown(in: settings).map(\.block), [.appRule(rule.id)])
        settings.appRules = []
        XCTAssertEqual(pins.shown(in: settings), [])
        XCTAssertEqual(pins.pins.count, 2)
    }

    func testEveryBlockKeepsItsNameAndLeadsToAPage() {
        let fixture = SettingsControlFixture(prefix: "SettingsPins")
        defer { fixture.close() }
        let settings = fixture.settings
        settings.appRules = [AppRule(bundleId: "com.example.app", layout: .float)]
        let blocks = SettingsBlock.all(in: settings)
        XCTAssertEqual(Set(blocks).count, blocks.count)
        XCTAssertTrue(Set(blocks).isSuperset(of: SettingsControlKey.allCases.map(SettingsBlock.init(for:))))
        for layout in [LayoutType.niri, .dwindle] {
            XCTAssertTrue(Set(blocks).isSuperset(of: SettingsBlock.suggested(layout: layout)), "\(layout)")
        }
        for block in blocks {
            XCTAssertEqual(SettingsBlock(rawValue: block.rawValue), block)
            XCTAssertTrue(block.exists(in: settings))
            XCTAssertFalse(block.title(in: settings, apps: SettingsApps()).isEmpty)
            XCTAssertEqual(SettingsTopic.containing(block.route(on: nil)), block.topic, block.rawValue)
        }
        for name in ["", "border:", "control:later", "appRule:12", "shortcut"] {
            XCTAssertNil(SettingsBlock(rawValue: name), name)
        }
    }

    func testAPinHoldsADisplayOnlyForSettingsThatCanDiffer() {
        let fixture = SettingsControlFixture(prefix: "SettingsPins")
        defer { fixture.close() }
        let target = MonitorOverrideTarget.connected(fixture.monitors[0])
        let nameless = MonitorOverrideTarget.saved(OutputId(name: "Panel"), .row(UUID()))
        for key in SettingsControlKey.allCases {
            XCTAssertEqual(key.display(target), key.isShared ? nil : OutputId(from: fixture.monitors[0]))
            XCTAssertNil(key.display(nil))
            XCTAssertEqual(key.canPin(on: nil), !key.needsDisplay, "\(key)")
            XCTAssertTrue(key.canPin(on: target), "\(key)")
            XCTAssertEqual(key.canPin(on: nameless), key.isShared, "\(key)")
        }
    }

    func testAPinLeadsToItsDisplayAlsoWhileThatIsAway() {
        let fixture = SettingsControlFixture(prefix: "SettingsPins", displays: ["Desk", "Desk"])
        defer { fixture.close() }
        let context = fixture.context()
        let away = OutputId(displayId: 9, name: "Away")
        let displays = SettingsBlockDisplays(
            context: context, monitors: fixture.monitors, pinned: [away, OutputId(from: fixture.monitors[0]), away]
        )
        XCTAssertEqual(displays.choices.map(\.output), fixture.monitors.map(OutputId.init(from:)) + [away])
        XCTAssertEqual(Set(displays.choices.map(\.output.routeID)).count, displays.choices.count)
        XCTAssertNil(displays.target(nil))
        for monitor in fixture.monitors {
            XCTAssertEqual(displays.target(OutputId(from: monitor))?.monitor?.id, monitor.id)
        }
        let target = displays.target(away)
        XCTAssertNil(target?.monitor)
        let size = fixture.settings.gaps.size
        fixture.setSpace(size + 1, on: target)
        fixture.setSpace(size + 2, on: target)
        XCTAssertEqual(fixture.settings.gaps.monitorOverrides.map(\.innerGap), [size + 2])
    }

    func testTheGalleryHasAShelfForEverythingThatCanBePinned() {
        let fixture = SettingsControlFixture(prefix: "SettingsPins")
        defer { fixture.close() }
        fixture.settings.appRules = [AppRule(bundleId: "com.example.app")]
        let shelves = Set(SettingsPinGallery.Shelf.allCases.flatMap(\.topics))
        XCTAssertEqual(Set(SettingsBlock.all(in: fixture.settings).map(\.topic)).subtracting(shelves), [])
    }
}
