// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

@MainActor
struct WelcomeDisplay {
    let controller: WMController
    private let connected: Monitor
    private let edits = SettingsUndo()

    init(_ monitor: Monitor, of controller: WMController) {
        connected = monitor
        self.controller = controller
    }

    var monitor: Monitor {
        controller.workspaceManager.monitor(byId: connected.id) ?? connected
    }

    var isConnected: Bool {
        controller.workspaceManager.monitor(byId: connected.id) != nil
    }

    var isOneOfSeveral: Bool {
        controller.settings.monitors.managedDisplays(in: controller.workspaceManager.monitors).count > 1
    }

    var area: CGRect {
        controller.insetWorkingFrame(for: monitor)
    }

    var workspaceId: WorkspaceDescriptor.ID? {
        controller.workspaceManager.activeWorkspaceOrFirst(on: connected.id)?.id
    }

    var isScrolling: Bool {
        guard let workspaceId else { return controller.settings.workspaces.defaultLayoutType != .dwindle }
        return controller.workspaceManager.activeLayoutKind(for: workspaceId) == .niri
    }

    func shortcut(for command: HotkeyCommand) -> String? {
        trigger(for: command)?.printedNames
    }

    func trigger(for command: HotkeyCommand) -> HotkeyTrigger? {
        guard controller.settings.hotkeysEnabled else { return nil }
        return controller.hotkeys.configuration.bindings.first {
            $0.command == command && !$0.binding.isUnassigned
        }?.binding
    }

    private var hasOwnSplitGap: Bool {
        !isScrolling && !controller.resolvedDwindleSettings(for: monitor).useGlobalGaps
    }

    private func value(of key: SettingsControlKey) -> SettingsControlValue {
        let settings = controller.settings, monitor = monitor
        let isOwn = switch key {
        case .space: settings.gaps.settings(for: monitor)?.innerGap != nil
        case .oneWindow: settings.niri.settings(for: monitor)?.singleWindowFit != nil
        case .splitOneWindow: settings.dwindle.settings(for: monitor)?.singleWindowFit != nil
        default: true
        }
        return SettingsControlContext(
            settings: settings, controller: controller, undo: edits,
            target: isOwn || isOneOfSeveral ? .connected(monitor) : nil
        ).value(of: key)
    }

    var gap: Double {
        get {
            guard case let .number(field, _, _) = value(of: hasOwnSplitGap ? .splitSpace : .space) else { return 0 }
            return field.value
        }
        nonmutating set {
            guard case let .number(field, _, _) = value(of: hasOwnSplitGap ? .splitSpace : .space) else { return }
            field.write(newValue)
        }
    }

    var fit: SingleWindowFit {
        guard case let .oneWindow(field, _) = value(of: isScrolling ? .oneWindow : .splitOneWindow)
        else { return SingleWindowFit(mode: .fill) }
        return field.value
    }

    func setFit(_ fit: SingleWindowFit) {
        for key in [SettingsControlKey.oneWindow, .splitOneWindow] {
            guard case let .oneWindow(field, _) = value(of: key) else { continue }
            field.write(fit)
        }
    }

    func destination(of direction: Direction) -> WindowToken? {
        guard let workspaceId else { return nil }
        return isScrolling ? controller.niriLayoutHandler.focusDestination(of: direction, in: workspaceId)
            : controller.dwindleLayoutHandler.focusDestination(of: direction, in: workspaceId)
    }
}
