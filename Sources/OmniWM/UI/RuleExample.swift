// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct RuleExample: View {
    let controller: WMController
    let rule: AppRule

    enum Check {
        case unavailable
        case result(WindowDecisionDebugSnapshot, matches: Bool, ties: [String])
    }

    @State private var lastCheck: Check?

    var body: some View {
        if rule.hasIdentifyingMatcher, rule.hasWindowManagementEffect, rule.effectiveLayoutAction != .ignore {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Window example", systemImage: "macwindow")
                        .font(.headline)
                        .foregroundStyle(SettingsTint.orange.color)
                    Spacer()
                    Button(lastCheck == nil ? "Check Open Window" : "Check Again") {
                        lastCheck = check()
                    }
                    .buttonStyle(.bordered)
                }
                switch lastCheck {
                case nil: EmptyView()
                case .unavailable:
                    Text("Couldn’t find a window to check. Open one in the app and try again.")
                        .foregroundStyle(.secondary)
                case let .result(snapshot, matches, ties):
                    Text(verbatim: snapshot.title ?? snapshot.appName ?? rule.displayLabel)
                        .lineLimit(1).truncationMode(.middle)
                    if !matches {
                        Text("This window doesn’t match the conditions.").foregroundStyle(.secondary)
                    }
                    Divider()
                    result(snapshot)
                    if !ties.isEmpty {
                        SettingsCaption("List order broke the tie for \(ties.formatted(.list(type: .and))).")
                    }
                }
            }
            .padding(SettingsPanel.padding)
            .settingsPanel(tint: .orange)
            .onChange(of: rule.id) { lastCheck = nil }
            .onChange(of: controller.settings.appRules) { lastCheck = nil }
            .onChange(of: controller.configScript?.acceptedRules) { lastCheck = nil }
        }
    }

    func check() -> Check {
        let rules = controller.windowRuleEngine.compiledUserRules
        guard let compiled = rules.first(where: { $0.rule.id == rule.id }),
              let token = candidate(for: compiled),
              let ref = controller.workspaceManager.entry(for: token)?.axRef
        else { return .unavailable }
        let evaluation = controller.evaluateWindowDisposition(axRef: ref, pid: token.pid)
        let facts = evaluation.facts
        guard facts.ax.attributeFetchSucceeded,
              compiled.matchesApp(bundleId: facts.ax.bundleId, appName: facts.appName)
        else { return .unavailable }
        return .result(
            controller.makeWindowDecisionDebugSnapshot(from: evaluation),
            matches: compiled.matches(facts), ties: Self.tieBreaks(in: evaluation, rules: rules)
        )
    }

    static func tieBreaks(
        in evaluation: WMController.WindowDecisionEvaluation,
        rules: [CompiledWindowRule]
    ) -> [String] {
        let winners = evaluation.decision.ruleProvenance
        guard rules.count > 1, winners != .none else { return [] }
        let eligibility = WindowEligibilityPolicy(
            hiddenTitleBarFullscreenButtonOptionalBundleIds: HiddenTitleBarRegistry.fullscreenButtonOptionalBundleIds,
            hiddenTitleBarNonStandardSubroleBundleIds: HiddenTitleBarRegistry.nonStandardSubroleBundleIds,
            inputMethodBundleIds: []
        ).eligibility(for: evaluation.facts, token: evaluation.token, appFullscreen: evaluation.appFullscreen)
        func eligibleMatch(_ candidate: CompiledWindowRule) -> Bool {
            if case .eligible = eligibility { return candidate.matches(evaluation.facts) }
            return candidate.explicitlyIncludesNonstandardSurface && candidate.matches(evaluation.facts)
        }
        var ties: [String] = []
        func check(_ id: UUID?, _ name: String, _ sets: (AppRule) -> Bool) {
            guard let id, let winner = rules.first(where: { $0.rule.id == id }) else { return }
            if rules.contains(where: {
                $0.specificity == winner.specificity && $0.order > winner.order && sets($0.rule) && eligibleMatch($0)
            }) {
                ties.append(name)
            }
        }
        check(winners.layout, "window layout") { $0.effectiveLayoutAction != .auto }
        check(winners.workspace ?? winners.scratchpad, "destination") {
            $0.assignedWorkspaceName != nil || $0.validScratchpad != nil
        }
        check(winners.minWidth, "minimum width") { $0.minWidth != nil }
        check(winners.minHeight, "minimum height") { $0.minHeight != nil }
        check(winners.initialContainerPrimarySpan, "new column size") { $0.validInitialContainerPrimarySpan != nil }
        check(winners.borderPlacement, "border placement") { $0.borderPlacement != nil }
        check(winners.exemptFromInactiveDimming, "dimming") { $0.exemptFromInactiveDimming == true }
        return ties
    }

    private func candidate(for compiled: CompiledWindowRule) -> WindowToken? {
        let identifiesApp = rule.hasBundleId || rule.appNameSubstring?.isEmpty == false
        var fallback: WindowToken?
        var match: WindowToken?
        controller.workspaceManager.windowQueries.forEachEntry(&match) { found, entry in
            guard found == nil, entry.axRef != nil else { return }
            let metadata = entry.managedReplacementMetadata
            let token = entry.token
            controller.appInfoCache.withCachedIdentity(for: token.pid) { bundleId, appName in
                let bundle = metadata?.bundleId ?? bundleId
                let title = metadata?.title ?? UInt32(exactly: token.windowId).flatMap(AXWindowService.cachedTitle)
                if compiled.matches(
                    bundleId: bundle, appName: appName, title: title, role: metadata?.role,
                    subrole: metadata?.subrole
                ) {
                    found = token
                } else if identifiesApp, fallback == nil, compiled.matchesApp(bundleId: bundle, appName: appName) {
                    fallback = token
                }
            }
        }
        return match ?? fallback
    }

    @ViewBuilder
    private func result(_ window: WindowDecisionDebugSnapshot) -> some View {
        let source = window.ruleProvenance
        switch window.disposition {
        case .managed: effect("Tile", source.layout, manual: window.source == .manualOverride)
        case .floating: effect("Float", source.layout, manual: window.source == .manualOverride)
        case .unmanaged: Text("OmniWM leaves this window alone.")
        case .undecided: Text("OmniWM hasn’t decided how to handle this window yet.")
        }
        if let name = window.workspaceName { effect("Assign to workspace \(name)", source.workspace) }
        if let slot = window.scratchpad { effect("Scratchpad \(slot)", source.scratchpad) }
        if let width = window.minWidth { effect("Minimum width \(width.formatted()) px", source.minWidth) }
        if let height = window.minHeight { effect("Minimum height \(height.formatted()) px", source.minHeight) }
        if let span = window.initialNiriContainerPrimarySpan {
            effect(
                "New column size \(AppRulePrimarySpanPercent.displayText(for: span))%",
                source.initialContainerPrimarySpan
            )
        }
        if let border = window.borderPlacement {
            effect(border == .above ? "Border above window" : "Border below window", source.borderPlacement)
        }
        if window.exemptFromInactiveDimming { effect("Keep bright", source.exemptFromInactiveDimming) }
    }

    private func effect(_ text: String, _ id: UUID?, manual: Bool = false) -> some View {
        let label = if id == rule.id { "This rule" }
        else if id != nil { "Another rule" }
        else if manual { "Manual override" }
        else { "Automatic" }
        return LabeledContent(text) {
            Text(label).foregroundStyle(id == rule.id ? SettingsTint.blue.color : .secondary)
        }
    }
}
