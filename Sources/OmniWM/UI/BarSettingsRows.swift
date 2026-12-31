// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsControlContext {
    func use(_ style: String, in desktop: ShellDesktopEditor) {
        let step = ShellSaves.Step(), old = desktop.styleInUse
        let title = desktop.configuration.styleTitle(style)
        withUndoName("Use \(title)").choose(style, in: SettingsField(
            read: { desktop.styleInUse }, mark: .init(), write: { desktop.use($0, step: step) }, capture: {
                .capture({ desktop.styleInUse }, restoring: { undo in
                    desktop.use(old, step: step, restoring: true)
                    undo.restore({
                        _ = await desktop.writes.drain()
                        await desktop.follow()
                    }, in: desktop.saves)
                })
            }
        ))
    }
}

struct BarColorRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext

    var body: some View {
        if let snapshot = desktop.snapshot {
            let palette = palette
            HStack {
                Text("Colors")
                Spacer(minLength: 12)
                SettingsMenuControl(
                    field: palette, context: context.withUndoName("Colors"),
                    choices: snapshot.themes.map { SettingsChoice(value: $0, label: ShellStyleText.paletteTitle($0)) }
                )
                .frame(width: 210)
            }
            .modifier(SettingsFoundMark(id: "Color Palette"))
            if palette.value == ShellWallpaperPalette.themeName {
                HStack {
                    Text("Taken from the wallpaper")
                    Spacer(minLength: 12)
                    SettingsMenuControl(
                        field: scheme, context: context.withUndoName("Colors"),
                        choices: ShellWallpaperScheme.allCases.map {
                            SettingsChoice(value: $0, label: ShellStyleText.paletteTitle($0.rawValue))
                        }
                    )
                    .frame(width: 210)
                }
                .modifier(SettingsFoundMark(id: "Wallpaper Colors"))
            }
        }
    }

    private var palette: SettingsField<String> {
        desktop.field(read: { [desktop] in desktop.palette }, write: desktop.setPalette)
    }

    private var scheme: SettingsField<ShellWallpaperScheme?> {
        desktop.field(read: { [desktop] in desktop.wallpaperScheme }, write: desktop.setWallpaperScheme)
    }
}

struct BarEffectRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext

    var body: some View {
        if let effect = desktop.snapshot?.style.manifest?.barEffect {
            let enabled = field("enabled", desktop.snapshot?.config.barShader != nil)
            HStack {
                Text(effect.title)
                Spacer(minLength: 12)
                SettingsSwitchControl(title: effect.title, field: enabled, context: context.withUndoName(effect.title))
            }
            if enabled.value, let shader = desktop.snapshot?.config.barShader {
                ForEach(effect.values.indices.filter(desktop.shaderValues.indices.contains), id: \.self) { index in
                    slider(effect.values[index].title, value(at: index), range(of: effect.values[index]))
                }
                slider(
                    "Pictures per second", field("fps", shader.fps).number(),
                    SettingsNumberRange(range: 0 ... 60, unit: "")
                )
                SettingsCaption("Fewer save energy. 0 keeps it still.")
            }
            Button("As the Style Wants") {
                Task {
                    await desktop.reset("barShader", name: "Reset Background", undo: context.undo) {
                        desktop.snapshot?.config.barShader
                    }
                }
            }
        } else {
            SettingsCaption("This style has none.")
        }
    }

    private func slider(_ title: String, _ field: SettingsField<Double>, _ range: SettingsNumberRange) -> some View {
        SettingsControlRow(title: title, field: field, context: context.withUndoName(title)) {
            SettingsSliderControl(title: title, field: field, context: context.withUndoName(title), range: range)
        }
    }

    private func range(of option: ShellComponentOption) -> SettingsNumberRange {
        let lower = option.minimum ?? 0
        return SettingsNumberRange(
            range: lower ... max(lower, option.maximum ?? 1),
            step: option.step ?? 0.05,
            unit: ""
        )
    }

    private func value(at index: Int) -> SettingsField<Double> {
        desktop.field(
            read: { [desktop] in desktop.shaderValues.indices.contains(index) ? desktop.shaderValues[index] : 0 },
            write: { [desktop] in desktop.setShaderValue($0, at: index) }
        )
    }

    private func field<Value: Codable & Equatable & Sendable>(_ key: String, _ saved: Value) -> SettingsField<Value> {
        desktop.field(
            read: { [desktop] in
                desktop.pending(desktop.barTarget(key, table: "barShader"), as: Value.self) ?? saved
            },
            write: { [desktop] in desktop.set($0, key: key, table: "barShader") }
        )
    }
}

struct BarPriorityRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    @State private var draft: [String]?

    var body: some View {
        let order = draft ?? desktop.priorityOrder
        SettingsCaption(
            "Drag the ones you need most to the top. The ones at the bottom go first, the privacy lights stay."
        )
        VStack(spacing: 6) {
            ForEach(order, id: \.self) { name in
                HStack(spacing: 10) {
                    BarGrip()
                    Text("\((order.firstIndex(of: name) ?? 0) + 1)").monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 20)
                    Text(desktop.displayTitle(for: name)).lineLimit(1)
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 10))
            }
            .reorderable()
        }
        .reorderContainer(for: String.self, itemID: \.self) { difference in
            let next = difference.applied(to: order)
            guard next != order, let name = difference.sources.first, let index = next.firstIndex(of: name)
            else { return }
            draft = next
            Task {
                await desktop.movePriority(name, to: index, undo: context.undo)
                if draft == next { draft = nil }
            }
        }
    }
}

struct BarAppRows: View {
    let context: SettingsControlContext
    @State private var request: WorkspaceBarAppIconPickerRequest?
    @State private var discovery = WorkspaceBarAppIconDiscovery()

    private var bar: WorkspaceBarSettings {
        context.settings.workspaceBar
    }

    var body: some View {
        let candidates = WorkspaceBarAppCandidates.build(
            controller: context.controller,
            configuredBundleIDs: Array(Set(bar.excludedBundleIDs).union(bar.iconOverrides.keys))
        )
        VStack(alignment: .leading, spacing: 10) {
            SettingsCaption(
                "An app you turn off keeps running, and OmniWM still manages its windows. Counts for all styles."
            )
            ForEach(candidates) { row($0) }
            Button("Another App…", action: addApp)
        }
        .sheet(item: $request) { request in
            WorkspaceBarAppIconPicker(request: request, discovery: discovery) { source in
                WorkspaceBarIconOverrideEdits.applySource(
                    source, bundleID: request.bundleId, settings: context.settings, refresh: refresh(request.bundleId)
                )
            }
        }
    }

    private func row(_ app: WorkspaceBarAppCandidate) -> some View {
        let isShown = !bar.excludedBundleIDs.contains { $0.caseInsensitiveCompare(app.bundleID) == .orderedSame }
        let hasIcon = bar.iconOverrideValue(for: app.bundleID) != nil
        return HStack(spacing: 9) {
            if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            else { Image(systemName: "app.dashed").frame(width: 20) }
            Text(app.name ?? app.bundleID).lineLimit(1)
            Spacer(minLength: 12)
            Menu {
                Button("Choose Another Icon…") {
                    request = WorkspaceBarAppIconPickerRequest(
                        bundleId: app.bundleID, displayName: app.name ?? app.bundleID,
                        preferredBundleURL: app.bundleURL, clearsBundleIdField: false
                    )
                }
                Button("Its Own Icon") {
                    WorkspaceBarIconOverrideEdits.remove(
                        bundleID: app.bundleID, settings: context.settings, refresh: refresh(app.bundleID)
                    )
                }
                .disabled(!hasIcon)
            } label: { SettingsMenuLabel(text: hasIcon ? "Another icon" : "Its own icon") }
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .settingsField(.workspaceBarIconOverrides, member: app.bundleID)
            Toggle(app.name ?? app.bundleID, isOn: Binding(get: { isShown }, set: { show($0, app) })).settingsSwitch()
        }
        .settingsField(.workspaceBarExcludedBundleIDs, row: app.bundleID)
    }

    private func show(_ isShown: Bool, _ app: WorkspaceBarAppCandidate) {
        setExcluded(!isShown, app.bundleID, name: app.name ?? app.bundleID)
    }

    private func setExcluded(_ isExcluded: Bool, _ bundleID: String, name: String) {
        let bar = bar
        let field = context.everywhere(read: { bar.excludedBundleIDs }, write: { ids in
            for id in bar.excludedBundleIDs.subtracting(ids) { bar.removeExcludedBundleID(id) }
            for id in ids.subtracting(bar.excludedBundleIDs) { bar.addExcludedBundleID(id) }
        }, field: .init(.workspaceBarExcludedBundleIDs), apply: context.controller.requestWorkspaceBarRefresh)
        context.withUndoName(name).change(field) {
            WorkspaceBarExcludedAppsEdits.setExcluded(
                isExcluded, bundleID: bundleID, settings: context.settings,
                refresh: context.controller.requestWorkspaceBarRefresh
            )
        }
    }

    private func refresh(_ bundleID: String) -> (Bool) -> Void {
        { context.controller.updateWorkspaceBarIconOverride(bundleId: bundleID, forceReload: $0) }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Keep Off the Bar"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        setExcluded(true, id, name: FileManager.default.displayName(atPath: url.path))
    }
}
