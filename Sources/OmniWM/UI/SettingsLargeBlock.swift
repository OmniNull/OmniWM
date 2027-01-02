// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsLargeBlock: View {
    private static let smallestPicture: CGFloat = 84
    private static let topHeight = 2 * SettingsPinnedView.rowHeight + SettingsGrid.spacing - 2 * SettingsPanel.padding
    private static let pairHeight: CGFloat = 108

    let scene: SettingsBlockScene
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        switch scene.block {
        case let .shortcut(id):
            top(SettingsShortcutBlock(id: id, scene: scene)) { SettingsShortcutFamily(id: id, scene: scene) }
        case let .appRule(id):
            top(SettingsRuleBlock(id: id, scene: scene)) {
                if let rule = scene.context.settings.appRules.first(where: { $0.id == id }) {
                    Text(AppRuleRowSummary(rule).help).foregroundStyle(.secondary)
                }
            }
        case .startAtLogin:
            top(SettingsLoginBlock(scene: scene)) { rows(scene.block.related) }
        case .border,
             .movement,
             .focusFollowsMouse,
             .control:
            if let picture = scene.block.picture {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsBlockHeader(scene: scene) { SettingsLargeAccessory(scene: scene) }
                    SettingsFittingScroll {
                        SettingsLargePicture(picture: picture, scene: scene)
                            .frame(maxWidth: .infinity, minHeight: Self.smallestPicture, maxHeight: .infinity)
                        if let pair = scene.gapPair {
                            SettingsGapPair(first: pair.first, second: pair.second).frame(height: Self.pairHeight)
                            rows(scene.block.related)
                        } else {
                            rows(own + scene.block.related)
                        }
                    }
                }
                .settingsField(mark)
            } else if case let .control(key) = scene.block {
                top(SettingsControlBlock(key: key, scene: scene)) { rows(scene.block.related) }
            }
        }
    }

    private var own: [SettingsControlKey] {
        switch scene.block.picture {
        case .oneWindow,
             .margins: []
        default: if case let .control(key) = scene.block { [key] } else { [] }
        }
    }

    private func top(_ content: some View, @ViewBuilder more: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content.frame(height: Self.topHeight)
            Divider()
            SettingsFittingScroll(content: more)
        }
    }

    private func rows(_ keys: [SettingsControlKey]) -> some View {
        ForEach(keys.filter(scene.context.isRelevant), id: \.self) { key in
            SettingsControlView(key: key, context: context(for: key))
        }
        .environment(\.settingsIsBrief, true)
        .environment(\.settingsSelectedDisplay, Binding(get: { scene.context.target?.id }, set: choose))
    }

    private var mark: SettingsFieldMark? {
        switch scene.block {
        case .border: scene.context.border.mark
        case .movement: scene.context.animations.mark
        case .focusFollowsMouse: scene.context.focusFollowsMouse.mark
        case .control,
             .shortcut,
             .appRule,
             .startAtLogin: nil
        }
    }

    private func choose(_ display: MonitorOverrideTarget.ID?) {
        let target = scene.displays.choices.first { $0.id == display }
        scene.replace(scene.on(target?.output).pin)
    }

    private func context(for key: SettingsControlKey) -> SettingsControlContext {
        guard colorScheme == .dark else { return scene.context }
        let dark = scene.context.settings.borders.darkColors
        let hasOwn = switch key {
        case .borderColor: dark.border != nil
        case .borderGradient: dark.gradient?.start != nil || dark.gradient?.end != nil
        case .floatingColor: dark.floating != nil
        case .inactiveBorderColor: dark.inactive != nil
        case .glowColor: dark.glow != nil
        default: false
        }
        return scene.context.coloring(dark: hasOwn)
    }
}

extension SettingsBlockScene {
    fileprivate var gapPair: (first: Self, second: Self)? {
        block == .control(.space) ? pair : nil
    }
}

private struct SettingsFittingScroll<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 9) { content }
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollIndicators(.never)
            .scrollDisabled(height <= geometry.size.height)
        }
    }
}

private struct SettingsLargeAccessory: View {
    let scene: SettingsBlockScene

    var body: some View {
        switch scene.block {
        case .border:
            let context = scene.context
            SettingsSwitchControl(title: scene.title, field: context.borderOn, context: context)
        case .movement:
            let context = scene.context
            SettingsSwitchControl(title: scene.title, field: context.animations, context: context)
                .disabled(context.controller.motionPolicy.systemReducesMotion)
        case .focusFollowsMouse:
            SettingsSwitchControl(title: scene.title, field: scene.context.focusFollowsMouse, context: scene.context)
        case .control(.oneWindow),
             .control(.splitOneWindow): SettingsLayoutMenu(scene: scene)
        case .control: if scene.gapPair == nil { SettingsBlockDisplayMenu(scene: scene) }
        case .shortcut,
             .appRule,
             .startAtLogin: EmptyView()
        }
    }
}

private struct SettingsShortcutFamily: View {
    private static let shown = 6

    let id: String
    let scene: SettingsBlockScene
    @Environment(SettingsNavigationModel.self) private var navigation: SettingsNavigationModel?

    var body: some View {
        ForEach(family) { binding in
            Button {
                navigation?.request(SettingsRoute(section: .hotkeys, itemID: binding.id))
            } label: {
                HStack {
                    Text(binding.command.displayName).lineLimit(1)
                    Spacer(minLength: 12)
                    if binding.binding.isUnassigned { Text("None").foregroundStyle(.secondary) }
                    else { SettingsKeyRow(trigger: binding.binding, size: 24) }
                }
                .frame(minHeight: 26)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private var family: [HotkeyBinding] {
        let bindings = scene.context.settings.hotkeyBindings
        guard let index = bindings.firstIndex(where: { $0.id == id }) else { return [] }
        let name = id.prefix { $0 != "." }
        let others = bindings.indices.filter { $0 != index }
        let named = others.filter { bindings[$0].id.prefix { $0 != "." } == name }
        let related = named.isEmpty ? others.filter { bindings[$0].category == bindings[index].category } : named
        return related.sorted { abs($0 - index) < abs($1 - index) }.prefix(Self.shown).sorted().map { bindings[$0] }
    }
}

extension SettingsBlock {
    enum Picture {
        case displays, oneWindow, margins, look, pad, pointer, bar
        case trackpad(GestureAssignmentAction)
        case tool(SettingsTool)
    }

    @MainActor var picture: Picture? {
        switch self {
        case .border: .look
        case .movement: .pad
        case .focusFollowsMouse: .pointer
        case .control(.oneWindow),
             .control(.splitOneWindow): .oneWindow
        case .control(.margins): .margins
        case let .control(key):
            switch key.topic {
            case .windows,
                 .workspaces: .displays
            case .border: .look
            case .movement: .pad
            case .bar: .bar
            case .input: Self.inputPicture(key)
            case .tools: SettingsTool.allCases.first { $0.groups.contains { $0.controls.contains(key) } }
                .map(Picture.tool)
            case .apps,
                 .app: nil
            }
        case .shortcut,
             .appRule,
             .startAtLogin: nil
        }
    }

    private static func inputPicture(_ key: SettingsControlKey) -> Picture? {
        switch key.info.tab {
        case "mouse": .pointer
        case "trackpad":
            .trackpad(GestureAssignmentAction.allCases.first { $0.group.controls.contains(key) } ?? .columns)
        default: nil
        }
    }

    @MainActor var related: [SettingsControlKey] {
        switch self {
        case .border:
            [.borderWidth, .borderStyle, .borderColor, .borderGradient, .borderAbove, .glowOn, .dimOn]
        case .movement: [.speed, .slidePictures, .slideWorkspaces, .slideDirection, .tabRails]
        case .focusFollowsMouse: [.mouseRaise, .mouseOnlyVisible, .mouseLock, .mouseEdge, .edgeMasks]
        case .startAtLogin: [.updateChecks, .tileSettings, .externalClaims, .automation]
        case let .control(key): key.neighbors
        case .shortcut,
             .appRule: []
        }
    }
}

extension SettingsControlKey {
    @MainActor private static let families: [[Self]] = {
        let single = [
            [Self.shortcuts, .hyperTrigger, .capsLockTap, .hyperModifiers, .pauseTimeout, .pausePaste, .explainSecure],
            [.speed, .slidePictures, .slideWorkspaces, .slideDirection], [.tabRails, .tabRailPosition, .tabRailIcons]
        ] + [GeneralSettingsPage.groups, WorkspacesSettingsPage.groups].map { $0.flatMap(\.controls) }
        let groups = [WindowsSettingsPage.space] + WindowsSettingsPage.columns + WindowsSettingsPage.splits
            + BorderSettingsPage.groups + MouseSettingsPage.groups + TrackpadSettingsPage.groups
            + SettingsTool.allCases.flatMap(\.groups) + DisplaysSettingsPage.groups + MenuBarSettingsPage.groups
            + BarSettingsPage.groups
        return single + groups.map(\.controls)
    }()

    @MainActor fileprivate var neighbors: [Self] {
        Self.families.first { $0.contains(self) }?.filter { $0 != self } ?? []
    }
}

private struct SettingsLargePicture: View {
    private static let spacing: CGFloat = 24
    private static let screenShare = 0.84

    let picture: SettingsBlock.Picture
    let scene: SettingsBlockScene
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let settings = scene.context.settings
        let border = BorderConfig.from(settings: settings, isDark: colorScheme == .dark)
        switch picture {
        case .displays: displays
        case .oneWindow:
            if case let .control(key) = scene.block { SettingsOneWindowContent(scene: scene, key: key) }
        case .margins:
            if case let .control(key) = scene.block, case let .margins(field, edges) = scene.context.value(of: key) {
                SettingsMarginsContent(margins: field.value, edges: edges, scene: scene)
            }
        case .look:
            SettingsLookPicture(border: border, dimming: settings.borders.inactiveWindowDimming)
                .clipShape(.rect(cornerRadius: 14))
        case .pad: SettingsMovementPad(context: scene.context)
        case .pointer:
            SettingsPointerPicture(border: border, follows: settings.focus.followsMouse)
                .clipShape(.rect(cornerRadius: 14))
        case .bar:
            SettingsBarPicture(scene: .from(controller: scene.context.controller, isDark: colorScheme == .dark))
        case let .trackpad(action):
            SettingsTrackpadPicture(
                action: action, fingers: action.fingerCount(in: settings.gestures.export()),
                isUpright: action == .workspaces && settings.gestures.effectiveWorkspaceSwipeAxis == .vertical
            )
        case let .tool(tool):
            SettingsToolPicture(tool: tool, settings: settings)
                .clipShape(.rect(cornerRadius: 14))
                .opacity(tool.isOn(in: settings) ? 1 : 0.4)
        }
    }

    @ViewBuilder private var displays: some View {
        let shown = scene.context.target.map { [$0.monitor].compactMap(\.self) }
            ?? Array(scene.monitors.sorted { $0.isMain && !$1.isMain }.prefix(2))
        if shown.isEmpty {
            Label("\(scene.displayName) isn’t connected", systemImage: "display")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                HStack(alignment: .bottom, spacing: Self.spacing) {
                    ForEach(shown) { display($0, among: shown.count, in: geometry.size) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func display(_ monitor: Monitor, among count: Int, in size: CGSize) -> some View {
        let room = CGSize(
            width: (size.width - Self.spacing) / CGFloat(count), height: size.height * Self.screenShare
        )
        return SettingsDisplayPicture(
            scene: SettingsDisplayScene(
                monitor: monitor, layout: layout, controller: scene.context.controller, isDark: colorScheme == .dark
            ), width: monitor.pictureWidth(fitting: room)
        )
        .equatable()
    }

    private var layout: LayoutType {
        if case let .control(key) = scene.block, let layout = key.layout { return layout }
        return scene.context.settings.workspaces.usualLayout
    }
}
