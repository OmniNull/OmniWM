// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

extension AppDelegate {
    func startOfferingDisplayArrangement(controller: WMController) {
        let notice = DisplayArrangementNoticeController(
            settings: controller.settings, ownedWindowRegistry: controller.ownedWindowRegistry
        )
        controller.serviceLifecycleManager.offerDisplayArrangement = { [weak self] desk in
            let isTaken = self?.welcomeWindowController.isVisible == true
                || self?.settingsConfigNoticeController?.issue != nil
            notice.offer(for: isTaken ? nil : desk)
        }
        controller.serviceLifecycleManager.reconcileDisplayArrangement()
    }
}
