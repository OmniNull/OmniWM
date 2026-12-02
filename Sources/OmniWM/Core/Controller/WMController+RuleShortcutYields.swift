// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit

extension WMController {
    func reloadRuleShortcutYields() {
        let hadRules = !windowRuleEngine.shortcutYields.isEmpty
        let capacity = windowRuleEngine.shortcutYields.rebuild(
            from: windowRuleEngine.shortcutMatchers,
            hyperMask: settings.hyperKeyModifiers.carbonMask
        )
        guard capacity != 0 else {
            if hadRules {
                workspaceManager.onRuleShortcutFactsChanged = nil
                hotkeys.setRuleShortcutChords([])
            }
            return
        }

        hotkeys.reserveRuleShortcutChords(capacity)
        if workspaceManager.onRuleShortcutFactsChanged == nil {
            workspaceManager.onRuleShortcutFactsChanged = { [weak self] token in
                guard let self, updateRuleShortcutYields(for: token),
                      token == workspaceManager.nativeManagedFocusToken else { return }
                refreshFocusedRuleShortcutYield(for: token)
            }
        }
        workspaceManager.windowQueries.forEachToken { token in
            let name = ruleShortcutNameForReload(token)
            _ = updateRuleShortcutYields(for: token, reloadName: name)
        }
        refreshFocusedRuleShortcutYield(for: workspaceManager.nativeManagedFocusToken)
    }

    func refreshFocusedRuleShortcutYield(for token: WindowToken?) {
        guard !windowRuleEngine.shortcutYields.isEmpty else { return }
        windowRuleEngine.shortcutYields.apply(for: token, to: hotkeys)
    }

    private func ruleShortcutNameForReload(_ token: WindowToken) -> String? {
        guard windowRuleEngine.shortcutYields.needsAppNames,
              !windowRuleEngine.shortcutYields.hasAppName(for: token),
              !appInfoCache.hasCachedInfo(for: token.pid),
              workspaceManager.withEntry(token, { $0.target.hostedMetadata == nil }) == true else { return nil }
        return NSRunningApplication(processIdentifier: token.pid)?.localizedName
    }

    private func updateRuleShortcutYields(for token: WindowToken, reloadName: String? = nil) -> Bool {
        let changed = workspaceManager.withEntry(token) { entry -> Bool in
            guard entry.target.hostedMetadata == nil else { return false }
            let metadata = entry.managedReplacementMetadata
            let title = metadata?.title ?? UInt32(exactly: token.windowId).flatMap(AXWindowService.cachedTitle)
            var changed = false
            appInfoCache.withCachedIdentity(for: token.pid) { bundleId, appName in
                changed = windowRuleEngine.shortcutYields.update(
                    for: token, app: (metadata?.bundleId ?? bundleId, appName ?? reloadName), title: title,
                    role: metadata?.role, subrole: metadata?.subrole
                )
            }
            return changed
        }
        return changed ?? windowRuleEngine.shortcutYields.remove(token)
    }
}
