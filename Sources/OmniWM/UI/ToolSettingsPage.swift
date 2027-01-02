// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

enum SettingsTool: CaseIterable {
    case overview, switcher, palette, terminal

    var groups: [SettingsGroup] {
        switch self {
        case .overview: [
                SettingsGroup(
                    title: "Overview", icon: "square.grid.2x2", tint: .blue, toggle: .overviewOn, keys: [.overviewZoom]
                ),
                SettingsGroup(
                    title: "Mouse and scrolling", icon: "computermouse", tint: .orange,
                    keys: [.overviewButton, .overviewWheel, .overviewInvert]
                ),
                SettingsGroup(
                    title: "Colors", icon: "paintpalette", tint: .pink,
                    keys: [.overviewBackdrop, .overviewNormal, .overviewHovered, .overviewMatch, .overviewSelected]
                )
            ]
        case .switcher: [
                SettingsGroup(
                    title: "Window Switcher", icon: "rectangle.stack", tint: .purple, toggle: .switcherOn,
                    keys: [.switcherCommandTab, .switcherOptionTab, .switcherScope]
                ),
                SettingsGroup(title: "Look", icon: "eye", tint: .pink, keys: [.switcherLook]),
                SettingsGroup(
                    title: "Windows in it", icon: "list.bullet.rectangle", tint: .blue,
                    keys: [.switcherOrder, .switcherFooter]
                )
            ]
        case .palette: [
                SettingsGroup(
                    title: "Searching", icon: "magnifyingglass", tint: .mint, keys: [.paletteUnified, .paletteExpanded]
                ),
                SettingsGroup(
                    title: "Clipboard", icon: "doc.on.clipboard", tint: .mint, keys: [.palettePasteOnEnter]
                ),
                Self.kinds, Self.learning
            ]
        case .terminal: [
                SettingsGroup(
                    title: "Quake Terminal", icon: "terminal", tint: .pink, keys: [.quakeOn, .quakeProvider]
                ),
                SettingsGroup(
                    title: "Place and size", icon: "macwindow", tint: .blue,
                    keys: [.quakeOwnPlace, .quakePosition, .quakeDisplay, .quakeWidth, .quakeHeight],
                    otherAnchors: ["Reset to Default Position"]
                ),
                SettingsGroup(
                    title: "Look", icon: "drop", tint: .purple,
                    keys: [.quakeEffect, .quakeOwnOpacity, .quakeOpacity, .quakeBlur, .quakeDim]
                ),
                SettingsGroup(
                    title: "Coming and going", icon: "arrow.up.arrow.down", tint: .orange,
                    keys: [.quakeTime, .quakeAutoHide]
                )
            ]
        }
    }

    static let kinds = SettingsGroup(
        title: "What it finds", icon: "line.3.horizontal.decrease", tint: .blue,
        otherAnchors: ["Searched Modes", "Available Modes"]
    )

    static let learning = SettingsGroup(
        title: "What it learns", icon: "brain", tint: .purple, otherAnchors: ["Clear Pick History", "Top Hits"]
    )

    var shortcut: String? {
        switch self {
        case .overview: "toggleOverview"
        case .switcher: nil
        case .palette: "openCommandPalette"
        case .terminal: "toggleQuakeTerminal"
        }
    }

    var path: String {
        switch self {
        case .overview: "overview"
        case .switcher: "windowSwitcher"
        case .palette: "commandPalette"
        case .terminal: "quakeTerminal"
        }
    }

    var purpose: String {
        switch self {
        case .overview: "All your windows and workspaces at a glance."
        case .switcher: "Hold ⌘ or ⌥ and press Tab to go to any window. Shift goes back."
        case .palette: "Find a window, a command, an app or a file by typing."
        case .terminal: "A terminal that slides in wherever you are."
        }
    }

    @MainActor
    func isOn(in settings: SettingsStore) -> Bool {
        switch self {
        case .overview: settings.overview.enabled
        case .switcher: settings.windowSwitcher.enabled
        case .palette: true
        case .terminal: settings.quakeTerminal.enabled
        }
    }
}

struct ToolSettingsPage: View {
    let tool: SettingsTool
    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let isOn = tool.isOn(in: settings)
        let groups = isOn ? tool.groups.filter { group in
            group.keys.contains(where: context.isRelevant) || group.toggle != nil || !group.otherAnchors.isEmpty
        } : [tool.groups[0]]
        SettingsPageFrame { _ in
            pane(context, isOn: isOn)
        } list: {
            SettingsGroupList(
                groups: groups, context: context, navigation: navigation,
                extra: { group in extra(group, context: context) },
                after: { group in
                    if group == groups.first { SettingsCodeCount(settings: settings, paths: [[tool.path]]) }
                }
            )
        }
    }

    private func pane(_ context: SettingsControlContext, isOn: Bool) -> some View {
        VStack(spacing: 16) {
            SettingsToolPicture(tool: tool, settings: settings)
                .aspectRatio(1.45, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 16))
                .opacity(isOn ? 1 : 0.4)
            Text(tool.purpose).multilineTextAlignment(.center).foregroundStyle(.secondary)
            if isOn, let id = tool.shortcut {
                SettingsShortcutLine(id: id, context: context)
                Button("Try It") {
                    if let command = ActionCatalog.spec(for: id)?.command {
                        _ = controller.commandHandler.performCommand(command)
                    }
                }
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder private func extra(_ group: SettingsGroup, context: SettingsControlContext) -> some View {
        if group == SettingsTool.kinds {
            SettingsPaletteKinds(context: context.withUndoName("Palette"))
        } else if group == SettingsTool.learning {
            HStack {
                SettingsCaption(
                    "Clear the windows, commands and menu items you picked. Launcher history stays. Clipboard picks are never saved."
                )
                Spacer(minLength: 12)
                Button("Clear Pick History") { settings.clearUnifiedSearchPickHistory() }
            }
        } else if group.keys.contains(.switcherLook) {
            SettingsCaption(settings.windowSwitcher.look.caption)
        } else if tool == .switcher, group.toggle != nil {
            if controller.hotkeysEnabled, settings.windowSwitcher.export().shortcuts.isEnabled,
               !controller.windowSwitcherInputAvailable
            {
                SettingsCaption(
                    "The shortcuts don’t work right now. If that stays, open Troubleshooting in All Settings."
                )
            }
            SettingsCaption(
                "Turn off the same shortcuts in AltTab. Without a permission for pictures you see app icons."
            )
        } else if group.keys.contains(.quakeOpacity) {
            if settings.quakeTerminal.provider == .kitty, settings.quakeTerminal.kitty.opacity != nil,
               let problem = controller.kittyQuickAccessTerminal.problem, problem == .opacityNeedsRestart
            {
                SettingsCaption(problem.message)
            }
        } else if group.keys.contains(.quakePosition), settings.quakeTerminal.provider == .ghostty,
                  settings.quakeTerminalUseCustomFrame
        {
            Button("Back to the usual place") { context.resetTerminalPlacement() }
        } else if group.keys.contains(.quakeProvider) {
            SettingsTerminalNotes(settings: settings, controller: controller)
        }
    }
}

private struct SettingsTerminalNotes: View {
    let settings: SettingsStore
    let controller: WMController

    var body: some View {
        switch settings.quakeTerminal.provider {
        case .kitty:
            SettingsCaption(
                "Kitty’s quick-access-terminal.conf decides about tabs, splits, fonts and everything you don’t change below."
            )
            if settings.quakeTerminal.kitty.placement == nil {
                SettingsCaption("OmniWM keeps space for the bar on top. More lines in Kitty’s file give you more rows.")
            }
            if let problem = controller.kittyQuickAccessTerminal.problem, problem != .opacityNeedsRestart {
                SettingsCaption(problem.message)
            }
        case .foot:
            SettingsCaption(
                "foot’s own file decides about fonts, colors and everything you don’t change below. It has no tabs and splits."
            )
            SettingsCaption(
                "If the foot app is open, its own Option + ` can clash with this shortcut. Change one of them, or set macos-quake-hotkey=none in foot.ini."
            )
            if let problem = controller.footQuickAccessTerminal.problem {
                SettingsCaption(problem.message)
                if problem.needsSupportedApp, let project = URL(string: "https://github.com/gobijan/foot-macos") {
                    Link("Get foot for macOS", destination: project).font(.footnote)
                }
            }
        default:
            SettingsCaption("Tabs, splits and their shortcuts are in ~/.config/ghostty/config.ghostty.")
        }
    }
}

struct SettingsShortcutLine: View {
    let id: String
    let context: SettingsControlContext
    @State private var recorder: SettingsShortcutRecorder?

    var body: some View {
        let trigger = context.settings.hotkeyBindings.first { $0.id == id }?.binding ?? .unassigned
        HStack(spacing: 6) {
            if let recorder, recorder.isRecording {
                KeyRecorderView(
                    accessibilityLabel: "Recording a shortcut", allowsBareKeys: recorder.allowsBareKeys,
                    allowsMouseButtons: !recorder.allowsBareKeys,
                    isHyperActive: { recorder.controller.isHyperTriggerActive },
                    onCapture: recorder.capture, onCancel: recorder.stop
                )
                .frame(width: 200, height: 34)
            } else {
                ForEach(Array(SettingsKeycaps.symbols(for: trigger).enumerated()), id: \.offset) {
                    SettingsKeycap(symbol: $0.element)
                }
                Button { recorder?.start() } label: {
                    Image(systemName: "pencil").frame(width: 32, height: 32).contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Change the shortcut")
            }
        }
        .settingsField(.hotkeys, row: id, leaf: "binding")
        .onAppear { recorder = SettingsShortcutRecorder(id: id, context: context.withUndoName("Shortcut")) }
        .onDisappear { recorder?.stop() }
        .modifier(HotkeyConflictAlerts(
            conflictAlert: Binding(get: { recorder?.conflict }, set: { recorder?.conflict = $0 }),
            captureRejection: Binding(get: { recorder?.rejection }, set: { recorder?.rejection = $0 }),
            onReplace: { recorder?.replaceConflict($0) },
            onCancelled: { recorder?.stop() }
        ))
    }
}
