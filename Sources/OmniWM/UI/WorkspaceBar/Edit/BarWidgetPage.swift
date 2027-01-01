// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarWidgetPage: View {
    let editor: BarEditor
    let widget: String

    var body: some View {
        let desktop = editor.desktop
        let base = ShellSlotID.base(widget)
        let hidden: Set<String> = base == BarEditor.itemWidget ? ["bundleID", "ordinal", "identifier"] : []
        let hasOneClock = base == "world-clock" && desktop.cities.count < 2
        let options = (desktop.schema(for: widget)?.options ?? [:])
            .filter { !hidden.contains($0.key) && !(hasOneClock && $0.key == "bar") }
        let hasMore = base == "world-clock" || ShellDesktopEditor.weatherWidgets.contains(base) || !hidden.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            heading
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    BarProblems(desktop: desktop)
                    state
                    if options.isEmpty, !hasMore {
                        Text("This widget has nothing to change.").foregroundStyle(.secondary).padding(4)
                    }
                    if !options.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(options.keys.sorted(), id: \.self) { key in
                                if let option = options[key] {
                                    ShellOptionRow(
                                        key: key, option: option, field: desktop.option(key, option, of: widget),
                                        context: editor.context(named: option.title),
                                        maximum: base == "world-clock" && key == "bar"
                                            ? Double(desktop.cities.count) : nil,
                                        unset: base == "launcher" ? "The last one you used" : "Not set",
                                        restartsWidget: desktop.isComponent(widget)
                                    )
                                }
                            }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsPanel(cornerRadius: 18, tint: SettingsTint(for: widget))
                    }
                    if hasMore {
                        Group {
                            if base == "world-clock" { BarCityRows(editor: editor) }
                            else if hidden.isEmpty {
                                BarWeatherRows(desktop: desktop, context: editor.context(named: "Weather"))
                            } else { BarItemSource(editor: editor, widget: widget) }
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .settingsPanel(cornerRadius: 18, tint: SettingsTint(for: widget))
                    }
                }
                .padding(.vertical, 2)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { editor.contentHeight = $0 }
            }
            .scrollIndicators(.never)
            footer(hasOptions: !options.isEmpty)
        }
        .padding(18)
    }

    @ViewBuilder private var state: some View {
        if let status = editor.desktop.status(for: widget) {
            ForEach([status.error].compactMap(\.self) + status.problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").font(.callout)
                    .foregroundStyle(SettingsTint.coral.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var heading: some View {
        let desktop = editor.desktop
        return HStack(spacing: 10) {
            Button { withAnimation(.snappy) { editor.show(.widgets) } } label: {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30).background(.primary.opacity(0.08), in: .circle).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .help("All widgets")
            Image(systemName: editor.icon(of: widget))
                .font(.system(size: 18, weight: .medium)).foregroundStyle(SettingsTint(for: widget).color)
            Text(desktop.displayTitle(for: widget)).font(.system(size: 19, weight: .semibold)).lineLimit(1)
            Text(source).font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 8).frame(height: 20).background(.primary.opacity(0.08), in: .capsule)
            Spacer(minLength: 12)
            if let place = editor.order.place(of: widget) {
                HStack(spacing: 5) {
                    ForEach(ShellLane.allCases, id: \.self) { lane in
                        Button {
                            guard lane != place.lane else { return }
                            withAnimation(.snappy) {
                                editor.move(widget, to: BarPlace(lane: lane, index: editor.order[lane].count))
                            }
                        } label: {
                            SettingsChip(title: editor.side(lane), isSelected: lane == place.lane)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Button("Add to Bar") { withAnimation(.snappy) { editor.add(widget) } }
                    .buttonStyle(BarButtonStyle(isProminent: true))
            }
        }
    }

    private func footer(hasOptions: Bool) -> some View {
        HStack {
            if hasOptions {
                Button { editor.resetOptions(of: widget) } label: {
                    Label("Reset Options", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            if editor.desktop.schema(for: widget)?.network.isEmpty == false {
                Button { openPermissions() } label: { Label("Permissions…", systemImage: "network") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.leading, hasOptions ? 14 : 0)
            }
            Spacer()
            if editor.order.place(of: widget) != nil {
                Button { withAnimation(.snappy) { editor.remove(widget) } } label: {
                    Label("Remove from Bar", systemImage: "minus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(SettingsTint.coral.color)
            }
        }
        .fontWeight(.medium)
    }

    private func openPermissions() {
        editor.desktop.controller.statusBarController?.openSettings(
            section: .network, anchor: NetworkPermissionsPage.anchor(.bar, ShellSlotID.base(widget))
        )
        editor.end()
    }

    private var source: String {
        switch editor.desktop.layout?.source(of: widget) {
        case .builtIn: "Built-in"
        case let .profile(name): editor.desktop.configuration.styleTitle(name)
        case .yours: "Yours"
        case nil: "Unavailable"
        }
    }
}

struct BarItemSource: View {
    let editor: BarEditor
    let widget: String
    @State private var items: [DiscoveredStatusItem] = []

    var body: some View {
        HStack {
            Text("Shows")
            Spacer(minLength: 12)
            Menu {
                ForEach(items) { item in
                    Button(item.title(numbered: true) + (item.title.isEmpty ? "" : " · \(item.title)")) { show(item) }
                }
            } label: { SettingsMenuLabel(text: editor.desktop.displayTitle(for: widget)) }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .task { items = await StatusItemDiscovery.discover() }
    }

    private func show(_ item: DiscoveredStatusItem) {
        let desktop = editor.desktop, widget = widget, style = desktop.selectedStyle
        desktop.change("Show \(item.title(numbered: true))", undo: editor.undo, state: {
            desktop.values(for: widget)
        }, {
            try await desktop.configuration.setWidgetValues([
                ("bundleID", .string(item.key.bundleID)), ("ordinal", .number(Double(item.key.ordinal))),
                ("identifier", item.identifier.isEmpty ? nil : .string(item.identifier))
            ], widget: widget, profile: style)
        })
    }
}
