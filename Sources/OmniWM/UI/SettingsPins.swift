// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsPin: Hashable, Identifiable, Sendable {
    enum Size: String, Codable, Sendable {
        case icon, mini, small, wide, large

        var title: String {
            rawValue.capitalized
        }

        var span: SettingsGrid.Span {
            switch self {
            case .icon: SettingsGrid.Span()
            case .mini: SettingsGrid.Span(columns: 2)
            case .small: SettingsGrid.Span(columns: 2, rows: 2)
            case .wide: SettingsGrid.Span(columns: 4, rows: 2)
            case .large: SettingsGrid.Span(columns: 4, rows: 4)
            }
        }
    }

    let id: UUID
    var block: SettingsBlock
    var display: OutputId?
    var size: Size

    init(_ block: SettingsBlock, on display: OutputId? = nil, size: Size = .mini) {
        id = UUID()
        self.block = block
        self.display = display
        self.size = block.allowed(size)
    }

    func isSame(_ block: SettingsBlock, on other: OutputId?) -> Bool {
        self.block == block && display?.selectionIdentity == other?.selectionIdentity
    }
}

extension SettingsPin: Codable {
    private enum CodingKeys: CodingKey {
        case id, block, display, size
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        display = try values.decodeIfPresent(OutputId.self, forKey: .display)
        guard let block = try SettingsBlock(rawValue: values.decode(String.self, forKey: .block)) else {
            throw DecodingError.dataCorruptedError(forKey: .block, in: values, debugDescription: "Unknown block")
        }
        self.block = block
        size = try block.allowed(values.decode(Size.self, forKey: .size))
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(block.rawValue, forKey: .block)
        try values.encodeIfPresent(display, forKey: .display)
        try values.encode(size, forKey: .size)
    }
}

struct SavedSettingsPins: Codable, Equatable, Sendable {
    let pins: [SettingsPin]?

    init(_ pins: [SettingsPin]) {
        self.pins = pins
    }

    init(from decoder: any Decoder) throws {
        guard try !decoder.singleValueContainer().decodeNil() else {
            pins = nil
            return
        }
        var values = try decoder.unkeyedContainer()
        var pins: [SettingsPin] = []
        while !values.isAtEnd {
            let pin = try values.superDecoder()
            if let pin = try? SettingsPin(from: pin) { pins.append(pin) }
        }
        self.pins = pins.isEmpty && values.currentIndex > 0 ? nil : pins
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        if let pins { try value.encode(pins) } else { try value.encodeNil() }
    }
}

@MainActor
@Observable
final class SettingsPins {
    private(set) var pins: [SettingsPin] {
        didSet { state.settingsPins = SavedSettingsPins(pins) }
    }

    private(set) var lastAdded: SettingsPin.ID?
    let undo: SettingsUndo

    @ObservationIgnored private let state: RuntimeStateStore
    @ObservationIgnored private let layout: LayoutType

    init(state: RuntimeStateStore, layout: LayoutType, undo: SettingsUndo) {
        self.state = state
        self.layout = layout
        self.undo = undo
        pins = state.settingsPins?.pins ?? SettingsBlock.first(layout: layout)
    }

    func shown(in settings: SettingsStore) -> [SettingsPin] {
        pins.filter { $0.block.exists(in: settings) }
    }

    func isPinned(_ block: SettingsBlock, on display: OutputId?) -> Bool {
        pins.contains { $0.isSame(block, on: display) }
    }

    func toggle(_ block: SettingsBlock, on display: OutputId?) {
        if let pin = pins.first(where: { $0.isSame(block, on: display) }) { remove(pin.id) }
        else { add(block, on: display) }
    }

    func add(_ block: SettingsBlock, on display: OutputId? = nil) {
        insert(SettingsPin(block, on: display, size: block.bestSize), before: nil)
    }

    func insert(_ pin: SettingsPin, before next: SettingsPin.ID?) {
        guard !isPinned(pin.block, on: pin.display) else { return }
        lastAdded = pin.id
        change("Adding a Pin") { pins in
            pins.insert(pin, before: next)
        }
    }

    func remove(_ id: SettingsPin.ID) {
        change("Removing a Pin") { $0.removeAll { $0.id == id } }
    }

    func move(_ id: SettingsPin.ID, before next: SettingsPin.ID?) {
        guard id != next else { return }
        change("Moving a Pin") { pins in
            guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
            let pin = pins.remove(at: index)
            pins.insert(pin, before: next)
        }
    }

    func resize(_ id: SettingsPin.ID, to size: SettingsPin.Size) {
        change("Resizing a Pin") { pins in
            guard let index = pins.firstIndex(where: { $0.id == id }), pins[index].block.sizes.contains(size)
            else { return }
            pins[index].size = size
        }
    }

    func replace(_ pin: SettingsPin) {
        guard !pins.contains(where: { $0.id != pin.id && $0.isSame(pin.block, on: pin.display) }) else { return }
        change("Changing a Pin") { pins in
            guard let index = pins.firstIndex(where: { $0.id == pin.id }) else { return }
            pins[index] = pin
        }
    }

    func putFirstPinsBack() {
        change("First Pins") { $0 = SettingsBlock.first(layout: layout) }
    }

    func removeAll() {
        change("Removing All Pins") { $0 = [] }
    }

    private func change(_ name: String, _ edit: (inout [SettingsPin]) -> Void) {
        var next = pins
        edit(&next)
        guard next != pins else { return }
        undo.perform(name, capture: capture) { pins = next }
    }

    private func capture() -> SettingsSnapshot {
        .capture({ self.pins }, restore: { self.pins = $0 })
    }
}

extension [SettingsPin] {
    fileprivate mutating func insert(_ pin: SettingsPin, before next: SettingsPin.ID?) {
        let index = next.flatMap { next in firstIndex { $0.id == next } } ?? endIndex
        insert(pin, at: index)
    }
}

extension EnvironmentValues {
    @Entry var settingsPins: SettingsPins?
}

extension OutputId {
    var routeID: String {
        displayUUID ?? "\(displayId.map(String.init) ?? "").\(selectionIdentity.name)"
    }
}

extension MonitorOverrideTarget {
    @MainActor
    static func layoutChoices(monitors: [Monitor], settings: SettingsStore, displays: [OutputId] = []) -> [Self] {
        var seen: Set<ID> = []
        let choices = choices(monitors: monitors, layers: [settings.gaps.monitorOverrides])
            + choices(monitors: monitors, layers: [settings.niri.monitorOverrides])
            + choices(monitors: monitors, layers: [settings.dwindle.monitorOverrides])
            + displays.map { .saved($0, .output($0.selectionIdentity)) }
        return choices.filter { seen.insert($0.id).inserted }
    }
}
