// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension SettingsControlValue {
    var isOwn: Bool {
        switch self {
        case let .toggle(field): field.isOwn
        case let .number(field, _, _): field.isOwn
        case let .oneWindow(field, _): field.isOwn
        case let .columns(field): field.isOwn
        case let .newColumn(field, _): field.isOwn
        case let .centering(field): field.isOwn
        case let .margins(field, _): field.isOwn
        case let .overscroll(field, strip): field.isOwn || strip.isOwn
        case .widths,
             .choice,
             .color,
             .gradient,
             .hint,
             .nothing: false
        }
    }

    var summary: String {
        switch self {
        case let .toggle(field),
             let .overscroll(field, _): field.value ? "On" : "Off"
        case let .number(field, range, _): field.value.formatted(SettingsNumberField.format) + " " + range.unit
        case let .oneWindow(field, _): field.value.shortLabel
        case let .columns(field): field.value == 0 ? "Off" : field.value.formatted()
        case let .newColumn(field, column): column.shortLabel(field.value)
        case let .centering(field): field.value.label
        case let .margins(field, edges):
            field.value.isEven
                ? "\(field.value.all.formatted()) px"
                : edges.map { $0.field.value.formatted() }.joined(separator: " · ") + " px"
        case let .widths(widths): widths.label
        case let .choice(field, labels): labels.indices.contains(field.value) ? labels[field.value] : "–"
        case let .color(value): value.field.value == nil ? value.source ?? "" : "Its own color"
        case .gradient: "Two colors"
        case let .hint(text): text
        case .nothing: ""
        }
    }
}

extension SettingsControlContext {
    func exceptions(to key: SettingsControlKey) -> [MonitorOverrideTarget] {
        guard target == nil, !key.isShared else { return [] }
        return controller.workspaceManager.monitors.map(MonitorOverrideTarget.connected).filter { target in
            (key.info.section == .styles || rows(of: target) != SettingsDisplayRows())
                && targeting(target).control(key).value(of: key).isOwn
        }
    }
}

struct SettingsMargins: Equatable {
    var left: Double
    var right: Double
    var top: Double
    var bottom: Double

    var isEven: Bool {
        left == right && left == top && left == bottom
    }

    var all: Double {
        get { left }
        set { self = Self(left: newValue, right: newValue, top: newValue, bottom: newValue) }
    }
}

struct SettingsVisibleColumns: Equatable {
    var count: Int
    var fits: Bool

    var shown: Int {
        get { fits ? count : 0 }
        set {
            fits = newValue > 0
            if newValue > 0 { count = newValue }
        }
    }
}

extension SettingsVisibleColumns {
    init(_ niri: ResolvedNiriSettings) {
        self.init(count: niri.visibleContainerCount, fits: niri.fitsVisibleContainerCount)
    }
}

@MainActor
struct SettingsNewColumn {
    enum Mode: Hashable, CaseIterable {
        case auto
        case app
        case custom

        var label: String {
            switch self {
            case .auto: "Auto"
            case .app: "App’s own"
            case .custom: "Fixed"
            }
        }
    }

    let resolved: ResolvedNiriSettings
    let automatic: Double

    init(context: SettingsControlContext) {
        let niri = context.settings.niri
        resolved = niri.resolved(override: context.target?.settings(in: niri.monitorOverrides))
        automatic = niri.automaticShare(resolved)
    }

    func mode(_ field: SettingsField<NiriContainerPrimarySpanOverride>) -> SettingsField<Mode> {
        field.map(
            get: { span in
                switch span {
                case .auto: .auto
                case .app: .app
                case .custom: .custom
                }
            },
            set: { span, mode in
                switch mode {
                case .auto: span = .auto
                case .app: span = .app
                case .custom: span = .custom(resolved.defaultContainerPrimarySpan ?? automatic)
                }
            }
        )
    }

    func caption(_ span: NiriContainerPrimarySpanOverride) -> String? {
        let percent = Int((automatic * 100).rounded())
        return switch span {
        case .auto where resolved.fitsVisibleContainerCount: "An equal share of the screen, \(percent) % now."
        case .auto: "The first of the widths you switch through, \(percent) % now."
        case .app: "A rule for an app still decides for its windows."
        case .custom: nil
        }
    }
}

@MainActor
struct SettingsWidths {
    static let fewest = 2

    let context: SettingsControlContext
    let field: SettingsField<[Double]>

    init(context: SettingsControlContext) {
        self.context = context
        let niri = context.settings.niri
        field = context.everywhere(
            niri, \.containerPrimarySpanPresets, field: .init(.niriContainerPrimarySpanPresets)
        ) { context.controller.updateNiriConfig(containerPrimarySpanPresets: niri.containerPrimarySpanPresets) }
    }

    func percent(_ index: Int) -> SettingsField<Double> {
        SettingsField(
            read: { index < field.read().count ? (field.read()[index] * 100).rounded() : 0 },
            isCurrent: field.isCurrent, mark: field.mark,
            write: { percent in write(keeping: field.value.indices.map(Optional.some)) { $0[index] = percent / 100 } },
            capture: field.capture
        )
    }

    func add() {
        context.change(field) { write(keeping: field.value.indices.map(Optional.some) + [nil]) { $0.append(0.5) } }
    }

    func remove(_ index: Int) {
        let kept = field.value.indices.filter { $0 != index }
        context.change(field) { write(keeping: kept.map(Optional.some)) { $0.remove(at: index) } }
    }

    func reset() {
        context.choose(NiriSettings.defaultContainerPrimarySpanPresets, in: field)
    }

    private func write(keeping rows: [Int?], _ change: (inout [Double]) -> Void) {
        var widths = field.read()
        change(&widths)
        context.settings.editList(at: ["niri", "containerPrimarySpanPresets"], keeping: rows) { field.write(widths) }
    }
}

extension GapSettings {
    var outerMargins: SettingsMargins {
        get {
            SettingsMargins(left: outerGapLeft, right: outerGapRight, top: outerGapTop, bottom: outerGapBottom)
        }
        set {
            outerGapLeft = newValue.left
            outerGapRight = newValue.right
            outerGapTop = newValue.top
            outerGapBottom = newValue.bottom
        }
    }
}

extension MonitorGapSettings {
    func outerMargins(or shared: SettingsMargins) -> SettingsMargins? {
        guard outerGapLeft != nil || outerGapRight != nil || outerGapTop != nil || outerGapBottom != nil
        else { return nil }
        return SettingsMargins(
            left: outerGapLeft ?? shared.left, right: outerGapRight ?? shared.right,
            top: outerGapTop ?? shared.top, bottom: outerGapBottom ?? shared.bottom
        )
    }

    mutating func setOuterMargins(_ margins: SettingsMargins?, shared: SettingsMargins) {
        func own(_ current: Double?, _ next: Double?, _ shared: Double) -> Double? {
            current == nil && next == shared ? nil : next
        }
        outerGapLeft = own(outerGapLeft, margins?.left, shared.left)
        outerGapRight = own(outerGapRight, margins?.right, shared.right)
        outerGapTop = own(outerGapTop, margins?.top, shared.top)
        outerGapBottom = own(outerGapBottom, margins?.bottom, shared.bottom)
    }
}

extension NiriSettings {
    func automaticShare(_ resolved: ResolvedNiriSettings) -> Double {
        let share = 1 / Double(max(1, resolved.visibleContainerCount))
        return resolved.fitsVisibleContainerCount ? share : containerPrimarySpanPresets.first ?? share
    }

    var visibleColumns: SettingsVisibleColumns {
        get { SettingsVisibleColumns(count: visibleContainerCount, fits: fitToVisibleContainerCount) }
        set {
            fitToVisibleContainerCount = newValue.fits
            visibleContainerCount = newValue.count
        }
    }

    var newColumnSpan: NiriContainerPrimarySpanOverride {
        get {
            if let defaultContainerPrimarySpan { return .custom(defaultContainerPrimarySpan) }
            return opensNewWindowsAtAppWidth ? .app : .auto
        }
        set {
            opensNewWindowsAtAppWidth = newValue == .app
            defaultContainerPrimarySpan = newValue.customSpan
        }
    }
}

extension NiriContainerPrimarySpanOverride {
    var percent: Double {
        get { ((customSpan ?? 0) * 100).rounded() }
        set { self = .custom(newValue / 100) }
    }
}

extension SingleWindowFit.Mode {
    var label: String {
        switch self {
        case .fill: "Fills the screen"
        case .widthPercent: "Takes a part"
        case .custom: "Keeps a size"
        case .containerPrimarySpan: "Stays a column"
        }
    }
}

extension CenterFocusedColumn {
    static let choices: [Self] = [.never, .onOverflow, .always]

    var label: String {
        switch self {
        case .never: "Stays put"
        case .onOverflow: "Centers if needed"
        case .always: "Always centered"
        }
    }
}
