// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension Notification.Name {
    static let menuBarHidingDidChange = Notification.Name("AppleInterfaceMenuBarHidingChangedNotification")
}

struct MenuBarHideHold: Codable, Equatable {
    var previous: Bool?
    var temporarilyVisible: Bool?

    var applied: Bool {
        temporarilyVisible != true
    }
}

enum MenuBarAccessOwner {
    case hiddenBar
    case notifications
}

@MainActor
final class MenuBarAutohideHold {
    struct System {
        let preference: @MainActor () -> Bool?
        let apply: @MainActor (Bool?) -> Bool

        let visibilityOverride: @MainActor (CGDirectDisplayID) -> Bool?
        let overrideVisibility: @MainActor (CGDirectDisplayID, Bool) -> Bool

        static var live: System {
            System(
                preference: { MenuBarInsetSample.autohidePreference },
                apply: { value in
                    CFPreferencesSetValue(
                        MenuBarInsetSample.preferenceKey as CFString,
                        value.map { $0 as CFBoolean },
                        kCFPreferencesAnyApplication,
                        kCFPreferencesCurrentUser,
                        kCFPreferencesAnyHost
                    )
                    guard CFPreferencesSynchronize(
                        kCFPreferencesAnyApplication,
                        kCFPreferencesCurrentUser,
                        kCFPreferencesAnyHost
                    ), SkyLight.shared.setMenuBarAutohideEnabled(value == true) else { return false }
                    DistributedNotificationCenter.default().postNotificationName(
                        .menuBarHidingDidChange,
                        object: nil,
                        userInfo: nil,
                        deliverImmediately: true
                    )
                    return true
                },
                visibilityOverride: { display in
                    let sky = SkyLight.shared
                    return sky.spaces.menuBarOverride?(sky.getMainConnectionID(), display)
                },
                overrideVisibility: { display, visible in
                    if !visible, CGDisplayIsOnline(display) == 0 { return true }
                    let sky = SkyLight.shared
                    return sky.spaces.setMenuBarOverride?(sky.getMainConnectionID(), display, visible) == .success
                }
            )
        }
    }

    private enum StatusItemOverride: Equatable {
        case idle
        case saving(UInt64)
        case active
        case restorePending
    }

    private var statusOverride = StatusItemOverride.idle
    private let system: System
    private let runtimeState: RuntimeStateStore
    private var request: Bool?
    private var deferredRequest: Bool?
    private var menuAccess: Set<MenuBarAccessOwner> = []
    private var restorePending = false

    init(system: System = .live, runtimeState: RuntimeStateStore) {
        self.system = system
        self.runtimeState = runtimeState
        if runtimeState.statusItemDisplay != nil { endStatusItemAccess() }
        if runtimeState.menuBarHideHold?.temporarilyVisible == true {
            if apply(hiding: false) == nil { restoreCurrentPreference() }
        }
    }

    var hidesMenuBar: Bool {
        request == true
    }

    var systemAutoHides: Bool {
        system.preference() == true
    }

    func beginStatusItemAccess(on display: CGDirectDisplayID) async -> Bool {
        if statusOverride == .restorePending { endStatusItemAccess() }
        guard statusOverride == .idle, let visible = system.visibilityOverride(display) else { return false }
        if visible { return true }
        runtimeState.statusItemDisplay = display
        let revision = runtimeState.latestRevision
        statusOverride = .saving(revision)
        await runtimeState.waitForPendingSave()
        guard statusOverride == .saving(revision) else { return false }
        guard !Task.isCancelled, runtimeState.hasPersisted(through: revision),
              let overridden = system.visibilityOverride(display)
        else {
            endStatusItemAccess()
            return false
        }
        if overridden {
            endStatusItemAccess()
            return true
        }
        guard system.overrideVisibility(display, true) else {
            endStatusItemAccess()
            return false
        }
        statusOverride = .active
        return true
    }

    func endStatusItemAccess() {
        guard let display = runtimeState.statusItemDisplay else { return }
        switch statusOverride {
        case .saving: break
        case .idle,
             .active,
             .restorePending:
            guard system.overrideVisibility(display, false) else {
                statusOverride = .restorePending
                return
            }
        }
        statusOverride = .idle
        runtimeState.statusItemDisplay = nil
    }

    func update(hiding: Bool) {
        if statusOverride == .restorePending { endStatusItemAccess() }
        if !menuAccess.isEmpty {
            deferredRequest = hiding
            return
        }
        if restorePending {
            deferredRequest = hiding
            restorePending = !restoreAfterMenuAccess()
            return
        }
        apply(hiding: hiding)
    }

    @discardableResult
    func setMenuAccess(_ active: Bool, for owner: MenuBarAccessOwner = .hiddenBar) -> Bool {
        guard menuAccess.contains(owner) != active else { return true }
        if active {
            guard menuAccess.isEmpty else {
                menuAccess.insert(owner)
                return true
            }
            let current = system.preference()
            let previousHold = currentHold(matching: current)
            var hold = previousHold ?? MenuBarHideHold(previous: current)
            hold.temporarilyVisible = true
            saveHold(hold)
            guard system.apply(false) else {
                Log.hiddenBar.error("Failed to reveal the macOS menu bar for menu access")
                if system.preference() == false {
                    restoreAfterMenuAccess()
                } else {
                    saveHold(previousHold)
                }
                return false
            }
            menuAccess.insert(owner)
            restorePending = false
            return true
        }
        menuAccess.remove(owner)
        guard menuAccess.isEmpty else { return true }
        restorePending = !restoreAfterMenuAccess()
        return !restorePending
    }

    @discardableResult
    private func restoreAfterMenuAccess() -> Bool {
        let hiding = deferredRequest ?? request ?? false
        let policyChanged = deferredRequest != nil && deferredRequest != request
        deferredRequest = nil
        if currentHold(matching: system.preference()) == nil {
            saveHold(nil)
            if !policyChanged { return restoreCurrentPreference() }
        }
        request = nil
        if let applied = apply(hiding: hiding) { return applied }
        return restoreCurrentPreference()
    }

    private func currentHold(matching preference: Bool?) -> MenuBarHideHold? {
        guard let hold = runtimeState.menuBarHideHold, preference == hold.applied else { return nil }
        return hold
    }

    private func saveHold(_ hold: MenuBarHideHold?) {
        runtimeState.menuBarHideHold = hold
        runtimeState.flushNow()
    }

    @discardableResult
    private func restoreCurrentPreference() -> Bool {
        guard system.apply(system.preference()) else {
            Log.hiddenBar.error("Failed to restore the macOS menu bar setting")
            return false
        }
        return true
    }

    @discardableResult
    private func apply(hiding: Bool) -> Bool? {
        guard request != hiding else { return nil }
        request = hiding
        let current = system.preference()
        let hold = currentHold(matching: current)
        if hold == nil { saveHold(nil) }
        if hiding {
            guard current != true else { return nil }
            var nextHold = hold ?? MenuBarHideHold(previous: current)
            nextHold.temporarilyVisible = nil
            saveHold(nextHold)
            guard system.apply(true) else {
                Log.shell.error("Failed to hide the macOS menu bar")
                if system.preference() != true {
                    saveHold(hold)
                }
                return false
            }
            if nextHold.previous == true { saveHold(nil) }
            return true
        } else if let hold {
            guard system.apply(hold.previous) else {
                Log.shell.error("Failed to restore the macOS menu bar")
                return false
            }
            saveHold(nil)
            return true
        }
        return nil
    }
}

extension WorkspaceBarManager {
    static func hidesMenuBar(_ resolved: ResolvedBarSettings) -> Bool {
        resolved.fullWidth && resolved.position == .overlappingMenuBar
    }

    static func coversAppMenus(_ resolved: ResolvedBarSettings, menuBarHidden: Bool) -> Bool {
        menuBarHidden || resolved.notchMode == .fillLeftOfNotch
    }

    func anyBarRequestsMenuBarAutohide(
        _ bars: [DesiredBarSurface], controller: WMController, settings: SettingsStore
    ) -> Bool {
        bars.contains { bar in
            let resolved = settings.workspaceBar.resolved(for: bar.monitor)
            return controller.isWorkspaceBarEnabled(on: bar.monitor, resolved: resolved)
                && Self.hidesMenuBar(resolved)
        }
    }
}

extension SkyLight {
    func setMenuBarAutohideEnabled(_ enabled: Bool) -> Bool {
        spaces.setMenuBarAutohideEnabled?(getMainConnectionID(), enabled) == .success
    }
}
