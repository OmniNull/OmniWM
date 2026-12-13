// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation

extension ShellProvider {
    func retirePackageGeneration(_ generation: ShellProviderLaunchGate.Generation) async {
        let ownsDeclaration = declaration?.launchGeneration == generation
        let ownsProcess = runningPackageGeneration == generation
        guard ownsDeclaration || ownsProcess else { return }
        if ownsDeclaration {
            stopExecutableWatches()
            lastReportedApproval = nil
            lastRejection = nil
        }
        if ownsProcess { retiringPackageGeneration = generation }
        perform(lifecycle.reconcile(nil))
        guard ownsProcess, let identity = lifecycle.identity, !finishPackageRetirement(identity) else { return }
        await withCheckedContinuation { retirementWaiters.append($0) }
    }

    func resumePackageGeneration(_ generation: ShellProviderLaunchGate.Generation) {
        guard let declaration, declaration.launchGeneration == generation else { return }
        refreshTrust(declaration)
    }

    func finishPackageRetirement(_ identity: ShellProviderIdentity) -> Bool {
        guard retiringPackageGeneration != nil, lifecycle.phase == .draining else { return false }
        discardOutput = true
        finishOutput(identity)
        finishDiagnostics(identity, now: DispatchTime.now().uptimeNanoseconds)
        finishDrain(identity)
        return true
    }

    func finishRetirement(_ generation: ShellProviderLaunchGate.Generation?) {
        let waiters = retirementWaiters
        retirementWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        if let declaration, declaration.launchGeneration != generation, lifecycle.configuration == nil {
            refreshTrust(declaration)
        }
    }
}
