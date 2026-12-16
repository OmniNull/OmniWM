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
        let hasVisibilityOverride: @MainActor (CGDirectDisplayID) -> Bool
        let setVisibilityOverride: @MainActor (CGDirectDisplayID, Bool) -> Bool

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
                hasVisibilityOverride: { display in
                    let skyLight = SkyLight.shared
                    return skyLight.spaces
                        .getMenuBarVisibilityOverride?(skyLight.getMainConnectionID(), display) == true
                },
                setVisibilityOverride: { display, visible in
                    if !visible, CGDisplayIsOnline(display) == 0 { return true }
                    let skyLight = SkyLight.shared
                    return skyLight.spaces.setMenuBarVisibilityOverride?(
                        skyLight.getMainConnectionID(), display, visible
                    ) == .success
                }
            )
        }
    }

    private let system: System
    private let runtimeState: RuntimeStateStore
    private var request: Bool?
    private var deferredRequest: Bool?
    private var menuAccess: Set<MenuBarAccessOwner> = []
    private var restorePending = false
    private var statusItemRestorePending = false

    init(system: System = .live, runtimeState: RuntimeStateStore) {
        self.system = system
        self.runtimeState = runtimeState
        setStatusItemMenuAccess(on: nil)
        if runtimeState.menuBarHideHold?.temporarilyVisible == true {
            if apply(hiding: false) == nil { restoreCurrentPreference() }
        }
    }

    var hidesMenuBar: Bool {
        request == true
    }

    var menuBarAutoHides: Bool {
        system.preference() == true
    }

    @discardableResult
    func setStatusItemMenuAccess(on display: CGDirectDisplayID?) -> Bool {
        if let previous = runtimeState.statusItemMenuDisplay {
            statusItemRestorePending = false
            guard previous != display else { return true }
            guard system.setVisibilityOverride(previous, false) else {
                statusItemRestorePending = true
                return false
            }
            runtimeState.statusItemMenuDisplay = nil
        }
        guard let display, !system.hasVisibilityOverride(display) else { return true }
        runtimeState.statusItemMenuDisplay = display
        guard runtimeState.hasPersisted(through: runtimeState.latestRevision),
              system.setVisibilityOverride(display, true)
        else {
            runtimeState.statusItemMenuDisplay = nil
            return false
        }
        return true
    }

    func update(hiding: Bool) {
        if statusItemRestorePending { setStatusItemMenuAccess(on: nil) }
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
