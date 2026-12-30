// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Observation

@MainActor
@Observable
final class BarEditor {
    enum Page: Equatable {
        case widgets
        case widget(String)
        case styles
    }

    struct Lift: Equatable {
        let name: String
        let size: CGSize
        let isNew: Bool
        var place: BarPlace?
    }

    private struct Layout: Equatable {
        let order: BarOrder
        let priority: [String]
    }

    private struct Options: Equatable {
        let values: [String: ShellComponentValue]
        let cities: [BarCity]
    }

    static let itemWidget = "status-item"

    let desktop: ShellDesktopEditor
    let undo = SettingsUndo()
    private(set) var monitor: Monitor.ID?
    private(set) var anchor: CGPoint?
    private(set) var page = Page.widgets
    private(set) var trial: String?
    var place: BarPlace?
    var lift: Lift?
    var contentHeight: CGFloat = 0

    @ObservationIgnored let confirmation = SettingsFormulaConfirmation()
    @ObservationIgnored var onSessionChange: () -> Void = {}
    @ObservationIgnored var onInsert: (String, NSImage) -> Void = { _, _ in }
    @ObservationIgnored var liftOut: (String, NSImage, CGSize, CGPoint) -> Void = { _, _, _, _ in }
    @ObservationIgnored private var openSaves = 0
    @ObservationIgnored private var newItems: [String: DiscoveredStatusItem] = [:]
    private var draft: BarOrder?
    private var chosen: String?
    private var pendingRedo: (change: BarChange, revision: UInt64)?
    private var applyingBar = false

    init(desktop: ShellDesktopEditor) {
        self.desktop = desktop
        undo.isWaiting = { [weak self] in self?.isSwitching == true }
    }

    private var saves: ShellSaves {
        desktop.saves
    }

    var isEditing: Bool {
        monitor != nil
    }

    var style: String {
        chosen ?? desktop.activeStyle
    }

    var isSwitching: Bool {
        chosen != nil || applyingBar
    }

    var order: BarOrder {
        draft ?? BarOrder(desktop.configuration.config)
    }

    var isSavingOrder: Bool {
        draft != nil
    }

    var arranged: BarOrder {
        guard let lift else { return order }
        var arranged = order
        arranged.remove(lift.name)
        return arranged
    }

    var placeTitle: String {
        let place = place ?? BarPlace(lane: .trailing, index: 0)
        let names = order[place.lane]
        if names.indices.contains(place.index) { return "Before \(desktop.displayTitle(for: names[place.index]))" }
        return names.last.map { "After \(desktop.displayTitle(for: $0))" } ?? side(place.lane)
    }

    func title(of widget: String) -> String {
        newItems[widget]?.title(numbered: true) ?? desktop.displayTitle(for: widget)
    }

    func icon(of widget: String) -> String {
        Self.icons[ShellSlotID.base(widget)] ?? desktop.snapshot?.descriptors[widget]?.icon ?? "puzzlepiece.extension"
    }

    private static let icons = [
        "active-window": "macwindow", "app-menu": "filemenu.and.selection", "apple-menu": "apple.logo",
        "battery": "battery.75percent", "battery-details": "battery.100percent.bolt", "bluetooth": "headphones",
        "calendar": "calendar", "clock": "clock", "control-center": "switch.2", "input-source": "keyboard",
        "launcher": "magnifyingglass", "media": "play.circle", "notifications": "bell.badge",
        "omniwm": "rectangle.3.group", "privacy": "hand.raised", "scratchpads": "tray",
        "stats": "gauge.with.dots.needle.50percent", "system-stats": "gauge.with.dots.needle.50percent",
        "status-item": "menubar.arrow.up.rectangle", "volume": "speaker.wave.2", "weather": "cloud.sun",
        "wifi": "wifi", "wifi-networks": "wifi", "workspaces": "rectangle.split.3x1", "world-clock": "globe"
    ]

    func side(_ lane: ShellLane) -> String {
        ShellBarLayout.side(lane, vertical: ShellBarLayout.vertical(desktop.barSettings, on: desktop.monitors))
    }

    func begin(
        on monitor: Monitor.ID, page: Page = .widgets, place: BarPlace? = nil, at anchor: CGPoint? = nil
    ) {
        self.monitor = monitor
        self.anchor = anchor
        self.place = place
        lift = nil
        desktop.refreshMonitors()
        show(page)
        onSessionChange()
    }

    func end() {
        guard isEditing else { return }
        monitor = nil
        anchor = nil
        lift = nil
        place = nil
        trial = nil
        confirmation.discard()
        onSessionChange()
    }

    func show(_ page: Page) {
        self.page = page
        if page != .styles, trial != nil { preview(nil) }
        Task { await desktop.follow() }
    }

    func back() {
        if lift != nil { lift = nil }
        else if trial != nil { preview(nil) }
        else if page != .widgets { show(.widgets) }
        else { end() }
    }

    func preview(_ style: String?) {
        trial = style == self.style ? nil : style
        onSessionChange()
    }

    func use(_ style: String) {
        let step = ShellSaves.Step()
        let capture: () -> SettingsSnapshot = { [weak self] in
            .capture({ self?.style }, restore: {
                if let style = $0 { self?.save(style: style, step: step, restoring: true) }
            })
        }
        undo.perform("Use \(desktop.configuration.styleTitle(style))", capture: capture) {
            save(style: style, step: step)
        }
        preview(nil)
    }

    func restoreStyleWidgets() {
        let profile = desktop.selectedStyle
        desktop.change("Put Widgets Back", undo: undo, state: { [weak self] in
            self.map { Layout(order: $0.order, priority: $0.desktop.priorityOrder) }
        }, { [desktop] in try await desktop.configuration.resetBarLayout(profile: profile) })
    }

    func resetOptions(of widget: String) {
        let profile = desktop.selectedStyle
        let hasCities = ShellSlotID.base(widget) == "world-clock"
        desktop.change("Reset \(desktop.displayTitle(for: widget))", undo: undo, state: { [desktop] in
            Options(values: desktop.values(for: widget), cities: hasCities ? desktop.cities : [])
        }, { [desktop] in try await desktop.configuration.resetWidgetOptions(widget: widget, profile: profile) })
    }

    func add(_ name: String, at place: BarPlace) {
        let title = title(of: name)
        let slot = newItems.removeValue(forKey: name).map { ShellBarSlot(name: name, options: $0.slotOptions) }
        edit("Add \(title)", slot: slot) { $0.put(name, at: place) }
    }

    func add(_ name: String, picture: NSImage? = nil) {
        let place = place ?? BarPlace(lane: .trailing, index: 0)
        add(name, at: place)
        if let picture { onInsert(name, picture) }
        self.place = BarPlace(lane: place.lane, index: place.index + 1)
    }

    func slot(for item: DiscoveredStatusItem) -> String {
        let slot = ShellSlotID.make(
            base: Self.itemWidget,
            hint: item.key.ordinal > 0 ? "\(item.appName)-\(item.key.ordinal + 1)" : item.appName,
            existing: Set(ShellLane.allCases.flatMap { order[$0] })
        )
        newItems = [slot: item]
        return slot
    }

    func move(_ name: String, to place: BarPlace) {
        edit("Move \(desktop.displayTitle(for: name))") { $0.put(name, at: place) }
    }

    func remove(_ name: String) {
        edit("Remove \(desktop.displayTitle(for: name))") { $0.remove(name) }
        if page == .widget(name) { page = .widgets }
    }

    func perform<Value: Equatable>(
        _ name: String, read: @escaping () -> Value, write: @escaping (Value) -> Void, to value: Value
    ) {
        guard value != read() else { return }
        undo.perform(name, capture: { [desktop] in desktop.recorded(read) }, { write(value) })
    }

    func context(named name: String) -> SettingsControlContext {
        SettingsControlContext(
            settings: desktop.settings, controller: desktop.controller, undo: undo, undoName: name
        )
    }

    private func edit(_ name: String, slot: ShellBarSlot? = nil, _ change: (inout BarOrder) -> Void) {
        var next = order
        change(&next)
        guard next != order else { return }
        let step = ShellSaves.Step()
        let capture: () -> SettingsSnapshot = { [self] in
            desktop.capture({ [weak self] in self?.order }, restore: { [weak self] in
                if let order = $0 { self?.save(order, step: step, restoring: true) }
            })
        }
        undo.perform(name, capture: capture) { save(next, step: step, slot: slot) }
    }

    private func save(style: String, step: ShellSaves.Step, restoring: Bool = false) {
        chosen = style
        let save = { @MainActor [self] in
            await desktop.attempt { try await saves.select(style, step: step, restoring: restoring) }
            await desktop.follow()
            if chosen == style { chosen = nil }
        }
        if restoring { undo.restore(save, in: saves) }
        else { saves.run(save) }
    }

    private func save(
        _ next: BarOrder, step: ShellSaves.Step, restoring: Bool = false, slot: ShellBarSlot? = nil
    ) {
        let profile = desktop.selectedStyle
        let before = order
        let confirm: ShellIslandConfigWriter.Confirmation = { [confirmation] in try await confirmation.confirm($0) }
        draft = next
        openSaves += 1
        saves.run { [self] in
            await desktop.attempt {
                if restoring {
                    try await saves.takeBack(step)
                    return await desktop.reload()
                }
                try await saves.write(step) {
                    try await desktop.configuration.editBar(profile: profile, slot: slot, confirm: confirm) { layout in
                        if BarOrder(layout) == before { next.write(to: &layout) }
                    }
                }
            }
            openSaves -= 1
            if openSaves == 0 { draft = nil }
        }
    }
}

extension BarEditor {
    private struct BarChange {
        let profile: String
        let widgets: [String]
        let name: String
    }

    private struct BarState: Equatable {
        let profile: String
        let order: BarOrder
    }

    func use(_ style: String?, adding widgets: [String], named name: String) async -> Bool {
        await saves.runCancellable { [self] in
            _ = await desktop.writes.drain()
            let change = BarChange(profile: style ?? desktop.activeStyle, widgets: widgets, name: name)
            return await apply(change)
        }
    }

    var canRedo: Bool {
        pendingRedo?.revision == desktop.configuration.revision && !isSwitching && !isSavingOrder
    }

    func redo() async -> Bool {
        guard let pendingRedo, canRedo else { return false }
        return await saves.runCancellable { [self] in
            _ = await desktop.writes.drain()
            guard canRedo, self.pendingRedo?.revision == pendingRedo.revision else { return false }
            return await apply(pendingRedo.change)
        }
    }

    private func apply(_ change: BarChange) async -> Bool {
        applyingBar = true
        defer { applyingBar = false }
        desktop.problem = nil
        let step = ShellSaves.Step()
        let before = SettingsSnapshot.capture({ [configuration = desktop.configuration] in
            BarState(profile: configuration.config.profile, order: BarOrder(configuration.config))
        }, restoring: { [weak self] undo in
            self?.restore(change, step: step, undo: undo)
        })
        do {
            try await saves.applyBar(change.profile, adding: change.widgets, step: step)
            if !step.changes.isEmpty {
                pendingRedo = nil
                undo.record(change.name, before: before)
            }
            await desktop.follow()
            return true
        } catch {
            await desktop.follow()
            if !(error is CancellationError) { desktop.problem = error.localizedDescription }
            return false
        }
    }

    private func restore(_ change: BarChange, step: ShellSaves.Step, undo: SettingsUndo) {
        undo.restore({ [self] in
            _ = await desktop.writes.drain()
            await desktop.attempt {
                try await saves.takeBack(step)
                pendingRedo = (change, desktop.configuration.revision)
            }
            await desktop.follow()
        }, in: saves)
    }
}

extension BarEditor {
    struct Removal {
        let name: String
        let takeOff: @MainActor () async throws -> Void
        let take: @MainActor () async throws -> @MainActor () async throws -> Void
        let isThere: @MainActor () -> Bool
    }

    private struct RemovalState: Equatable {
        let bar: BarState
        let isThere: Bool
    }

    private final class Kept {
        let before: RemovalState
        var putBack: (@MainActor () async throws -> Void)?

        init(before: RemovalState) {
            self.before = before
        }
    }

    func remove(_ removal: Removal) async -> Bool {
        await saves.runCancellable { [self] in
            _ = await desktop.writes.drain()
            applyingBar = true
            defer { applyingBar = false }
            desktop.problem = nil
            let step = ShellSaves.Step(), kept = Kept(before: state(of: removal))
            let before = snapshot(of: removal, kept: kept, step: step)
            do {
                try await saves.write(step) {
                    try await removal.takeOff()
                    kept.putBack = try await removal.take()
                }
                undo.record(removal.name, before: before)
                await desktop.follow()
                return true
            } catch {
                var problem = error is CancellationError ? nil : error.localizedDescription
                do { try await saves.takeBack(step) } catch { problem = error.localizedDescription }
                await desktop.follow()
                desktop.problem = problem
                return false
            }
        }
    }

    private func state(of removal: Removal) -> RemovalState {
        let config = desktop.configuration.config
        return RemovalState(
            bar: BarState(profile: config.profile, order: BarOrder(config)), isThere: removal.isThere()
        )
    }

    private func snapshot(of removal: Removal, kept: Kept, step: ShellSaves.Step) -> SettingsSnapshot {
        .capture({ [weak self] in self?.state(of: removal) ?? kept.before }, initial: kept.before, restoring: {
            [weak self] undo in self?.putBack(removal, kept: kept, step: step, undo: undo)
        })
    }

    private func putBack(_ removal: Removal, kept: Kept, step: ShellSaves.Step, undo: SettingsUndo) {
        undo.restore({ [self] in
            _ = await desktop.writes.drain()
            await desktop.attempt {
                guard let putBack = kept.putBack else { return }
                try await putBack()
                kept.putBack = nil
                do { try await saves.takeBack(step) } catch {
                    kept.putBack = try await removal.take()
                    throw error
                }
            }
            if kept.putBack != nil {
                undo.record(removal.name, before: snapshot(of: removal, kept: kept, step: step))
            }
            await desktop.follow()
        }, in: saves)
    }
}

extension DiscoveredStatusItem {
    fileprivate var slotOptions: [String: ShellComponentValue] {
        var options: [String: ShellComponentValue] = [
            "bundleID": .string(key.bundleID), "ordinal": .number(Double(key.ordinal)), "display": .string("themed")
        ]
        if !identifier.isEmpty { options["identifier"] = .string(identifier) }
        return options
    }

    func title(numbered: Bool) -> String {
        numbered && key.ordinal > 0 ? "\(appName) #\(key.ordinal + 1)" : appName
    }
}
