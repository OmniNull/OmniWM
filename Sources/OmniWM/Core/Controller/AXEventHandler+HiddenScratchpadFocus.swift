// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

struct NativeFocusHolder {
    var pid: pid_t?
    var token: WindowToken?
}

extension AXEventHandler {
    func noteNativeActivation(pid: pid_t) {
        guard latestNativeActivationPID != pid else { return }
        previousFocusHolder = currentFocusHolder
        latestNativeActivationPID = pid
    }

    func settleFocusOnHiddenScratchpad(
        _ entry: WindowState,
        facts: ActivationFacts,
        controller: WMController
    ) -> Bool {
        guard entry.hiddenState?.isScratchpad == true else { return false }
        guard facts.origin == .external || facts.origin == .appTerminationProbe else { return true }
        let manager = controller.workspaceManager
        let holder = facts.source == .focusedWindowChanged ? currentFocusHolder : previousFocusHolder
        let holderEnded = holder.pid.map(applicationIsTerminatedProvider) ?? false
        let holderIsGone = holder.token.map { !windowIsOnScreenProvider($0.windowId) } ?? holderEnded
        if !holderIsGone, !answersOwnRequest(for: entry.token, controller: controller),
           revealOnRequest(entry.token, controller: controller)
        {
            return true
        }
        var excluded: Set<WindowToken> = [entry.token]
        if holderEnded, let pid = holder.pid {
            excluded.formUnion(manager.entries(forPid: pid).lazy.map(\.token))
        } else if holderIsGone, let token = holder.token {
            excluded.insert(token)
        }
        returnFocus(excluding: excluded, controller: controller)
        return true
    }

    private func revealOnRequest(_ token: WindowToken, controller: WMController) -> Bool {
        guard let index = controller.workspaceManager.scratchpadIndex(for: token) else { return false }
        let focusGeneration = controller.intentLedger.focusIssuanceGeneration
        let focusOwner = controller.workspaceManager.nativeFocusOwner
        return controller.revealScratchpadWindow(token, index: index, on: nil) { [weak self, weak controller] in
            guard let self, let controller,
                  controller.intentLedger.focusIssuanceGeneration == focusGeneration,
                  controller.workspaceManager.nativeFocusOwner == focusOwner
            else { return }
            returnFocus(excluding: [token], controller: controller)
        } == .executed
    }

    private func returnFocus(excluding tokens: Set<WindowToken>, controller: WMController) {
        guard controller.intentLedger.activeManagedRequest == nil,
              let target = controller.scratchpadTarget()
        else { return }
        controller.recoverFocusAfterScratchpadHide(
            in: target.workspaceId,
            excluding: tokens,
            on: target.monitor.id,
            takesKeyboard: true
        )
    }

    private var currentFocusHolder: NativeFocusHolder {
        let manager = controller?.workspaceManager
        return NativeFocusHolder(
            pid: latestNativeActivationPID,
            token: manager?.nativeManagedFocusToken
                ?? manager?.externalFocusToken
                ?? manager?.activeNativeFullscreenFocusOwnerToken
        )
    }

    private func answersOwnRequest(for token: WindowToken, controller: WMController) -> Bool {
        switch controller.intentLedger.classifyFocusObservation(token: token) {
        case .external: false
        case .echoOf: true
        case let .lateEcho(intent): intent.phase != .confirmed
        }
    }
}
