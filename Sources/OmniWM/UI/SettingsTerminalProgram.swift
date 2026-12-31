// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@MainActor
struct SettingsTerminalProgram {
    typealias Path<Value> = ReferenceWritableKeyPath<QuakeTerminalSettings, Value>

    let name: String
    let placement: Path<QuakePlacementOverride?>
    let opacity: Path<Double?>
    let autoHide: Path<Bool?>
    let fields: [SettingsControlKey: SettingsFieldID]

    private static let kitty = Self(
        name: "kitty", placement: \.kitty.placement, opacity: \.kitty.opacity, autoHide: \.kitty.autoHide,
        fields: [
            .quakeOwnPlace: SettingsFieldID.quakeTerminalKittyPlacement,
            .quakePosition: SettingsFieldID.quakeTerminalKittyPlacementPosition,
            .quakeWidth: SettingsFieldID.quakeTerminalKittyPlacementWidthPercent,
            .quakeHeight: SettingsFieldID.quakeTerminalKittyPlacementHeightPercent,
            .quakeOwnOpacity: SettingsFieldID.quakeTerminalKittyOpacity,
            .quakeOpacity: SettingsFieldID.quakeTerminalKittyOpacity,
            .quakeAutoHide: SettingsFieldID.quakeTerminalKittyAutoHide
        ]
    )

    private static let foot = Self(
        name: "foot", placement: \.foot.placement, opacity: \.foot.opacity, autoHide: \.foot.autoHide,
        fields: [
            .quakeOwnPlace: SettingsFieldID.quakeTerminalFootPlacement,
            .quakePosition: SettingsFieldID.quakeTerminalFootPlacementPosition,
            .quakeWidth: SettingsFieldID.quakeTerminalFootPlacementWidthPercent,
            .quakeHeight: SettingsFieldID.quakeTerminalFootPlacementHeightPercent,
            .quakeOwnOpacity: SettingsFieldID.quakeTerminalFootOpacity,
            .quakeOpacity: SettingsFieldID.quakeTerminalFootOpacity,
            .quakeAutoHide: SettingsFieldID.quakeTerminalFootAutoHide
        ]
    )

    static func chosen(in quake: QuakeTerminalSettings) -> Self? {
        switch quake.provider {
        case .kitty: kitty
        case .foot: foot
        default: nil
        }
    }
}

extension SettingsControlContext {
    func resetTerminalPlacement() {
        let field = everywhere(
            read: { settings.quakeTerminalCustomFrame },
            write: { frame in
                if let frame {
                    settings.quakeTerminalUseCustomFrame = true
                    settings.quakeTerminalCustomFrame = frame
                } else {
                    settings.resetQuakeTerminalCustomFrame()
                }
            },
            field: .init()
        )
        withUndoName("Terminal Position").choose(nil, in: field)
    }

    func terminal(_ key: SettingsControlKey, of program: SettingsTerminalProgram) -> SettingsControlValue {
        let quake = settings.quakeTerminal
        let mark = SettingsFieldMark(fields: [program.fields[key]].compactMap(\.self))
        let editsKitty = quake.provider == .kitty
        let apply = { if editsKitty { controller.applyKittyQuakeSettings() } }
        let place = everywhere(quake, program.placement, field: mark, apply: apply)
        let opacity = everywhere(quake, program.opacity, field: mark, apply: apply)
        return switch key {
        case .quakeOwnPlace:
            .toggle(place.map(get: { $0 != nil }, set: { $0 = $1 ? $0 ?? .defaultOverride : nil }))
        case .quakePosition:
            .choices(
                place.map(get: { ($0 ?? .defaultOverride).position }, set: { $0?.position = $1 }),
                QuakeTerminalPosition.allCases
            ) { $0.localizedDisplayName }
        case .quakeWidth:
            .number(
                place.map(get: { ($0 ?? .defaultOverride).widthPercent }, set: { $0?.widthPercent = $1 }),
                .share, isActive: true
            )
        case .quakeHeight:
            .number(
                place.map(get: { ($0 ?? .defaultOverride).heightPercent }, set: { $0?.heightPercent = $1 }),
                .share, isActive: true
            )
        case .quakeOwnOpacity:
            .toggle(opacity.map(
                get: { $0 != nil },
                set: { $0 = $1 ? $0 ?? QuakeOpacityOverride.defaultOverride : nil }
            ))
        case .quakeOpacity:
            .number(
                opacity.map(get: { $0 ?? QuakeOpacityOverride.defaultOverride }, set: { $0 = $1 }).percent(),
                SettingsNumberRange(range: 0 ... 100, step: 5, unit: "%"), isActive: true
            )
        case .quakeAutoHide:
            .choices(everywhere(quake, program.autoHide, field: mark, apply: apply), [nil, true, false]) { hides in
                hides.map { $0 ? "Yes" : "No" } ?? "As in \(program.name)"
            }
        default: .nothing
        }
    }
}

extension SettingsNumberRange {
    static let share = SettingsNumberRange(range: 10 ... 100, step: 5, unit: "%")
}
