// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import Foundation
import OmniWMIPC

@MainActor
struct WindowRuleReevaluation {
    let controller: WMController
    private(set) var context: WindowRuleReevaluationContext
    private let stillWantsExplicitApply: (() -> Bool)?
    private let script: ConfigScriptRuleApplyAuthorization?
    private let scriptRetryOwner: ConfigScriptRuleApplyOwner?
    private let epochSeq: UInt64
    private let epochDomains: InvalidationDomain = [.workspace, .layout, .focus, .fullscreen]
    private var liveWindowsByToken: [WindowToken: AXWindowRef] = [:]
    private var topLevelInventoryTokens: Set<WindowToken> = []
    private var tokensToReevaluate: Set<WindowToken> = []
    private var resolvedAnyTarget = false
    private var relayoutNeeded = false
    private var ruleRelayoutNeeded = false
    private var cancelledDisplacedFocus = false
    private var evaluatedAnyWindow = false
    private var affectedWorkspaceIds: Set<WorkspaceDescriptor.ID> = []

    struct Evidence {
        var windowInfo: WindowServerInfo?
        var facts: AXWindowService.CollectedFacts?
    }

    init(
        controller: WMController,
        context: WindowRuleReevaluationContext,
        stillWantsExplicitApply: (() -> Bool)?,
        script: ConfigScriptRuleApplyAuthorization?,
        scriptRetryOwner: ConfigScriptRuleApplyOwner?
    ) {
        self.controller = controller
        self.context = context
        self.stillWantsExplicitApply = stillWantsExplicitApply
        self.script = script
        self.scriptRetryOwner = scriptRetryOwner
        epochSeq = controller.workspaceManager.worldSeq
    }

    private var nativeEpochIsCurrent: Bool {
        !Task.isCancelled && controller.workspaceManager.isSeqEpochCurrent(epochSeq, domains: epochDomains)
    }

    private var isCurrent: Bool {
        nativeEpochIsCurrent && script?.owner.refusal(in: controller) == nil
    }

    private func outcome(stale: Bool) -> WindowRuleReevaluationOutcome {
        WindowRuleReevaluationOutcome(
            resolvedAnyTarget: resolvedAnyTarget,
            evaluatedAnyWindow: stale ? false : evaluatedAnyWindow,
            relayoutNeeded: stale ? false : relayoutNeeded,
            stale: stale
        )
    }

    mutating func run(
        for targets: Set<WindowRuleReevaluationTarget>,
        didApply: (borrowing WMController.WindowDecisionEvaluation) -> Void
    ) async -> WindowRuleReevaluationOutcome {
        guard script == nil || isCurrent else { return outcome(stale: true) }
        let pidTargets = collectDirectTargets(targets)
        guard await collectPIDTargets(pidTargets), nativeEpochIsCurrent else { return outcome(stale: true) }
        guard !tokensToReevaluate.isEmpty else { return outcome(stale: false) }
        var evidence = await batchedWindowServerInfo(for: tokensToReevaluate)
        guard isCurrent else { return outcome(stale: true) }
        if context == .automatic, !(await prepareAutomaticFacts(into: &evidence)) {
            return outcome(stale: true)
        }
        if context == .explicitRuleApply, stillWantsExplicitApply?() == false {
            context = .automatic
        }
        applyPreparedTargets(evidence, didApply: didApply)
        return outcome(stale: false)
    }

    private mutating func prepareAutomaticFacts(into evidence: inout [WindowToken: Evidence]?) async -> Bool {
        guard evidence != nil else { return true }
        for token in tokensToReevaluate {
            guard let entry = controller.workspaceManager.entry(for: token),
                  entry.target.hostedMetadata == nil, let current = entry.axRef,
                  let ref = liveWindowsByToken[token], sameAXWindowIdentity(current, ref),
                  let worker = AppAXContextRegistry.contexts[token.pid]?.axThread
            else { continue }
            let app = controller.resolvedAppInfo(for: token.pid)
            let policy = app?.activationPolicy
            let bundleId = app?.bundleId
            let needsTitle = controller.windowRuleEngine.requiresTitle(for: bundleId, appName: app?.name)
            let read = controller.axEventHandler.ruleReevaluation.readWindowFacts
            do {
                let facts = try await worker.runInLoop { _ in
                    read(ref, policy, bundleId, needsTitle)
                }
                evidence?[token, default: Evidence()].facts = facts
            } catch {
                guard isCurrent else { return false }
                DiagnosticsEventRecorder.shared.recordLifecycle(name: "rules.windowFacts.failed")
                tokensToReevaluate.remove(token)
                continue
            }
            guard isCurrent, AppAXContextRegistry.contexts[token.pid]?.axThread === worker,
                  let bound = controller.workspaceManager.entry(for: token)?.axRef,
                  sameAXWindowIdentity(ref, bound)
            else { return false }
        }
        return true
    }

    private mutating func prepareWindow(
        _ token: WindowToken,
        evidence: Evidence?,
        windowServerLookupAttempted: Bool
    ) -> RuleReevaluationWindow? {
        let existingEntry = controller.workspaceManager.entry(for: token)
        guard existingEntry?.target.hostedMetadata == nil else { return nil }
        guard let axRef = liveWindowsByToken[token] ?? existingEntry?.axRef else { return nil }
        let isTracked = existingEntry?.token != nil
        if !isTracked, controller.axEventHandler.isExternallyHeld(
            token, axRef: axRef, frame: evidence?.windowInfo?.frame
        ) { return nil }
        let createPlacementContext = isTracked
            ? nil : controller.axEventHandler.pendingCreatePlacementContext(for: token.windowId)
        let placementOrigin: WorkspacePlacementOrigin = createPlacementContext == nil ? .discovery : .liveCreate

        evaluatedAnyWindow = true
        let (evaluation, scratchpadRelease) = evaluate(
            token, axRef: axRef, isTracked: isTracked,
            evidence: evidence, windowServerLookupAttempted: windowServerLookupAttempted
        )
        let ruleEffects = evaluation.decision.disposition == .undecided
            ? existingEntry?.ruleEffects ?? evaluation.decision.ruleEffects
            : evaluation.decision.ruleEffects
        let admissionHints = evaluation.decision.disposition == .undecided
            ? existingEntry?.admissionHints ?? evaluation.decision.admissionHints
            : evaluation.decision.admissionHints

        guard let decidedMode = controller.trackedModePreservingAutomaticFallbackState(
            decision: evaluation.decision,
            existingEntry: existingEntry,
            context: context
        ) else {
            reject(token, existingEntry: existingEntry, evaluation: evaluation)
            return nil
        }
        let scratchpadAdmission = isTracked
            ? nil : controller.scratchpadAdmission(for: evaluation, requestedMode: decidedMode)
        guard let admission = controller.resolveWindowAdmission(
            evaluation: evaluation,
            axRef: axRef,
            requestedMode: scratchpadAdmission == nil ? decidedMode : .floating,
            existingMode: existingEntry?.mode
        ) else {
            _ = scratchpadRelease.map(controller.cancelScratchpadMemberRelease)
            controller.axEventHandler.scheduleGeometryAdmissionRetry(
                token: token, axRef: axRef, existingEntry: existingEntry,
                placementOrigin: placementOrigin, ruleAuthority: retryAuthority
            )
            return nil
        }
        return RuleReevaluationWindow(
            token: token, axRef: axRef, existingEntry: existingEntry,
            evaluation: evaluation, ruleEffects: ruleEffects, admissionHints: admissionHints,
            admission: admission, placementOrigin: placementOrigin, scratchpadRelease: scratchpadRelease,
            createPlacementContext: createPlacementContext, scratchpadAdmission: scratchpadAdmission
        )
    }

    private mutating func reject(
        _ token: WindowToken,
        existingEntry: WindowState?,
        evaluation: WMController.WindowDecisionEvaluation
    ) {
        controller.axEventHandler.cancelTrackedTilingPromotionRetry(windowId: token.windowId)
        if let existingEntry {
            affectedWorkspaceIds.insert(existingEntry.workspaceId)
            controller.axEventHandler.retireManagedWindowAfterDecisionRejection(existingEntry)
            relayoutNeeded = true
        } else if evaluation.decision.disposition != .undecided {
            controller.axEventHandler.discardCreatePlacementContext(for: token.windowId)
        }
    }
}

extension WindowRuleReevaluation {
    private mutating func apply(_ window: RuleReevaluationWindow) {
        let candidate = ManagedReplacementCandidateFacts(
            bundleId: window.evaluation.facts.ax.bundleId,
            mode: window.replacementMode,
            facts: window.evaluation.facts
        )
        let structuralMatch = window.existingEntry == nil
            ? controller.axEventHandler.structuralReplacementMatch(
                token: window.token,
                candidate: candidate
            )
            : nil
        let workspaceId = workspaceForReevaluatedWindow(window, structuralMatch: structuralMatch)

        if window.existingEntry == nil,
           let windowId = UInt32(exactly: window.token.windowId),
           let structuralMatch,
           controller.axEventHandler.rekeyStructuralManagedReplacement(
               match: structuralMatch,
               identity: .init(
                   token: window.token,
                   axRef: window.axRef
               ),
               windowId: windowId,
               candidate: candidate,
               readOnlyAdmissionFrame: window.admission.readOnlyFrame,
               admissionHints: window.admissionHints
           )
        {
            affectedWorkspaceIds.insert(workspaceId)
            relayoutNeeded = true
            ruleRelayoutNeeded = true
            return
        }

        if let scratchpadRelease = window.scratchpadRelease {
            controller.completeScratchpadMemberRelease(scratchpadRelease)
        }
        let arrival = scratchpadArrival(for: window)
        admitIfNeeded(window, workspaceId: workspaceId)
        updateTracking(window)
        updateGeometry(window, workspaceId: workspaceId)
        updateReplacementMetadata(window)
        applyScratchpadDestination(window, arrival: arrival)
        finishApplication(window, workspaceId: workspaceId)
    }

    private func workspaceForReevaluatedWindow(
        _ window: RuleReevaluationWindow,
        structuralMatch: AXEventHandler.StructuralReplacementMatch?
    ) -> WorkspaceDescriptor.ID {
        controller.resolvedWorkspacePlacement(
            for: window.evaluation,
            axRef: window.axRef,
            existingEntry: window.existingEntry,
            structuralReplacementWorkspaceId: structuralMatch?.workspaceId,
            placementMode: window.mode,
            placementContext: WorkspacePlacementContext(
                origin: window.placementOrigin,
                createPlacementContext: window.createPlacementContext,
                fallbackWorkspaceId: controller.activeWorkspace()?.id,
                reevaluation: context
            )
        ).workspaceId
    }

    private mutating func admitIfNeeded(_ window: RuleReevaluationWindow, workspaceId: WorkspaceDescriptor.ID) {
        let shouldAdmit = window.existingEntry.map {
            LayoutRefreshController.shouldReadmitTrackedWindow(
                entry: $0,
                target: .init(
                    workspaceId: workspaceId,
                    mode: window.existingEntry?.mode ?? window.mode,
                    ruleEffects: window.ruleEffects
                ),
                shouldPreservePreFullscreenState: false,
                appFullscreen: false
            )
        } ?? true
        if shouldAdmit {
            let displacedFocusRequest: UInt64? = if let source = window.existingEntry?.workspaceId,
                                                    source != workspaceId,
                                                    let request = controller.intentLedger
                                                        .activeManagedRequest(for: window.token),
                                                    request.workspaceId == source
            {
                request.requestId
            } else {
                nil
            }
            _ = controller.workspaceManager.addWindow(
                window.axRef,
                pid: window.token.pid,
                windowId: window.token.windowId,
                to: workspaceId,
                mode: window.existingEntry?.mode ?? window.mode,
                ruleEffects: window.ruleEffects,
                admissionHints: window.admissionHints,
                lifetimeAuthority: WMController.ruleReevaluationLifetimeAuthority(
                    existing: window.existingEntry?.lifetimeAuthority,
                    observedInTopLevelInventory: topLevelInventoryTokens.contains(window.token)
                ),
                allowsNativeFocusAdoption: !window.evaluation.appFullscreen,
                managedReplacementMetadata: window.admissionMetadata(workspaceId: workspaceId)
            )
            if let displacedFocusRequest,
               controller.intentLedger.cancelManagedRequest(requestId: displacedFocusRequest) != nil
            {
                cancelledDisplacedFocus = true
                controller.scratchpadStacking.abortScratchpadStacking(matching: displacedFocusRequest)
            }
        }
    }

    private func updateTracking(_ window: RuleReevaluationWindow) {
        if window.existingEntry != nil {
            _ = controller.workspaceManager.updateAdmissionHints(
                window.admissionHints,
                for: window.token
            )
        }
        if window.existingEntry == nil {
            controller.axEventHandler.discardCreatePlacementContext(for: window.token.windowId)
        }
    }

    private func updateGeometry(_ window: RuleReevaluationWindow, workspaceId: WorkspaceDescriptor.ID) {
        if let oldMode = window.existingEntry?.mode, oldMode != window.mode {
            _ = controller.transitionWindowMode(
                for: window.token,
                to: window.mode,
                preferredMonitor: controller.workspaceManager.monitor(for: workspaceId),
                observedFrame: window.admission.geometry?.frame
            )
        } else if window.mode == .floating {
            controller.seedFloatingGeometryIfNeeded(
                for: window.token,
                preferredMonitor: controller.workspaceManager.monitor(for: workspaceId),
                observedFrame: window.admission.geometry?.frame
            )
        }
    }

    private func updateReplacementMetadata(_ window: RuleReevaluationWindow) {
        if let updatedEntry = controller.workspaceManager.entry(for: window.token) {
            _ = controller.workspaceManager.setManagedReplacementMetadata(
                window.updatedMetadata(for: updatedEntry), for: window.token
            )
        }
    }

    private mutating func finishApplication(_ window: RuleReevaluationWindow, workspaceId: WorkspaceDescriptor.ID) {
        if window.existingEntry == nil
            || (window.existingEntry?.ruleEffects ?? .none) != window.ruleEffects
            || window.existingEntry?.workspaceId != workspaceId
            || window.existingEntry?.mode != window.mode
        {
            if let oldWorkspaceId = window.existingEntry?.workspaceId {
                affectedWorkspaceIds.insert(oldWorkspaceId)
            }
            affectedWorkspaceIds.insert(workspaceId)
            relayoutNeeded = true
            ruleRelayoutNeeded = true
        }
        if controller.workspaceManager.entry(for: window.token) != nil,
           let windowId = UInt32(exactly: window.token.windowId)
        {
            controller.axEventHandler.finishRuleReevaluationAfterTracking(
                windowId: windowId,
                wasNewlyManaged: window.existingEntry == nil
            )
        }
    }
}

extension WindowRuleReevaluation {
    private mutating func applyPreparedTargets(
        _ evidence: [WindowToken: Evidence]?,
        didApply: (borrowing WMController.WindowDecisionEvaluation) -> Void
    ) {
        let queue = script?.cause == nil ? nil : script?.owner.currentQueue(in: controller)
        if let queue, let cause = script?.cause { queue.feedback.begin(cause, controller: controller) }
        defer { queue?.feedback.end(controller: controller) }
        for token in tokensToReevaluate.sorted(by: {
            if $0.pid == $1.pid { return $0.windowId < $1.windowId }
            return $0.pid < $1.pid
        }) {
            guard let window = prepareWindow(
                token, evidence: evidence?[token],
                windowServerLookupAttempted: evidence != nil
            ) else { continue }
            apply(window)
            if context == .explicitRuleApply { didApply(window.evaluation) }
        }
        finish()
    }

    private func finish() {
        controller.workspaceManager.promoteLifetimeAuthorityForObservedTopLevelWindows(topLevelInventoryTokens)

        let evaluatedPIDs = Set(tokensToReevaluate.map(\.pid))
        controller.axManager.bindManagedWindows(
            controller.workspaceManager.allEntries().filter { evaluatedPIDs.contains($0.pid) }
        )

        if ruleRelayoutNeeded {
            controller.layoutRefreshController.requestRelayout(
                reason: .windowRuleReevaluation,
                affectedWorkspaceIds: affectedWorkspaceIds
            )
        }
        // Moving a target can notify the session before its focus request is cancelled.
        if cancelledDisplacedFocus {
            controller.layoutRefreshController.workspaceSwipe.retryDeferredFocusIfNeeded()
        }
    }

    private var retryAuthority: WindowRuleRetryAuthority {
        guard context == .explicitRuleApply else { return .automatic }
        if let owner = script?.owner ?? scriptRetryOwner { return .script(owner) }
        return .explicitRuleApply
    }

    private mutating func collectDirectTargets(_ targets: Set<WindowRuleReevaluationTarget>) -> Set<pid_t> {
        var pidTargets: Set<pid_t> = []
        for target in targets {
            switch target {
            case let .window(token):
                let existingEntry = controller.workspaceManager.entry(for: token)
                if let axRef = existingEntry?.axRef ?? controller.axEventHandler.ruleReevaluation
                    .axWindowRefProvider(token)
                {
                    resolvedAnyTarget = true
                    tokensToReevaluate.insert(token)
                    liveWindowsByToken[token] = axRef
                } else if existingEntry != nil {
                    resolvedAnyTarget = true
                    tokensToReevaluate.insert(token)
                }
            case let .pid(pid):
                pidTargets.insert(pid)
            }
        }

        return pidTargets
    }

    private mutating func collectPIDTargets(_ pidTargets: Set<pid_t>) async -> Bool {
        for pid in pidTargets {
            let managedEntries = controller.workspaceManager.entries(forPid: pid)
            if !managedEntries.isEmpty {
                resolvedAnyTarget = true
            }
            let inventory: [AXWindowRef]? = if let provider = controller.axEventHandler.ruleReevaluation
                .pidInventoryForTests
            {
                await provider(pid)
            } else if let app = NSRunningApplication(processIdentifier: pid) {
                await controller.axManager.windowsForApp(app)
            } else {
                nil
            }
            if let inventory {
                guard isCurrent
                else {
                    return false
                }
                if !inventory.isEmpty {
                    resolvedAnyTarget = true
                }
                for axRef in inventory {
                    let token = WindowToken(pid: pid, windowId: axRef.windowId)
                    tokensToReevaluate.insert(token)
                    liveWindowsByToken[token] = axRef
                    topLevelInventoryTokens.insert(token)
                }
            }

            for entry in managedEntries {
                tokensToReevaluate.insert(entry.token)
            }
        }

        return true
    }

    private func batchedWindowServerInfo(
        for tokens: Set<WindowToken>
    ) async -> [WindowToken: Evidence]? {
        let windowIds = Set(tokens.compactMap { UInt32(exactly: $0.windowId) })
        guard !windowIds.isEmpty else { return nil }
        let infoByWindowId: [UInt32: WindowServerInfo]
        do {
            infoByWindowId = try await controller.axEventHandler.resolveWindowInfo(windowIds)
        } catch {
            DiagnosticsEventRecorder.shared.recordLifecycle(name: "rules.windowQuery.failed")
            return [:]
        }
        return tokens.reduce(into: [:]) { result, token in
            guard let windowId = UInt32(exactly: token.windowId),
                  let info = WMController.exactWindowServerInfo(infoByWindowId[windowId], for: token)
            else {
                return
            }
            result[token] = Evidence(windowInfo: info)
        }
    }
}
