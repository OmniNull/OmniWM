// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsMiniBlock: View {
    let scene: SettingsBlockScene

    var body: some View {
        let context = scene.context
        switch scene.block {
        case let .control(key):
            SettingsMiniControl(key: key, scene: scene)
        case .border:
            let field = context.border
            SettingsMiniFrame(scene: scene) {
                SettingsSwitchControl(title: scene.title, field: context.borderOn, context: context)
            } line: {
                SettingsBorderColors(context: context, field: field)
            }
        case .movement:
            SettingsMiniFrame(scene: scene) {
                SettingsSwitchControl(title: scene.title, field: context.animations, context: context)
                    .disabled(context.controller.motionPolicy.systemReducesMotion)
            } line: {
                SettingsFeelMenu(context: context)
            }
        case .focusFollowsMouse:
            SettingsMiniSwitch(field: context.focusFollowsMouse, scene: scene)
        case .startAtLogin:
            SettingsLoginBlock(scene: scene)
        case let .shortcut(id):
            SettingsShortcutBlock(id: id, scene: scene)
        case let .appRule(id):
            SettingsRuleBlock(id: id, scene: scene)
        }
    }
}

struct SettingsMiniFrame<Accessory: View, Line: View>: View {
    let scene: SettingsBlockScene
    var title: String?
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let line: Line

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsBlockHeader(scene: scene, title: title) { accessory }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                line
                if Accessory.self != EmptyView.self { SettingsCodeMark(mark: scene.mark, compactColor: .link) }
            }
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        }
    }
}

struct SettingsMiniSwitch: View {
    let field: SettingsField<Bool>
    let scene: SettingsBlockScene

    var body: some View {
        SettingsMiniFrame(scene: scene) { EmptyView() } line: {
            Text(field.value ? "On" : "Off").foregroundStyle(.secondary)
            SettingsScopeButton(scene: scene)
            Spacer(minLength: 0)
            SettingsSwitchControl(title: scene.title, field: field, context: scene.context)
        }
    }
}

private struct SettingsFeelMenu: View {
    let context: SettingsControlContext

    var body: some View {
        let field = context.feel
        Menu {
            ForEach(MotionFeel.allCases, id: \.self) { feel in
                Button(feel.rawValue.capitalized) { context.choose(feel, in: field) }
            }
        } label: {
            SettingsMenuLabel(text: field.value.rawValue.capitalized, fills: true)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(!context.controller.motionPolicy.animationsEnabled)
    }
}

struct SettingsScopeButton: View {
    let scene: SettingsBlockScene

    var body: some View {
        if scene.isForOneDisplay, scene.displays.canDiffer {
            SettingsBlockDisplayMenu(scene: scene, showsName: false)
        }
    }
}

private struct SettingsMiniControl: View {
    let key: SettingsControlKey
    let scene: SettingsBlockScene

    var body: some View {
        let context = scene.context
        switch context.value(of: key) {
        case let .toggle(field),
             let .overscroll(field, _):
            SettingsMiniSwitch(field: field, scene: scene)
        case let .number(field, range, isActive):
            frame { number(field, range, isActive: isActive) }
        case let .margins(field, edges):
            frame {
                if field.value.isEven {
                    number(field.map(\.all), SettingsMarginsContent.range, isActive: true)
                } else {
                    Text(edges.map { $0.field.value.formatted() }.joined(separator: " · ") + " px").monospacedDigit()
                    SettingsScopeButton(scene: scene)
                }
            }
        case let .oneWindow(field, modes):
            frame {
                SettingsOneWindowMenu(field: field, modes: modes, scene: scene, fills: true)
                SettingsScopeButton(scene: scene)
            }
        case let .columns(field):
            SettingsMiniFrame(scene: scene) { SettingsScopeButton(scene: scene) } line: {
                SettingsChipsControl(
                    field: field, context: context,
                    choices: (0 ... 5).map { SettingsChoice(value: $0, label: $0 == 0 ? "Off" : $0.formatted()) },
                    fills: true
                )
            }
        case let .newColumn(field, column):
            frame {
                SettingsNewColumnMenu(field: field, column: column, scene: scene)
                SettingsScopeButton(scene: scene)
            }
        case let .centering(field):
            frame {
                SettingsMenuControl(field: field, context: context, choices: CenterFocusedColumn.choices.map {
                    SettingsChoice(value: $0, label: $0.label)
                })
                SettingsScopeButton(scene: scene)
            }
        case let .choice(field, labels):
            frame {
                SettingsBlockChoice(field: field, labels: labels, context: context)
                SettingsScopeButton(scene: scene)
            }
        case let .color(value):
            frame { SettingsColorChoice(value: value, scene: scene) }
        case let .widths(widths):
            frame { Text(widths.label).monospacedDigit() }
        case .gradient,
             .hint: note(context.value(of: key).summary)
        case .nothing: note(SettingsControlBlock.sharedGap)
        }
    }

    private func note(_ text: String) -> some View {
        frame {
            Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            SettingsScopeButton(scene: scene)
        }
    }

    @ViewBuilder private func number(
        _ field: SettingsField<Double>, _ range: SettingsNumberRange, isActive: Bool
    ) -> some View {
        SettingsBigNumber(value: field.value, unit: range.unit, size: 26).disabled(!isActive)
        SettingsScopeButton(scene: scene)
        Spacer(minLength: 0)
        SettingsStepper(field: field, range: range, context: scene.context).disabled(!isActive)
    }

    private func frame(@ViewBuilder line: () -> some View) -> some View {
        SettingsMiniFrame(scene: scene) { EmptyView() } line: { line() }
    }
}

struct SettingsMenuControl<Value: Hashable>: View {
    let field: SettingsField<Value>
    let context: SettingsControlContext
    let choices: [SettingsChoice<Value>]

    var body: some View {
        Menu {
            ForEach(choices, id: \.value) { choice in
                Button(choice.label) { context.choose(choice.value, in: field) }
            }
        } label: {
            SettingsMenuLabel(text: choices.first { $0.value == field.value }?.label ?? "Choose", fills: true)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

extension SettingsBlockScene {
    var mark: SettingsFieldMark? {
        switch block {
        case let .control(key): context.value(of: key).mark
        case .border: pin.size == .icon ? context.borderOn.mark : context.border.mark
        case .movement:
            pin.size == .icon ? context.animations.mark
                : SettingsFieldMark(fields: context.animations.mark.fields + context.feel.mark.fields)
        case .focusFollowsMouse: context.focusFollowsMouse.mark
        case let .shortcut(id): SettingsFieldMark(.hotkeys, row: id, leaf: "binding")
        case let .appRule(id): context.layoutOfRule(id).mark
        case .startAtLogin: nil
        }
    }
}

extension SettingsControlValue {
    fileprivate var mark: SettingsFieldMark? {
        switch self {
        case let .toggle(field),
             let .overscroll(field, _): field.mark
        case let .number(field, _, _): field.mark
        case let .oneWindow(field, _): field.mark
        case let .columns(field),
             let .choice(field, _): field.mark
        case let .newColumn(field, _): field.mark
        case let .centering(field): field.mark
        case let .margins(field, _): field.mark
        case let .widths(widths): widths.field.mark
        case let .color(value): value.field.mark
        case let .gradient(start, end): SettingsFieldMark(fields: start.field.mark.fields + end.field.mark.fields)
        case .hint,
             .nothing: nil
        }
    }
}
