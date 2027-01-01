// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMExternalClaims

@MainActor
enum ClaimProviderIdentity {
    static let missingStatus =
        "External Claims is off in this copy. Run OmniWM.app so tools such as Agent Screen can recognize it."
    static let isCurrentProcessRecognized = isRecognized(NSRunningApplication.current.bundleIdentifier)

    static func isRecognized(_ bundleIdentifier: String?) -> Bool {
        bundleIdentifier == "com.barut.OmniWM" || bundleIdentifier == "com.barut.OmniWM.dev"
    }
}

extension ServiceLifecycleManager {
    private var wantsExternalClaims: Bool {
        guard let controller else { return false }
        return controller.hasStartedServices && controller.settings.externalClaimsEnabled
            && !quitRequested
    }

    func checkExternalClaimsAtLaunch() {
        guard claimsTransition == nil, externalClaims == nil else { return }
        claimsTransition = Task { [weak self] in
            let result = await Self.removeStaleClaimAdvertisement()
            guard let self else { return }
            if case let .failed(code) = result {
                controller?.externalClaimsStatus = "Could not clear stale External Claims data (error \(code))."
            }
            await reconcileExternalClaims()
        }
    }

    @concurrent
    private static func removeStaleClaimAdvertisement() async -> ClaimStaleCleanup {
        ClaimSession.removeStaleAdvertisement(root: URL(fileURLWithPath: ClaimPaths.live.root))
    }

    func updateExternalClaims() {
        guard claimsTransition == nil, needsClaimsTransition() else { return }
        claimsTransition = Task { [weak self] in
            await self?.reconcileExternalClaims()
        }
    }

    private func needsClaimsTransition() -> Bool {
        guard wantsExternalClaims else {
            if externalClaims != nil { return true }
            if let controller, let status = controller.externalClaimsStatus,
               status == ClaimProviderIdentity.missingStatus
            {
                controller.externalClaimsStatus = nil
            }
            return false
        }
        guard externalClaims == nil else { return false }
        guard ClaimProviderIdentity.isCurrentProcessRecognized else {
            if let controller, controller.externalClaimsStatus == nil {
                controller.externalClaimsStatus = ClaimProviderIdentity.missingStatus
            }
            return false
        }
        return true
    }

    private func reconcileExternalClaims() async {
        defer { claimsTransition = nil }
        while let controller, needsClaimsTransition() {
            if let active = externalClaims {
                controller.externalClaimsStatus = "Returning displays and windows…"
                await active.stop()
                externalClaims = nil
                controller.externalClaimsStatus = nil
            } else {
                let runtime = ExternalClaims(controller: controller)
                controller.externalClaimsStatus = "Preparing External Claims…"
                do {
                    try await runtime.start(root: URL(fileURLWithPath: ClaimPaths.live.root))
                    externalClaims = runtime
                    controller.externalClaimsStatus = nil
                } catch {
                    await runtime.stop()
                    guard wantsExternalClaims else {
                        controller.externalClaimsStatus = nil
                        continue
                    }
                    controller.externalClaimsStatus = Self.activationFailure(error)
                    return
                }
            }
        }
    }

    private static func activationFailure(_ error: Error) -> String {
        if error is ClaimSessionError { return "Another OmniWM instance is providing External Claims." }
        if let failure = error as? ClaimFileError {
            return "External Claims could not \(failure.operation) \(failure.path) (error \(failure.code))."
        }
        return "External Claims could not start. Toggle off and on to try again."
    }
}
