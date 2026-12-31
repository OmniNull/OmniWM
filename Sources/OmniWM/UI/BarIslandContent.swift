// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct IslandContentRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let navigation: SettingsNavigationModel

    var body: some View {
        switch desktop.islandKind {
        case .composed: IslandWidgetList(desktop: desktop, context: context, navigation: navigation)
        case .focusRibbon:
            note(
                "It shows the app you’re in, its workspace and its windows by itself, and opens up when you switch. "
                    + "Click it to keep it open."
            )
            BarPartLink(title: "Workspaces and their names") {
                navigation.request(SettingsRoute(section: .workspaces))
            }
        case .styleDefined: note("The style decides what’s in it.")
        case let .unavailable(problem):
            Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(SettingsTint.coral.color)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try Again") { Task { await desktop.reload() } }
        case .absent: note("This style has no island.")
        case nil: ProgressView().controlSize(.small)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct IslandWidgetList: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let navigation: SettingsNavigationModel
    @State private var opened: Set<String> = []
    @State private var draft: [String]?

    var body: some View {
        let ids = draft ?? desktop.islandComponents.map(\.id)
        VStack(spacing: 8) {
            ForEach(ids.compactMap(desktop.component), id: \.id) { widget in
                IslandWidgetRow(
                    desktop: desktop, context: context, navigation: navigation, widget: widget,
                    isOpen: opened.contains(widget.id),
                    toggle: { withAnimation(.snappy) { opened.formSymmetricDifference([widget.id]) } }
                )
            }
            .reorderable()
        }
        .reorderContainer(for: ShellComponentInstance.self, itemID: \.id) { move($0, in: ids) }
        .onChange(of: navigation.route.itemID, initial: true) { _, id in if let id { opened.insert(id) } }
        BarAddMenu(entries: desktop.libraryEntries(.island), add: add) { BarAddLabel() }
    }

    private func move(
        _ difference: ReorderDifference<String, ReorderableSingleCollectionIdentifier>, in ids: [String]
    ) {
        let next = difference.applied(to: ids)
        guard next != ids, let id = difference.sources.first, let index = next.firstIndex(of: id) else { return }
        draft = next
        Task {
            await desktop.editIsland(
                "Move \(desktop.componentTitle(id))", .move(id: id, index: index + 1), undo: context.undo
            )
            if draft == next { draft = nil }
        }
    }

    private func add(_ entry: ShellDesktopEditor.LibraryEntry) {
        Task {
            let id = await desktop.editIsland(
                "Add \(entry.title)", .add(widget: entry.name, options: [:]), undo: context.undo
            )
            if let id { withAnimation(.snappy) { _ = opened.insert(id) } }
        }
    }
}

private struct IslandWidgetRow: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    let navigation: SettingsNavigationModel
    let widget: ShellComponentInstance
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        let title = desktop.componentTitle(widget.id)
        let isOn = desktop.isOn(islandWidget: widget.id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 10) {
                        BarGrip()
                        Image(systemName: descriptor?.icon ?? "puzzlepiece.extension")
                            .foregroundStyle(SettingsTint(for: widget.widget).color).frame(width: 22)
                        Text(title).fontWeight(.medium).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                        Spacer(minLength: 8)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .opacity(isOn.value ? 1 : 0.5)
                SettingsSwitchControl(title: title, field: isOn, context: context.withUndoName(title))
            }
            if isOpen { options }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 13))
    }

    private var descriptor: ShellComponentDescriptor? {
        desktop.componentDescriptor(widget.id)
    }

    @ViewBuilder private var options: some View {
        let options = descriptor?.options ?? [:]
        ForEach(options.keys.sorted(), id: \.self) { key in
            if let option = options[key] {
                ShellOptionRow(
                    key: key, option: option, field: desktop.option(key, option, ofIslandWidget: widget.id),
                    context: context.withUndoName(option.title), restartsWidget: true
                )
            }
        }
        if desktop.islandRootOptions["regions"] != nil {
            let field = desktop.region(ofIslandWidget: widget.id), named = context.withUndoName("Island Place")
            SettingsControlRow(title: "Shows", field: field, context: named) {
                SettingsChipsControl(field: field, context: named, choices: Self.regions)
            }
        }
        if widget.widget == "calendar" { ShellCalendarRows(desktop: desktop, context: context) }
        if widget.widget == "weather" || widget.widget == "calendar" {
            DisclosureGroup("Weather") {
                BarWeatherRows(desktop: desktop, context: context.withUndoName("Weather"))
            }
        }
        HStack {
            if needsPermissions {
                Button { navigation.request(SettingsRoute(
                    section: .network, anchor: NetworkPermissionsPage.anchor(.component, widget.widget)
                )) } label: { Label("Permissions…", systemImage: "network") }
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: remove) { Label("Remove from Island", systemImage: "minus.circle") }
                .foregroundStyle(SettingsTint.coral.color)
        }
        .buttonStyle(.plain)
        .fontWeight(.medium)
    }

    private var needsPermissions: Bool {
        descriptor?.capabilities.network.isEmpty == false || descriptor?.capabilities.provider == true
            || widget.capabilities?.network.isEmpty == false
    }

    private func remove() {
        Task {
            await desktop.editIsland(
                "Remove \(desktop.componentTitle(widget.id))", .remove(id: widget.id), undo: context.undo
            )
        }
    }

    private static let regions = [
        SettingsChoice(value: "auto", label: "When it fits"), SettingsChoice(value: "main", label: "First"),
        SettingsChoice(value: "side", label: "At the side"), SettingsChoice(value: "expanded", label: "Only when open")
    ]
}

struct BarGrip: View {
    var body: some View {
        Image(systemName: "line.3.horizontal").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
    }
}

struct BarAddMenu<Label: View>: View {
    let entries: [ShellDesktopEditor.LibraryEntry]
    let add: (ShellDesktopEditor.LibraryEntry) -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ForEach(entries) { entry in
                Button { add(entry) } label: {
                    SwiftUI.Label(entry.title, systemImage: entry.icon)
                    if let problem = entry.problem { Text(problem) }
                }
                .disabled(!entry.available)
            }
        } label: { label }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(entries.isEmpty)
    }
}

struct BarAddLabel: View {
    var body: some View {
        Label("Add Widget", systemImage: "plus").fontWeight(.medium).foregroundStyle(SettingsTint.blue.color)
            .contentShape(.rect)
    }
}
