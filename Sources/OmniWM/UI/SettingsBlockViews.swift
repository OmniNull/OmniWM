// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsBlockContent: View {
    let scene: SettingsBlockScene

    var body: some View {
        let isUsed = isUsed
        content
            .disabled(!isUsed)
            .opacity(isUsed ? 1 : 0.45)
            .help(isUsed ? "" : "Has no effect with your other settings right now")
            .environment(\.settingsIsCompact, scene.pin.size == .icon || scene.pin.size == .mini)
    }

    private var isUsed: Bool {
        guard case let .control(key) = scene.block else { return true }
        return scene.pin.size == .large || scene.context.isRelevant(key) && scene.context.isActive(key)
    }

    @ViewBuilder private var content: some View {
        switch scene.pin.size {
        case .icon: SettingsIconBlock(scene: scene)
        case .mini: SettingsMiniBlock(scene: scene)
        case .small,
             .wide: block
        case .large: SettingsLargeBlock(scene: scene)
        }
    }

    @ViewBuilder private var block: some View {
        switch scene.block {
        case let .control(key):
            if key == .oneWindow || key == .splitOneWindow {
                SettingsOneWindowBlock(scene: scene, key: key)
            } else if key == .space, let pair = scene.pair {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsBlockHeader(scene: scene)
                    SettingsGapPair(first: pair.first, second: pair.second)
                }
            } else {
                SettingsControlBlock(key: key, scene: scene)
            }
        case .border: SettingsBorderBlock(scene: scene)
        case .movement: SettingsMovementBlock(scene: scene)
        case .focusFollowsMouse: SettingsSwitchBlock(field: scene.context.focusFollowsMouse, scene: scene)
        case .startAtLogin: SettingsLoginBlock(scene: scene)
        case let .shortcut(id): SettingsShortcutBlock(id: id, scene: scene)
        case let .appRule(id): SettingsRuleBlock(id: id, scene: scene)
        }
    }
}

struct SettingsGapPair: View {
    let first: SettingsBlockScene
    let second: SettingsBlockScene

    var body: some View {
        HStack(spacing: 12) {
            SettingsControlBlock(key: .space, scene: first, paired: true)
            Divider()
            SettingsControlBlock(key: .space, scene: second, paired: true)
        }
    }
}

struct SettingsControlBlock: View {
    static let sharedGap = "Splits use the same gap as columns."

    let key: SettingsControlKey
    let scene: SettingsBlockScene
    var paired = false

    var body: some View {
        let context = scene.context
        let value = context.value(of: key)
        switch value {
        case let .toggle(field):
            SettingsSwitchBlock(field: field, scene: scene)
        case let .number(field, range, isActive):
            SettingsNumberBlock(field: field, range: range, scene: scene, paired: paired, isActive: isActive)
        case let .columns(field):
            SettingsPictureBlock(scene: scene, subject: .columns(field.value)) {
                SettingsChipsControl(
                    field: field, context: context,
                    choices: (0 ... 5).map { SettingsChoice(value: $0, label: $0 == 0 ? "Off" : $0.formatted()) },
                    fills: true
                )
                .settingsField(field.mark)
            }
        case let .newColumn(field, column):
            SettingsPictureBlock(
                scene: scene,
                subject: .width(column.resolved.defaultContainerPrimarySpan ?? column.automatic)
            ) {
                SettingsNewColumnMenu(field: field, column: column, scene: scene)
            }
        case let .centering(field):
            VStack(alignment: .leading, spacing: 12) {
                SettingsBlockHeader(scene: scene) { if scene.isWide { SettingsBlockDisplayMenu(scene: scene) } }
                if !scene.isWide { SettingsBlockDisplayMenu(scene: scene) }
                Spacer(minLength: 0)
                if !scene.isWide {
                    Text(field.value.label).font(.system(size: 19, weight: .semibold)).lineLimit(1)
                }
                SettingsPictureChoicesControl(
                    field: field, context: context,
                    choices: CenterFocusedColumn.choices.map { SettingsChoice(value: $0, label: $0.label) },
                    showsLabels: scene.isWide
                ) { SettingsCenteringGlyph(mode: $0, isSelected: $1) }
                    .settingsField(field.mark)
            }
        case let .margins(field, edges):
            SettingsMarginsBlock(margins: field.value, edges: edges, scene: scene)
        case let .overscroll(field, _):
            SettingsSwitchBlock(field: field, scene: scene)
        case let .widths(widths):
            SettingsWidthsBlock(widths: widths, scene: scene)
        case let .choice(field, labels):
            SettingsChoiceBlock(field: field, labels: labels, scene: scene)
        case let .color(value):
            SettingsColorBlock(value: value, scene: scene)
        case .gradient,
             .oneWindow:
            SettingsHintBlock(text: value.summary, scene: scene)
        case let .hint(text):
            SettingsHintBlock(text: text, scene: scene)
        case .nothing:
            SettingsHintBlock(text: Self.sharedGap, scene: scene)
        }
    }
}

struct SettingsBlockHeader<Trailing: View>: View {
    let scene: SettingsBlockScene
    var title: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let isMini = scene.pin.size == .mini
        HStack(spacing: isMini ? 5 : 8) {
            Button(action: scene.open) {
                HStack(spacing: isMini ? 6 : 8) {
                    if case let .appRule(id) = scene.block {
                        SettingsRuleIcon(id: id, scene: scene, size: 22)
                    } else {
                        Image(systemName: scene.block.icon)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(scene.block.tint.color)
                            .frame(width: 22)
                    }
                    let title = Text(title ?? scene.title)
                    if isMini, let display = scene.pin.display {
                        VStack(alignment: .leading, spacing: 0) {
                            title.font(.system(size: 13, weight: .semibold))
                            Text(scene.displays.name(scene.displays.target(display)))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .lineLimit(1).minimumScaleFactor(0.8).truncationMode(.middle)
                    } else if isMini {
                        ViewThatFits(in: .horizontal) {
                            title.font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            title.font(.system(size: 12, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                                .multilineTextAlignment(.leading)
                        }
                    } else {
                        title.font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.72)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .environment(\.isEnabled, true)
            Spacer(minLength: 0)
            if isMini, Trailing.self == EmptyView.self { SettingsCodeMark(mark: scene.mark, compactColor: .link) }
            trailing
            SettingsOpenArrow(scene: scene)
        }
        .frame(minHeight: 24)
    }
}

struct SettingsOpenArrow: View {
    let scene: SettingsBlockScene
    var isOnColor = false
    @Environment(\.settingsIsEditing) private var isEditing
    @State private var isHovered = false

    var body: some View {
        if isEditing {
            SettingsGrip().foregroundStyle(isOnColor ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 24)
        } else {
            arrow
        }
    }

    private var arrow: some View {
        Button(action: scene.open) {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(
                    isOnColor ? AnyShapeStyle(.white) : isHovered ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
                )
                .frame(width: 24, height: 24)
                .background(
                    isOnColor ? AnyShapeStyle(.white.opacity(isHovered ? 0.36 : 0.22))
                        : AnyShapeStyle(.primary.opacity(isHovered ? 0.16 : 0.08)),
                    in: .circle
                )
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .environment(\.isEnabled, true)
        .onHover { isHovered = $0 }
        .help("Open \(scene.block.route(on: scene.pin.display).pageTitle)")
    }
}

extension SettingsBlockHeader where Trailing == EmptyView {
    init(scene: SettingsBlockScene, title: String? = nil) {
        self.init(scene: scene, title: title) { EmptyView() }
    }
}

extension SettingsBlockScene {
    var title: String {
        if case let .control(key) = block, key == .oneWindow || key == .splitOneWindow,
           key.layout != context.settings.workspaces.usualLayout
        {
            return key == .splitOneWindow ? "One window · Splits" : "One window · Columns"
        }
        return block.title(in: context.settings, apps: apps)
    }
}

struct SettingsDisplayChoices: View {
    let scene: SettingsBlockScene

    var body: some View {
        if case let .control(key) = scene.block, !key.needsDisplay {
            Button("All displays") { scene.replace(scene.on(nil).pin) }
            Divider()
        }
        ForEach(scene.displays.choices.filter(\.isIdentified)) { choice in
            Button(scene.displays.name(choice)) { scene.replace(scene.on(choice.output).pin) }
        }
    }
}

struct SettingsBlockDisplayMenu: View {
    let scene: SettingsBlockScene
    var showsName = true

    var body: some View {
        if scene.isForOneDisplay, scene.displays.canDiffer {
            let name = scene.displayName
            Menu { SettingsDisplayChoices(scene: scene) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "display").foregroundStyle(.secondary)
                    if showsName {
                        Text(name)
                            .lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                    }
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(name)
        }
    }
}

private struct SettingsSwitchBlock: View {
    let field: SettingsField<Bool>
    let scene: SettingsBlockScene

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                SettingsBlockEmblem(block: scene.block)
                Spacer()
                SettingsOpenArrow(scene: scene)
            }
            Spacer(minLength: 0)
            Text(scene.title)
                .font(.system(size: 19, weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(2).minimumScaleFactor(0.8)
            HStack {
                if scene.isForOneDisplay, scene.displays.canDiffer { SettingsBlockDisplayMenu(scene: scene) }
                else { Text(field.value ? "On" : "Off").foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                SettingsSwitchControl(title: scene.title, field: field, context: scene.context)
            }
            .settingsField(field.mark)
        }
    }
}

struct SettingsBlockEmblem: View {
    let block: SettingsBlock
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: block.icon)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(block.tint.badge, in: .rect(cornerRadius: size * 0.25))
            .overlay { RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(.white.opacity(0.24)) }
    }
}

private struct SettingsNumberBlock: View {
    let field: SettingsField<Double>
    let range: SettingsNumberRange
    let scene: SettingsBlockScene
    let paired: Bool
    let isActive: Bool
    @State private var draft = SettingsSliderDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !paired {
                SettingsBlockHeader(scene: scene) { if scene.isWide { SettingsBlockDisplayMenu(scene: scene) } }
            }
            Spacer(minLength: 0)
            HStack(alignment: .center) {
                SettingsBigNumber(value: draft.value ?? field.value, unit: range.unit)
                Spacer(minLength: 8)
                SettingsStepper(field: field, range: range, context: scene.context)
            }
            .disabled(!isActive)
            SettingsFieldSlider(
                title: scene.title, field: field, context: scene.context, range: range, draft: $draft
            )
            .tint(scene.block.tint.color)
            .disabled(!isActive)
            Spacer(minLength: 0)
            if paired {
                Label(scene.displayName, systemImage: "display")
                    .lineLimit(1).truncationMode(.middle).help(scene.displayName)
            } else if !scene.isWide {
                SettingsBlockDisplayMenu(scene: scene)
            }
        }
        .settingsField(field.mark)
    }
}

struct SettingsBigNumber: View {
    let value: Double
    let unit: String
    var size: CGFloat = 46

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value, format: SettingsNumberField.format)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.52)
                .monospacedDigit()
            Text(unit).font(.system(size: max(13, size * 0.38), weight: .semibold)).foregroundStyle(.secondary)
                .fixedSize()
        }
        .lineLimit(1)
    }
}

struct SettingsStepper: View {
    let field: SettingsField<Double>
    let range: SettingsNumberRange
    let context: SettingsControlContext

    var body: some View {
        HStack(spacing: 0) {
            button("minus", -range.step).disabled(field.value <= range.range.lowerBound)
            Divider().frame(height: 16)
            button("plus", range.step).disabled(field.value >= range.range.upperBound)
        }
        .frame(height: 30)
        .background(.primary.opacity(0.09), in: .capsule)
        .overlay { Capsule().strokeBorder(.primary.opacity(0.1)) }
    }

    private func button(_ icon: String, _ step: Double) -> some View {
        Button { context.choose(range.range.stepped(field.read() + step, by: range.step), in: field) } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 36, height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }
}

private struct SettingsWidthsBlock: View {
    let widths: SettingsWidths
    let scene: SettingsBlockScene

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ForEach(widths.field.value.indices, id: \.self) { index in
                        SettingsNumberField(
                            title: scene.title, field: widths.percent(index), context: scene.context,
                            range: SettingsNumberRange(range: 5 ... 100, unit: "")
                        )
                    }
                    Text("%").foregroundStyle(.secondary)
                }
                Text(widths.label).font(.title3.weight(.medium)).monospacedDigit()
            }
            .id(widths.field.value.count)
            Spacer(minLength: 0)
            Button("Add or remove…", action: scene.open).buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .settingsField(widths.field.mark)
    }
}

extension SettingsWidths {
    var label: String {
        field.value.map { ($0 * 100).rounded().formatted() }.joined(separator: " · ") + " %"
    }
}

private struct SettingsHintBlock: View {
    let text: String
    let scene: SettingsBlockScene

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene)
            Text(text).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            SettingsBlockDisplayMenu(scene: scene)
        }
    }
}
