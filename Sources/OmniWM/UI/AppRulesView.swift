// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct AppRulesView: View {
    let settings: SettingsStore
    let controller: WMController
    let editorState: AppRulesEditorState
    @Environment(SettingsNavigationModel.self) private var navigation
    @Environment(SettingsApps.self) private var apps: SettingsApps?
    @Environment(\.layoutDirection) private var layoutDirection
    @GestureState private var dragOriginWidth: CGFloat?
    @State private var editor: AppRuleEdit?
    @State private var inspecting = false
    @State private var searchText = ""

    private var context: SettingsControlContext {
        SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
    }

    private var scripts: [ConfigScriptRule] {
        controller.configScript?.acceptedRules ?? []
    }

    var body: some View {
        let index = AppRuleListIndex(rules: settings.appRules, scriptRules: scripts) { apps?.apps[$0.bundleId]?.name }
        return GeometryReader { geometry in
            let availableWidth = geometry.size.width
            let wide = availableWidth >= AppRulesSidebarSizing.wideLayoutThreshold
            let width = AppRulesSidebarSizing.clamped(editorState.sidebarWidth, availableWidth: availableWidth)
            HStack(alignment: .top, spacing: 0) {
                if wide || editor == nil {
                    AppRulesSidebar(
                        index: index, searchText: $searchText,
                        selected: editor?.selection, choose: select, add: { newRule() },
                        inspect: { inspecting = true }, fromFocus: fromFocus,
                        remove: { context.removeRule($0.id) }, move: context.moveRules
                    )
                    .frame(width: wide ? width : nil)
                }
                if wide { sidebarResizeHandle(width: width, availableWidth: availableWidth) }
                if let editor {
                    VStack(spacing: 10) {
                        if !wide {
                            Button("All Rules", systemImage: "chevron.left") { self.editor = nil }
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        AppRuleDetailView(editor: editor, context: context, remove: { context.removeRule($0.id) })
                            .id(ObjectIdentifier(editor))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, wide ? 8 : 0)
                }
            }
        }
        .padding(.horizontal, AppRulesSidebarSizing.inset)
        .padding(.bottom, 16)
        .onChange(of: navigation.visit, initial: true) {
            if editorState.requestedDraft != nil { showRequest() }
            else if let choice = AppRuleSelection.target(
                navigation.route.itemID,
                rules: settings.appRules,
                scripts: scripts
            ) {
                searchText = ""
                select(choice)
            } else if editor == nil { selectFirst() }
        }
        .onChange(of: editorState.requestedDraft?.id) { showRequest() }
        .onChange(of: settings.appRules) { syncSelection() }
        .onChange(of: scripts) { syncSelection() }
        .sheet(isPresented: $inspecting) {
            VStack(alignment: .trailing) {
                FocusedWindowInspectorView(controller: controller) { snapshot in
                    if let draft = AppRuleDraft.guided(from: snapshot) {
                        inspecting = false
                        newRule(draft)
                    }
                }
                Button("Done") { inspecting = false }.keyboardShortcut(.cancelAction)
            }
            .padding().frame(width: 510)
        }
    }

    private func select(_ choice: AppRuleSelection) {
        switch choice {
        case let .rule(id):
            if let rule = settings.appRules.first(where: { $0.id == id }) {
                editor = AppRuleEdit(rule: rule)
            }
        case let .script(id):
            if let item = scripts.first(where: { $0.rule.id == id }) {
                editor = AppRuleEdit(rule: item.rule, script: item)
            }
        }
    }

    private func selectFirst() {
        if let rule = settings.appRules.first { editor = AppRuleEdit(rule: rule) }
        else if let script = scripts.first { editor = AppRuleEdit(rule: script.rule, script: script) }
        else { editor = AppRuleEdit() }
    }

    private func syncSelection() {
        guard let choice = editor?.selection else {
            if let id = editor?.draft.id { select(.rule(id)) }
            return
        }
        switch choice {
        case let .rule(id):
            guard let rule = settings.appRules.first(where: { $0.id == id }) else {
                selectFirst()
                return
            }
            if editor?.saved != rule { editor = AppRuleEdit(rule: rule) }
        case let .script(id):
            guard let item = scripts.first(where: { $0.rule.id == id }) else {
                selectFirst()
                return
            }
            if editor?.script != item { editor = AppRuleEdit(rule: item.rule, script: item) }
        }
    }

    private func showRequest() {
        if let draft = editorState.requestedDraft {
            editorState.requestedDraft = nil
            newRule(draft)
        }
    }

    private func newRule(_ draft: AppRuleDraft = AppRuleDraft()) {
        searchText = ""
        let next = AppRuleEdit(new: draft)
        if draft.isValid { next.update(draft, in: context) }
        editor = next
    }

    private func fromFocus() {
        guard let snapshot = controller.focusedWindowDecisionDebugSnapshot(),
              let draft = AppRuleDraft.guided(from: snapshot)
        else {
            inspecting = true
            return
        }
        newRule(draft)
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
}

enum AppRulesSidebarSizing {
    static let minimum: CGFloat = 200
    static let inset: CGFloat = 20
    static let standard: CGFloat = 400
    static let handleWidth: CGFloat = 7
    static let minimumEditorWidth: CGFloat = 400
    static let wideLayoutThreshold: CGFloat = 760 - 2 * inset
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

struct FocusedWindowInspectorView: View {
    let controller: WMController
    let onCreateRuleFromSnapshot: (WindowDecisionDebugSnapshot) -> Void

    @State private var snapshot: WindowDecisionDebugSnapshot?
    @State private var isTroubleshootingExpanded = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Focused Window Inspector")
                        .font(.headline)
                    Spacer()
                    Button("Refresh") {
                        refreshSnapshot()
                    }
                }

                if let snapshot {
                    Button("New Rule from Focused Window") {
                        onCreateRuleFromSnapshot(snapshot)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(AppRuleDraft.guided(from: snapshot) == nil)

                    SettingsDisclosure("Window details", isExpanded: $isTroubleshootingExpanded) {
                        VStack(alignment: .leading, spacing: 8) {
                            ScrollView(.vertical) {
                                Text(snapshot.formattedDump())
                                    .font(.system(.caption, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .frame(minHeight: 140, maxHeight: 220)

                            Button("Copy Debug Dump") {
                                controller.copyDebugDump(snapshot)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else {
                    SettingsCaption("No focused window is available for inspection.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onAppear {
                refreshSnapshot()
            }
        }
    }

    private func refreshSnapshot() {
        snapshot = controller.focusedWindowDecisionDebugSnapshot()
    }
}
