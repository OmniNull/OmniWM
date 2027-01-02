// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct SettingsMovementBlock: View {
    let scene: SettingsBlockScene

    var body: some View {
        let context = scene.context
        let field = context.animations
        VStack(alignment: .leading, spacing: 12) {
            SettingsBlockHeader(scene: scene) {
                SettingsSwitchControl(title: scene.title, field: field, context: context)
                    .disabled(context.controller.motionPolicy.systemReducesMotion)
            }
            SettingsMovementPad(context: context)
        }
        .settingsField(field.mark)
    }
}

struct SettingsMovementPad: View {
    let context: SettingsControlContext
    @State private var isChoosing = false

    var body: some View {
        let policy = context.controller.motionPolicy
        GeometryReader { geometry in
            let size = geometry.size
            SettingsMovementPicture(feel: policy.animationFeel, isEnabled: policy.animationsEnabled)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { choose(at: $0.location, in: size) }
                        .onEnded { _ in
                            isChoosing = false
                            context.undo.end()
                        }
                )
        }
        .disabled(!policy.animationsEnabled)
        .settingsField(context.feel.mark)
    }

    private func choose(at location: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let field = context.feel
        if !isChoosing { context.begin(field) }
        isChoosing = true
        let feel = SettingsMovementPicture.feel(at: UnitPoint(x: location.x / size.width, y: location.y / size.height))
        if feel != field.value { withAnimation(.snappy) { context.change(field) { field.write(feel) } } }
    }
}

struct SettingsLoginBlock: View {
    let scene: SettingsBlockScene
    @State private var loginItems = LoginItemManager()

    var body: some View {
        if scene.pin.size == .mini {
            SettingsMiniFrame(scene: scene) { EmptyView() } line: { control }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    SettingsBlockEmblem(block: scene.block)
                    Spacer()
                    SettingsOpenArrow(scene: scene)
                }
                Spacer(minLength: 0)
                Text("Starts at login").font(.system(size: 19, weight: .semibold)).lineLimit(2)
                HStack { control }
            }
        }
    }

    @ViewBuilder private var control: some View {
        if loginItems.requiresApproval {
            Button("Allow it…") { LoginItemManager.openLoginItemsSettings() }.buttonStyle(.link)
        } else {
            let state = loginItems.isEnabled ? "On" : "Off"
            Text(loginItems.lastErrorDescription == nil ? state : "Couldn’t change it").foregroundStyle(.secondary)
        }
        Spacer(minLength: 8)
        SettingsLoginSwitch(loginItems: loginItems)
    }
}

struct SettingsLoginSwitch: View {
    let loginItems: LoginItemManager

    var body: some View {
        Toggle("Starts at login", isOn: Binding(get: { loginItems.isEnabled }, set: { enabled in
            Task { await loginItems.setEnabled(enabled) }
        }))
        .settingsSwitch()
        .disabled(loginItems.isRefreshing || loginItems.requiresApproval)
        .task { await loginItems.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await loginItems.refresh() }
        }
    }
}

struct SettingsShortcutBlock: View {
    let id: String
    let scene: SettingsBlockScene
    @State private var recorder: SettingsShortcutRecorder?

    var body: some View {
        let binding = scene.context.settings.hotkeyBindings.first { $0.id == id }
        let title = binding?.command.displayName ?? "Shortcut"
        Group {
            if scene.pin.size == .mini {
                SettingsMiniFrame(scene: scene, title: title) { EmptyView() } line: {
                    keys(binding, title: title, size: 26)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    SettingsBlockHeader(scene: scene, title: "Shortcut")
                    Spacer(minLength: 0)
                    Text(title).font(.system(size: 19, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    keys(binding, title: title, size: 36)
                }
            }
        }
        .settingsField(.hotkeys, row: id, leaf: "binding")
        .onDisappear { recorder?.stop() }
        .modifier(HotkeyConflictAlerts(
            conflictAlert: Binding(get: { recorder?.conflict }, set: { recorder?.conflict = $0 }),
            captureRejection: Binding(get: { recorder?.rejection }, set: { recorder?.rejection = $0 }),
            onReplace: { recorder?.replaceConflict($0) },
            onCancelled: { recorder?.stop() }
        ))
    }

    @ViewBuilder private func keys(_ binding: HotkeyBinding?, title: String, size: CGFloat) -> some View {
        if let recorder, recorder.isRecording {
            KeyRecorderView(
                accessibilityLabel: "Recording shortcut for \(title)",
                allowsBareKeys: recorder.allowsBareKeys, allowsMouseButtons: !recorder.allowsBareKeys,
                isHyperActive: { recorder.controller.isHyperTriggerActive },
                onCapture: recorder.capture, onCancel: recorder.stop
            )
            .frame(height: min(size, 34))
        } else {
            HStack(spacing: 4) {
                SettingsKeyRow(trigger: binding?.binding ?? .unassigned, size: size)
                Spacer(minLength: 4)
                Button {
                    let editor = recorder ?? SettingsShortcutRecorder(
                        id: id, context: scene.context.withUndoName(title)
                    )
                    recorder = editor
                    editor.start()
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: min(size, 32), height: min(size, 32))
                        .background(.primary.opacity(0.07), in: .circle)
                        .overlay { Circle().strokeBorder(.primary.opacity(0.1)) }
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help("Change the shortcut")
            }
        }
    }
}

enum SettingsKeycaps {
    @MainActor
    static func symbols(for trigger: HotkeyTrigger) -> [String] {
        let text = HotkeySettingsDisplayModel.displayString(for: trigger)
        let modifiers = text.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = String(text.dropFirst(modifiers.count)).trimmingCharacters(in: .whitespaces)
        return modifiers.map(String.init) + (key.isEmpty ? [] : [key])
    }
}

struct SettingsKeyRow: View {
    let trigger: HotkeyTrigger
    var size: CGFloat = 42

    var body: some View {
        let symbols = SettingsKeycaps.symbols(for: trigger)
        let side = min(size, 150 / CGFloat(max(1, symbols.count)) - 5)
        if !symbols.isEmpty, symbols.allSatisfy({ $0.count == 1 }) {
            keyStrip(symbols, side: side)
        } else {
            HStack(spacing: 4) {
                ForEach(symbols.indices, id: \.self) { index in
                    SettingsKeycap(symbol: symbols[index], size: side)
                }
            }
        }
    }

    private func keyStrip(_ symbols: [String], side: CGFloat) -> some View {
        let padding: CGFloat = 4
        let advance = side + 4
        let width = advance * CGFloat(symbols.count) - 4
        return Canvas { context, _ in
            context.translateBy(x: padding, y: padding)
            let radius = side * 0.22
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            var keys = Path()
            var rims = Path()
            for index in symbols.indices {
                let key = bounds.offsetBy(dx: advance * CGFloat(index), dy: 0)
                keys.addRoundedRect(in: key, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
                let inner = CGSize(width: radius - 0.5, height: radius - 0.5)
                rims.addRoundedRect(in: key.insetBy(dx: 0.5, dy: 0.5), cornerSize: inner, style: .continuous)
            }
            var background = context
            background.addFilter(.shadow(color: .black.opacity(0.28), radius: 1, y: 2))
            background.fill(keys, with: .linearGradient(
                SettingsKeycap.surface, startPoint: .zero, endPoint: CGPoint(x: 0, y: side)
            ))
            context.stroke(rims, with: .color(.primary.opacity(0.16)))
            let font = Font.system(size: side * 0.42, weight: .medium)
            for index in symbols.indices {
                context.draw(
                    Text(verbatim: symbols[index]).font(font),
                    at: CGPoint(x: bounds.midX + advance * CGFloat(index), y: bounds.midY)
                )
            }
        }
        .frame(width: width + padding * 2, height: side + padding * 2)
        .padding(-padding)
    }
}

struct SettingsKeycap: View {
    fileprivate static let surface = Gradient(colors: [.primary.opacity(0.19), .primary.opacity(0.09)])

    let symbol: String
    var size: CGFloat = 36

    var body: some View {
        Text(symbol)
            .font(.system(size: size * 0.42, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, size * 0.16)
            .frame(minWidth: size, minHeight: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.22)
                    .fill(LinearGradient(
                        gradient: Self.surface,
                        startPoint: .top, endPoint: .bottom
                    ))
                    .shadow(color: .black.opacity(0.28), radius: 1, y: 2)
                    .settingsShadowBounds()
            }
            .overlay { RoundedRectangle(cornerRadius: size * 0.22).strokeBorder(.primary.opacity(0.16)) }
    }
}

struct SettingsRuleIcon: View {
    let id: UUID
    let scene: SettingsBlockScene
    let size: CGFloat

    var body: some View {
        if let rule = scene.context.settings.appRules.first(where: { $0.id == id }),
           let icon = scene.apps.apps[rule.bundleId]?.icon
        {
            Image(nsImage: icon).resizable().frame(width: size, height: size)
        } else {
            SettingsBlockEmblem(block: scene.block, size: size)
        }
    }
}

struct SettingsRuleBlock: View {
    let id: UUID
    let scene: SettingsBlockScene

    var body: some View {
        let context = scene.context.withUndoName(scene.title)
        let field = context.layoutOfRule(id)
        Group {
            if scene.pin.size == .mini {
                SettingsMiniFrame(scene: scene) { EmptyView() } line: { menu(field, context) }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        SettingsRuleIcon(id: id, scene: scene, size: 48)
                        Spacer()
                        SettingsOpenArrow(scene: scene)
                    }
                    Spacer(minLength: 0)
                    Text(scene.title).font(.system(size: 19, weight: .semibold)).lineLimit(1).help(scene.title)
                    Text("App rule").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    menu(field, context)
                }
            }
        }
        .settingsField(field.mark)
    }

    private func menu(
        _ field: SettingsField<WindowRuleLayoutAction>, _ context: SettingsControlContext
    ) -> some View {
        Menu {
            let scratchpad = context.settings.appRules.first { $0.id == id }?.scratchpad
            ForEach(WindowRuleLayoutAction.allCases) { action in
                Button(action.blockLabel) { context.choose(action, in: field) }
                    .disabled(action == .tile && scratchpad != nil)
            }
        } label: {
            SettingsMenuLabel(text: field.value.blockLabel, fills: true)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

extension WindowRuleLayoutAction {
    var blockLabel: String {
        switch self {
        case .auto: "Decide by itself"
        case .tile: "Always tile"
        case .float: "Always float"
        case .ignore: "Always ignore"
        }
    }
}
