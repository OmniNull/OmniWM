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
                guard let controller, controller.hasStartedServices else { return }
                let monitorConfiguration = controller.serviceLifecycleManager.monitorConfiguration
                monitorConfiguration.applyExternalTopology(monitorConfiguration.currentMonitorsProvider())
            }
        )
    }

    func reconcileDisplayArrangement() {
        guard controller?.settings.monitors.arrangesAutomatically == true || !displayArranger.isIdle else { return }
        displayArranger.reconcile()
    }

    func noteFocusForDisplaySettings() {
        guard let owner = controller?.workspaceManager.focusSession.nativeFocusOwner,
              owner != focusSeenByDisplayArrangement
        else { return }
        focusSeenByDisplayArrangement = owner
        updateDisplaySettingsPage()
    }

    func updateDisplaySettingsPage() {
        let isInFront = isDisplaySettingsPageInFront()
        guard isInFront != showsDisplaySettings else { return }
        showsDisplaySettings = isInFront
        reconcileDisplayArrangement()
    }

    private func isDisplaySettingsPageInFront() -> Bool {
        guard let controller, let settingsPid = AppAXContextRegistry.systemSettingsPid else { return false }
        let (pid, windowId): (pid_t?, Int?) = switch focusSeenByDisplayArrangement {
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
        return titles.isEmpty ? showsDisplaySettings : titles.contains(where: DisplaySettingsPage.isTitle)
    }

    func observeDisplayArrangementSettings() {
        guard let settings = controller?.settings, !isObservingDisplayArrangementSettings else { return }
        isObservingDisplayArrangementSettings = true
        withObservationTracking {
            _ = settings.monitors.arrangesAutomatically
            _ = settings.monitors.unmanaged
            _ = settings.monitors.routingMode
            _ = settings.monitors.arrangements
            _ = settings.monitors.orientationOverrides
            _ = settings.pointer.enabled
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.isObservingDisplayArrangementSettings = false
                self?.observeDisplayArrangementSettings()
                self?.reconcileDisplayArrangement()
            }
        }
    }
}

extension WMController {
    var displayArrangementConditions: DisplayArranger.Conditions? {
        guard !serviceLifecycleManager.isStoppingForUser, !serviceLifecycleManager.quitRequested else { return nil }
        let connected = serviceLifecycleManager.monitorConfiguration.currentMonitorsProvider()
        let managed = settings.monitors.managedDisplays(in: connected)
        return .init(
            isWanted: settings.monitors.arrangesAutomatically && displaySpacesMode != .disabled
                && accessibilityPermissionGranted && desiredEnabled,
            showsDisplaySettings: serviceLifecycleManager.showsDisplaySettings,
            warpsPointer: settings.pointer.enabled,
            managesEveryDisplay: managed.count == connected.count
                && serviceLifecycleManager.withheldDisplays.claimed.isEmpty,
            reachesEveryDisplay: workspaceManager.reachesEveryDisplay(managed),
            scrollingVertically: Set(managed.lazy.filter {
                self.settings.monitors.effectiveOrientation(for: $0) == .vertical
            }.compactMap(\.displayUUID))
        )
    }
}
