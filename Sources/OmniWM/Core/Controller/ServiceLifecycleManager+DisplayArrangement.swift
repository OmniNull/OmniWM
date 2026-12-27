// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import Observation

extension ServiceLifecycleManager {
    static func makeDisplayArranger(
        for controller: WMController, moving system: DisplayPositioning = .live
    ) -> DisplayArranger {
        DisplayArranger(
            system: system,
            conditions: { [weak controller] in
                controller?.displayArrangementConditions
            },
            deskSettled: { [weak controller] in
                guard let controller else { return }
                let lifecycle = controller.serviceLifecycleManager
                lifecycle.updateMouseWarpHold()
                guard controller.hasStartedServices else { return }
                let monitors = lifecycle.monitorConfiguration.currentMonitorsProvider()
                if !lifecycle.monitorConfiguration.applyExternalTopology(monitors) { controller.syncMouseWarpPolicy() }
            }
        )
    }

    func reconcileDisplayArrangement() {
        guard controller?.settings.monitors.arrangesAutomatically == true || !displayArranger.isIdle else {
            offerDisplayArrangement?(deskWorthArranging)
            return
        }
        offerDisplayArrangement?(nil)
        displayArranger.reconcile()
    }

    func setMonitorSetupOpen(_ isOpen: Bool) {
        isMonitorSetupOpen = isOpen
        reconcileDisplayArrangement()
    }

    func answerDisplayArrangement() {
        guard let desk = displayArranger.arrangement?.desk ?? displayArranger.deskWorthArranging() else { return }
        controller?.settings.answerDisplayArrangement(for: desk)
    }

    func displayArrangementSettingsChanged(wasOn: Bool) {
        if wasOn, controller?.settings.monitors.arrangesAutomatically == false { answerDisplayArrangement() }
        updateMouseWarpHold()
        controller?.syncMouseWarpPolicy()
        reconcileDisplayArrangement()
    }

    private func updateMouseWarpHold() {
        guard let controller else { return }
        controller.displayArranging.holdsMouseWarp = controller.settings.monitors.arrangesAutomatically
            || displayArranger.hasMovedDisplays
    }

    private var deskWorthArranging: [DisplayPosition]? {
        guard let controller, controller.hasStartedServices, controller.isEnabled,
              !controller.displayArranging.showsSettingsPage,
              !isMonitorSetupOpen, controller.settings.monitorSetupStatus != .notPresented,
              controller.settings.workspaces.usesNiri, !controller.settings.niri.showSharedEdgePreviews
        else { return nil }
        return displayArranger.deskWorthArranging()
    }

    func updateDisplaySettingsPage() {
        guard let controller else { return }
        let isInFront = isDisplaySettingsPageInFront(controller)
        guard isInFront != controller.displayArranging.showsSettingsPage else { return }
        controller.displayArranging.showsSettingsPage = isInFront
        reconcileDisplayArrangement()
    }

    private func isDisplaySettingsPageInFront(_ controller: WMController) -> Bool {
        guard let settingsPid = AppAXContextRegistry.systemSettingsPid else { return false }
        let (pid, windowId): (pid_t?, Int?) = switch controller.displayArranging.focusOwner {
        case let .managed(token): (token.pid, token.windowId)
        case let .external(identity): (identity.pid, identity.windowId)
        case .none,
             .ownedSurface: (nil, nil)
        }
        guard pid == settingsPid else { return false }
        func title(of windowId: Int) -> String? {
            controller.axEventHandler.windowTitleProvider(UInt32(windowId)).flatMap { $0.isEmpty ? nil : $0 }
        }
        if let title = windowId.flatMap(title) { return DisplaySettingsPage.isTitle(title) }
        let titles = controller.workspaceManager.entries(forPid: settingsPid).compactMap { title(of: $0.windowId) }
        return titles.isEmpty ? controller.displayArranging.showsSettingsPage : titles
            .contains(where: DisplaySettingsPage.isTitle)
    }

    func observeDisplayArrangementSettings() {
        guard let settings = controller?.settings, !isObservingDisplayArrangementSettings else { return }
        isObservingDisplayArrangementSettings = true
        let wasOn = settings.monitors.arrangesAutomatically
        withObservationTracking {
            _ = settings.monitors.arrangesAutomatically
            _ = settings.monitors.unmanaged
            _ = settings.monitors.routingMode
            _ = settings.monitors.arrangements
            _ = settings.monitors.orientationOverrides
            _ = settings.workspaces.usesNiri
            _ = settings.niri.showSharedEdgePreviews
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.isObservingDisplayArrangementSettings = false
                self?.observeDisplayArrangementSettings()
                self?.displayArrangementSettingsChanged(wasOn: wasOn)
            }
        }
    }
}

struct DisplayArrangingState {
    var holdsMouseWarp = false
    var showsSettingsPage = false
    var focusOwner = NativeFocusOwner.none
}

extension WMController {
    func noteFocusForDisplaySettings() {
        let owner = workspaceManager.focusSession.nativeFocusOwner
        guard owner != displayArranging.focusOwner else { return }
        displayArranging.focusOwner = owner
        guard AppAXContextRegistry.systemSettingsPid != nil || displayArranging.showsSettingsPage else { return }
        serviceLifecycleManager.updateDisplaySettingsPage()
    }

    var displayArrangementConditions: DisplayArranger.Conditions? {
        guard !serviceLifecycleManager.isStoppingForUser, !serviceLifecycleManager.quitRequested else { return nil }
        let connected = serviceLifecycleManager.monitorConfiguration.currentMonitorsProvider()
        let managed = settings.monitors.managedDisplays(in: connected)
        return .init(
            isWanted: settings.monitors.arrangesAutomatically && displaySpacesMode != .disabled
                && accessibilityPermissionGranted && desiredEnabled,
            showsDisplaySettings: displayArranging.showsSettingsPage,
            managesEveryDisplay: managed.count == connected.count
                && serviceLifecycleManager.withheldDisplays.claimed.isEmpty,
            reachesEveryDisplay: workspaceManager.reachesEveryDisplay(managed),
            scrollingVertically: Set(managed.lazy.filter {
                self.settings.monitors.effectiveOrientation(for: $0) == .vertical
            }.compactMap(\.displayUUID))
        )
    }
}
