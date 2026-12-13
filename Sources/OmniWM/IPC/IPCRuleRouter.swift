// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Foundation
import OmniWMIPC

@MainActor
final class IPCRuleRouter {
    let controller: WMController
    private let sessionToken: String

    init(controller: WMController, sessionToken: String) {
        self.controller = controller
        self.sessionToken = sessionToken
    }

    func handle(_ request: IPCRuleRequest) async -> Result<IPCRulesQueryResult, IPCErrorCode> {
        controller.noteUserAction()
        switch request {
        case let .add(rule):
            return add(rule)
        case let .replace(id, rule):
            return replace(id: id, with: rule)
        case let .remove(id):
            return remove(id: id)
        case let .move(id, position):
            return move(id: id, to: position)
        case let .apply(target):
            return await apply(target)
        }
    }

    private func add(_ definition: IPCRuleDefinition) -> Result<IPCRulesQueryResult, IPCErrorCode> {
        guard IPCRuleValidator.validate(definition).isValid else {
            return .failure(.invalidArguments)
        }

        var rules = controller.settings.appRules
        rules.append(AppRule(definition: definition))
        controller.settings.appRules = rules
        controller.updateAppRules()
        return .success(currentRulesResult())
    }

    private func replace(id: String, with definition: IPCRuleDefinition) -> Result<IPCRulesQueryResult, IPCErrorCode> {
        guard IPCRuleValidator.validate(definition, hasShortcutPassThrough: true).isValid,
              let ruleId = UUID(uuidString: id)
        else {
            return .failure(.invalidArguments)
        }

        let hasEffect = IPCRuleValidator.effectError(for: definition) == nil
        var rules = controller.settings.appRules
        guard let index = rules.firstIndex(where: { $0.id == ruleId }) else {
            return .failure(hasEffect ? .notFound : .invalidArguments)
        }

        let passThrough = rules[index].passThrough
        guard hasEffect || !passThrough.isEmpty else { return .failure(.invalidArguments) }

        rules[index] = AppRule(definition: definition, id: ruleId, passThrough: passThrough)
        controller.settings.appRules = rules
        controller.updateAppRules()
        return .success(currentRulesResult())
    }

    private func remove(id: String) -> Result<IPCRulesQueryResult, IPCErrorCode> {
        guard let ruleId = UUID(uuidString: id) else {
            return .failure(.invalidArguments)
        }

        var rules = controller.settings.appRules
        guard let index = rules.firstIndex(where: { $0.id == ruleId }) else {
            return .failure(.notFound)
        }

        rules.remove(at: index)
        controller.settings.appRules = rules
        controller.updateAppRules()
        return .success(currentRulesResult())
    }

    private func move(id: String, to position: Int) -> Result<IPCRulesQueryResult, IPCErrorCode> {
        guard let ruleId = UUID(uuidString: id) else {
            return .failure(.invalidArguments)
        }

        var rules = controller.settings.appRules
        guard let currentIndex = rules.firstIndex(where: { $0.id == ruleId }) else {
            return .failure(.notFound)
        }
        guard position > 0, position <= rules.count else {
            return .failure(.invalidArguments)
        }

        let destinationIndex = position - 1
        let rule = rules.remove(at: currentIndex)
        rules.insert(rule, at: destinationIndex)
        controller.settings.appRules = rules
        controller.updateAppRules()
        return .success(currentRulesResult())
    }

    private func apply(_ target: IPCRuleApplyTarget) async -> Result<IPCRulesQueryResult, IPCErrorCode> {
        let reevaluationTargets: Set<WindowRuleReevaluationTarget>

        switch target {
        case .focused:
            guard let token = controller.focusedOrFrontmostWindowTokenForAutomation(
                preferFrontmostWhenExternalOrOwnedFocusActive: true
            ) else {
                return .failure(.notFound)
            }
            reevaluationTargets = [.window(token)]
        case let .window(windowId):
            switch IPCWindowOpaqueID.validate(windowId, expectingSessionToken: sessionToken) {
            case .invalid:
                return .failure(.invalidArguments)
            case .stale:
                return .failure(.staleWindowId)
            case let .valid(pid, windowId):
                reevaluationTargets = [.window(WindowToken(pid: pid, windowId: windowId))]
            }
        case let .pid(pid):
            guard pid > 0 else {
                return .failure(.invalidArguments)
            }
            guard !controller.workspaceManager.entries(forPid: pid_t(pid)).isEmpty else {
                return .failure(.notFound)
            }
            reevaluationTargets = [.pid(pid_t(pid))]
        }

        var suppressions: [IPCRuleLayoutSuppression] = []
        let outcome = await controller.reevaluateWindowRules(
            for: reevaluationTargets,
            context: .explicitRuleApply,
            didApply: { evaluation in
                guard let override = controller.suppressedRuleLayout(for: evaluation) else { return }
                suppressions.append(IPCRuleLayoutSuppression(
                    windowId: IPCWindowOpaqueID.encode(token: evaluation.token, sessionToken: sessionToken),
                    manualOverride: IPCManualWindowOverride(override: override)
                ))
            }
        )
        guard outcome.resolvedAnyTarget, outcome.evaluatedAnyWindow else {
            return .failure(.notFound)
        }

        let result = currentRulesResult()
        guard !suppressions.isEmpty else { return .success(result) }
        return .success(IPCRulesQueryResult(rules: result.rules, suppressedLayouts: suppressions))
    }

    private func currentRulesResult() -> IPCRulesQueryResult {
        IPCRuleProjection.result(
            settings: controller.settings,
            windowRuleEngine: controller.windowRuleEngine
        )
    }
}
