// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct AppRulesSidebar: View {
    let index: AppRuleListIndex
    @Binding var searchText: String
    let selected: AppRuleSelection?
    let choose: (AppRuleSelection) -> Void
    let add: () -> Void
    let inspect: () -> Void
    let fromFocus: () -> Void
    let remove: (AppRule) -> Void
    let move: (IndexSet, Int) -> Void

    @Environment(SettingsNavigationModel.self) private var navigation
    @State private var compact = false

    private var selection: Binding<AppRuleSelection?> {
        Binding(get: { selected }, set: {
            if let next = $0, next != selected { choose(next) }
        })
    }

    var body: some View {
        let rows = index.matching(searchText)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "square.3.layers.3d").foregroundStyle(SettingsTint.blue.color).font(.title3)
                Text("App rules").font(.system(size: compact ? 14 : 16, weight: .semibold))
                Spacer(minLength: 0)
                Button(action: add) {
                    if compact { Image(systemName: "plus") }
                    else { Label("Add Rule", systemImage: "plus") }
                }
                .help("Add Rule")
                .buttonStyle(.borderedProminent)
                .settingsField(.appRules)
            }
            .padding(.horizontal, 16)
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Find an app or rule", text: $searchText)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        if let rule = rows.rules.first { choose(.rule(rule.id)) }
                        else if let script = rows.scriptRules.first { choose(.script(script.id)) }
                    }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(.primary.opacity(0.06), in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(0.10)) }
            .padding(.horizontal, 14)
            list(rows)
            if index.canReorder, !compact {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.up.arrow.down").foregroundStyle(SettingsTint.blue.color)
                    Text(
                        searchText.isEmpty
                            ? "The most specific rule wins for each setting.\nIf two tie, the one higher up wins."
                            : "Clear search to drag rules into a different order."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 17)
            }
            HStack {
                Button(action: fromFocus) {
                    Label(compact ? "From Window" : "New Rule from Focused Window", systemImage: "viewfinder")
                        .frame(maxWidth: .infinity)
                        .lineLimit(1)
                }
                .help("New Rule from Focused Window")
                Button(action: inspect) { Image(systemName: "info.circle") }
                    .help("Inspect focused window")
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 16)
        .settingsPanel(tint: .blue)
        .onGeometryChange(for: Bool.self) { $0.size.width < 270 } action: { compact = $0 }
    }

    private func list(_ rows: AppRulesSidebarRows) -> some View {
        ScrollViewReader { proxy in
            Group {
                if searchText.isEmpty {
                    List(selection: selection) {
                        ForEach(rows.rules) { match in
                            localRow(match).tag(AppRuleSelection.rule(match.id))
                                .id(AppRuleSelection.rule(match.id)).listRowSeparator(.hidden)
                        }
                        .onMove(perform: move)
                        if !rows.scriptRules.isEmpty {
                            Section("From scripts · Read only") {
                                ForEach(rows.scriptRules) { match in
                                    scriptRow(match).tag(AppRuleSelection.script(match.id))
                                        .id(AppRuleSelection.script(match.id))
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                    .onChange(of: selected, initial: true) {
                        if let selected { proxy.scrollTo(selected, anchor: .center) }
                    }
                    .onChange(of: navigation.visit) {
                        if let selected { proxy.scrollTo(selected, anchor: .center) }
                    }
                } else {
                    matches(rows)
                }
            }
            .overlay {
                if rows.rules.isEmpty, rows.scriptRules.isEmpty {
                    Text(searchText.isEmpty ? "No app rules yet" : "No matching rules").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func matches(_ rows: AppRulesSidebarRows) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading) {
                ForEach(rows.rules) { match in
                    Button { choose(.rule(match.id)) } label: { localRow(match) }
                }
                if !rows.scriptRules.isEmpty {
                    Text("From scripts · Read only").foregroundStyle(.secondary)
                    ForEach(rows.scriptRules) { match in
                        Button { choose(.script(match.id)) } label: { scriptRow(match) }
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 17)
        }
    }

    private func localRow(_ match: AppRulesSidebarRows.Match) -> some View {
        let rule = index.rules[match.index]
        return AppRuleSidebarRow(rule: rule, movable: searchText.isEmpty && index.canReorder, compact: compact)
            .overlay { outline(.rule(rule.id)) }
            .settingsField(.appRules, row: rule.id.uuidString)
            .contextMenu {
                Button("Delete Rule", systemImage: "trash", role: .destructive) { remove(rule) }
            }
    }

    private func scriptRow(_ match: AppRulesSidebarRows.Match) -> some View {
        let item = index.scripts[match.index]
        return VStack(alignment: .leading, spacing: 2) {
            AppRuleSidebarRow(rule: item.rule, movable: false, compact: compact)
            Text(verbatim: item.sourceLocation).lineLimit(1).truncationMode(.middle)
                .font(.caption.monospaced()).foregroundStyle(.secondary).help(item.sourceLocation)
            if index.configuredIDs.contains(item.rule.id) {
                Text("Overridden by Settings").font(.caption).foregroundStyle(.secondary)
            }
        }
        .overlay { outline(.script(item.rule.id)) }
    }

    @ViewBuilder private func outline(_ choice: AppRuleSelection) -> some View {
        if selected == choice {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.tint.opacity(0.8)).padding(.horizontal, -7)
                .allowsHitTesting(false)
        }
    }
}

struct AppRuleIcon: View {
    let app: SettingsApps.App?
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = app?.icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary).padding(5)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct AppRuleSidebarRow: View {
    let rule: AppRule
    let movable: Bool
    let compact: Bool
    @Environment(SettingsApps.self) private var apps: SettingsApps?

    var body: some View {
        let app = apps?.apps[rule.bundleId]
        let summary = AppRuleRowSummary(rule)
        let name = rule.displayLabel
        return HStack(spacing: compact ? 6 : 10) {
            if movable, !compact {
                Image(systemName: "circle.grid.2x2.fill").font(.caption2).foregroundStyle(.tertiary)
                    .help("Drag to reorder")
            }
            if !compact { AppRuleIcon(app: app, size: 41) }
            VStack(alignment: .leading, spacing: 5) {
                Text(app?.name ?? name).font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text(summary.detail).foregroundStyle(.secondary).font(.callout)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if let badge = summary.badge {
                let tint = switch rule.effectiveLayoutAction {
                case .tile: SettingsTint.mint.color
                case .float: SettingsTint.orange.color
                case .auto: SettingsTint.blue.color
                case .ignore: Color.secondary
                }
                Text(badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, compact ? 6 : 9)
                    .frame(minWidth: compact ? 42 : 64, minHeight: 22)
                    .fixedSize()
                    .background(tint.opacity(0.14), in: .capsule)
            }
        }
        .padding(.vertical, 10)
        .help(name + "\n" + summary.help)
        .contentShape(.rect)
    }
}
