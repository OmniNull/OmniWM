// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct AppRulesView: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    let editorState: AppRulesEditorState

    @State private var selectedRuleId: AppRule.ID?
    @State private var addDraft: AppRuleDraft?
    @State private var pendingDeleteRule: AppRule?
    @State private var searchText = ""
    @State private var pendingSelection: AppRule.ID?
    @State private var pendingDraft: AppRuleDraft?
    @State private var isConfirmingDiscard = false
    @GestureState private var dragOriginWidth: CGFloat?
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = geometry.size.width
            let wide = availableWidth >= AppRulesSidebarSizing.wideLayoutThreshold
            let sidebarWidth = AppRulesSidebarSizing.clamped(editorState.sidebarWidth, availableWidth: availableWidth)
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                sidebar
                    .frame(width: wide ? sidebarWidth : nil)
                    .frame(maxHeight: wide ? .infinity : selectedRuleId == nil ? 220 : 0)
                    .clipped()
                if wide {
                    sidebarResizeHandle(width: sidebarWidth, availableWidth: availableWidth)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if !wide, selectedRuleId != nil {
                        Button("All Rules", systemImage: "chevron.left") { selectionBinding.wrappedValue = nil }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                    }
                    detailColumn
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
        }
        .sheet(item: $addDraft, content: addSheet)
        .onAppear(perform: presentRequestedDraft)
        .onChange(of: editorState.requestedDraft?.id) { _, _ in presentRequestedDraft() }
        .confirmationDialog(
            "Delete app rule?",
            isPresented: isConfirmingDelete,
            presenting: pendingDeleteRule
        ) { rule in
            Button("Delete Rule", role: .destructive) {
                deleteRule(rule)
            }
            Button("Cancel", role: .cancel) {}
        } message: { rule in
            Text("Delete the rule for \(rule.displayLabel)?")
        }
        .confirmationDialog(
            "Discard unsaved changes?",
            isPresented: $isConfirmingDiscard
        ) {
            Button("Discard Changes", role: .destructive) {
                editorState.isDirty = false
                if let pendingDraft {
                    selectedRuleId = nil
                    addDraft = pendingDraft
                    self.pendingDraft = nil
                } else {
                    selectedRuleId = pendingSelection
                }
            }
            Button("Cancel", role: .cancel) { pendingDraft = nil }
        } message: {
            Text("You have unsaved changes to this app rule.")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var selectionBinding: Binding<AppRule.ID?> {
        Binding(
            get: { selectedRuleId },
            set: { newValue in
                if editorState.isDirty {
                    pendingSelection = newValue
                    isConfirmingDiscard = true
                } else {
                    selectedRuleId = newValue
                }
            }
        )
    }

    private var sidebar: some View {
        AppRulesSidebar(
            rules: settings.appRules,
            scriptRules: controller.configScript?.acceptedRules ?? [],
            searchText: $searchText,
            selection: selectionBinding,
            onAdd: { presentNewRule() },
            onDelete: { pendingDeleteRule = $0 },
            onMove: moveHandler
        )
    }

    private func sidebarResizeHandle(width: CGFloat, availableWidth: CGFloat) -> some View {
        let step = AppRulesSidebarSizing.keyboardStep
        return Divider()
            .frame(width: AppRulesSidebarSizing.handleWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($dragOriginWidth) { value, origin, _ in
                        let start = origin ?? width
                        origin = start
                        editorState.sidebarWidth = AppRulesSidebarSizing.resized(
                            from: start,
                            dividerOffset: value.translation.width,
                            layoutDirection: layoutDirection,
                            availableWidth: availableWidth
                        )
                    }
            )
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                editorState.sidebarWidth = AppRulesSidebarSizing.resized(
                    from: width,
                    dividerOffset: press.key == .rightArrow ? step : -step,
                    layoutDirection: layoutDirection,
                    availableWidth: availableWidth
                )
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel("Rule list width")
            .accessibilityValue("\(Int(width.rounded())) pt")
            .accessibilityAdjustableAction { direction in
                let delta: CGFloat = switch direction {
                case .increment: step
                case .decrement: -step
                @unknown default: 0
                }
                editorState.sidebarWidth = AppRulesSidebarSizing.clamped(width + delta, availableWidth: availableWidth)
            }
    }

    @ViewBuilder private var detailColumn: some View {
        if let ruleId = selectedRuleId,
           let ruleIndex = settings.appRules.firstIndex(where: { $0.id == ruleId })
        {
            AppRuleDetailView(
                rule: $settings.appRules[ruleIndex],
                workspaceNames: workspaceNames,
                controller: controller,
                editorState: editorState,
                onCreateRuleFromSnapshot: presentNewRule(from:),
                onDelete: { pendingDeleteRule = settings.appRules[ruleIndex] }
            )
            .id(ruleId)
        } else {
            AppRulesEmptyState(
                controller: controller,
                onAdd: { presentNewRule() },
                onCreateRuleFromSnapshot: presentNewRule(from:)
            )
        }
    }

    private func addSheet(_ draft: AppRuleDraft) -> AppRuleAddSheet {
        AppRuleAddSheet(
            initialDraft: draft,
            workspaceNames: workspaceNames,
            controller: controller,
            onSave: { newRule in
                settings.appRules.append(newRule)
                controller.updateAppRules()
                selectedRuleId = newRule.id
                addDraft = nil
            },
            onCancel: { addDraft = nil }
        )
    }

    private var workspaceNames: [String] {
        settings.workspaces.configurations.map(\.name)
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var moveHandler: ((IndexSet, Int) -> Void)? {
        guard !isSearching else { return nil }
        return { source, destination in
            settings.appRules.move(fromOffsets: source, toOffset: destination)
            controller.updateAppRules()
        }
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(
            get: { pendingDeleteRule != nil },
            set: { isPresented in
                if !isPresented {
                    pendingDeleteRule = nil
                }
            }
        )
    }

    private func deleteRule(_ rule: AppRule) {
        settings.appRules.removeAll { $0.id == rule.id }
        controller.updateAppRules()
        if selectedRuleId == rule.id {
            selectedRuleId = nil
        }
    }

    private func presentRequestedDraft() {
        guard let draft = editorState.requestedDraft else { return }
        editorState.requestedDraft = nil
        selectedRuleId = nil
        presentNewRule(draft)
    }

    private func presentNewRule(_ draft: AppRuleDraft = AppRuleDraft()) {
        if editorState.isDirty {
            pendingDraft = draft
            isConfirmingDiscard = true
        } else {
            addDraft = draft
        }
    }

    private func presentNewRule(from snapshot: WindowDecisionDebugSnapshot) {
        guard let draft = AppRuleDraft.guided(from: snapshot) else { return }
        presentNewRule(draft)
    }
}

struct AppRulesSidebar: View {
    let rules: [AppRule]
    let scriptRules: [ConfigScriptRule]
    @Binding var searchText: String
    @Binding var selection: AppRule.ID?
    let onAdd: () -> Void
    let onDelete: (AppRule) -> Void
    let onMove: ((IndexSet, Int) -> Void)?

    var body: some View {
        let rows = AppRulesSidebarRows(rules: rules, scriptRules: scriptRules, search: searchText)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Filter rules", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            List(selection: $selection) {
                if !rows.rules.isEmpty {
                    Section {
                        ForEach(rows.rules) { rule in
                            AppRuleSidebarRow(rule: rule)
                                .settingsField(.appRules, row: rule.id.uuidString)
                                .tag(rule.id)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        onDelete(rule)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                        .onMove(perform: onMove)

                        if rules.count > 1, onMove != nil {
                            Text(
                                "Each setting comes from the most specific matching rule that sets it; ties break by order — drag to reorder."
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .selectionDisabled()
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text(verbatim: SettingsFilePersistence.fileName)
                    }
                }
                if !rows.scriptRules.isEmpty {
                    Section("Script Rules") {
                        ForEach(rows.scriptRules, id: \.rule.id) { row in
                            let location = row.sourceLocation
                            VStack(alignment: .leading, spacing: 2) {
                                AppRuleSidebarRow(rule: row.rule)
                                Text(verbatim: location)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(location)
                                if rows.configuredIDs.contains(row.rule.id) {
                                    Text("Overridden by Settings")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .selectionDisabled()
                        }
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if rules.isEmpty, scriptRules.isEmpty {
                    ContentUnavailableView(
                        "No App Rules",
                        systemImage: "app.badge.checkmark",
                        description: Text("Add a rule to choose how an app’s windows are managed.")
                    )
                } else if rows.rules.isEmpty, rows.scriptRules.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            Divider()
            Button("Add Rule", systemImage: "plus", action: onAdd)
                .settingsField(.appRules)
                .padding(10)
        }
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .padding(12)
    }
}

struct AppRuleSidebarRow: View {
    let rule: AppRule

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.displayLabel)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(rule.displayLabel)

                HStack(spacing: 4) {
                    badges
                }
            }

            Spacer()

            Text(rule.specificity.formatted())
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .help(
                    "Match specificity \(rule.specificity) — for each setting, the most specific matching rule wins; ties break by list order"
                )
                .accessibilityLabel("Specificity \(rule.specificity)")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var badges: some View {
        switch rule.effectiveLayoutAction {
        case .float:
            RuleBadge(text: "Float", color: .blue, accessibilityLabel: "Floating")
        case .tile:
            RuleBadge(text: "Tile", color: .teal, accessibilityLabel: "Tiled")
        case .auto:
            EmptyView()
        }
        if let workspace = rule.assignToWorkspace {
            RuleBadge(
                text: "WS",
                color: .green,
                accessibilityLabel: "Assigned to workspace \(workspace)"
            )
        }
        if let slot = rule.validScratchpad {
            RuleBadge(
                text: "SP \(slot.rawValue)",
                color: .mint,
                accessibilityLabel: "Joins scratchpad \(slot.rawValue)"
            )
        } else if rule.scratchpad != nil {
            RuleBadge(
                text: "Scratchpad invalid",
                color: .red,
                accessibilityLabel: "Invalid scratchpad"
            )
        }
        if let width = rule.validInitialContainerPrimarySpan {
            let percent = AppRulePrimarySpanPercent.displayText(for: width)
            RuleBadge(
                text: "Primary \(percent)%",
                color: .indigo,
                accessibilityLabel: "Initial Niri container primary span \(percent) percent"
            )
        } else if rule.initialContainerPrimarySpan != nil {
            RuleBadge(
                text: "Primary invalid",
                color: .red,
                accessibilityLabel: "Invalid initial Niri container primary span"
            )
        }
        if rule.minWidth != nil || rule.minHeight != nil {
            RuleBadge(
                text: "Size",
                color: .orange,
                accessibilityLabel: "Minimum size set"
            )
        }
        if rule.hasAdvancedMatchers {
            RuleBadge(
                text: "Advanced",
                color: .purple,
                accessibilityLabel: "Advanced matchers"
            )
        }
    }
}

struct AppRulesEmptyState: View {
    let controller: WMController
    let onAdd: () -> Void
    let onCreateRuleFromSnapshot: (WindowDecisionDebugSnapshot) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ContentUnavailableView {
                    Label("No App Rule Selected", systemImage: "app.badge.checkmark")
                } description: {
                    Text("Select a rule from the sidebar to edit it, or add a new rule to get started.")
                } actions: {
                    Button("Add Rule", action: onAdd)
                        .buttonStyle(.borderedProminent)
                }

                FocusedWindowInspectorView(
                    controller: controller,
                    onCreateRuleFromSnapshot: onCreateRuleFromSnapshot
                )
                .frame(maxWidth: 560)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct RuleBadge: View {
    let text: String
    let color: Color
    var accessibilityLabel: String?

    var body: some View {
        Text(text)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.2))
            .foregroundStyle(color)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityLabel(accessibilityLabel ?? text)
    }
}

enum AppRulesSidebarSizing {
    static let minimum: CGFloat = 200
    static let standard: CGFloat = 230
    static let handleWidth: CGFloat = 7
    static let minimumEditorWidth: CGFloat = 400
    static let wideLayoutThreshold: CGFloat = 760
    static let keyboardStep: CGFloat = 20

    static func clamped(_ width: CGFloat, availableWidth: CGFloat) -> CGFloat {
        let maximum = max(minimum, availableWidth - handleWidth - minimumEditorWidth)
        return min(max(width, minimum), maximum)
    }

    static func resized(
        from origin: CGFloat,
        dividerOffset: CGFloat,
        layoutDirection: LayoutDirection,
        availableWidth: CGFloat
    ) -> CGFloat {
        let growth = layoutDirection == .rightToLeft ? -dividerOffset : dividerOffset
        return clamped(origin + growth, availableWidth: availableWidth)
    }
}
