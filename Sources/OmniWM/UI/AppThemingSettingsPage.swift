// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct AppThemingReview: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmTitle: String
    let changes: [AppThemeChange]
    let action: () throws -> Void
}

struct AppThemingSettingsPage: View {
    private static let palette = SettingsGroup(
        title: "The colors", icon: "paintpalette", tint: .pink, keys: [.terminalColors]
    )
    private static let templates = SettingsGroup(
        title: "Your own templates", icon: "text.page", tint: .purple,
        otherAnchors: ["Add Custom Template…", "Template Placeholders"]
    )

    static let groups = [palette, templates] + AppThemeBuiltIn.allCases.map(\.group)

    let settings: SettingsStore
    let controller: WMController
    let navigation: SettingsNavigationModel
    @State private var review: AppThemingReview?
    @State private var editing: SettingsExport.AppTheming.Custom?
    @State private var problem: String?
    @State private var previewDark: Bool?
    @State private var page = AppThemingPageState()

    private var service: AppThemeService? {
        controller.appThemeService
    }

    private var preview: AppThemePreview {
        controller.appThemePreview
    }

    var body: some View {
        let preview = preview
        return SettingsGroupList(
            groups: Self.groups,
            context: SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo),
            navigation: navigation,
            lead: { group in if group == Self.palette { colors(preview) } },
            extra: { group in
                if group == Self.palette {
                    HStack {
                        SettingsCaption("Apps follow as soon as OmniWM’s colors or macOS light and dark change.")
                        Spacer(minLength: 12)
                        if service?.isRunning == true { ProgressView().controlSize(.small) }
                        Button("Apply Now") { service?.applyNow() }.disabled(service?.palette == nil)
                    }
                } else if group == Self.templates {
                    AppThemingTemplates(
                        settings: settings.appTheming, controller: controller, paths: page.paths, editing: $editing,
                        onReplace: { reviewConflict($0.target) }
                    )
                } else if let app = AppThemeBuiltIn.allCases.first(where: { $0.group == group }) {
                    builtIn(app, preview: preview)
                }
            },
            after: { group in
                if group == Self.groups.last {
                    SettingsCaption(
                        "OmniWM only writes the files shown here, and asks before it changes an app’s own file."
                    )
                    .padding(.horizontal, 16)
                }
            }
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .onAppear { refreshGhosttySelection() }
        .onChange(of: service?.results) { _, _ in refreshGhosttySelection() }
        .onChange(of: settings.appTheming.values) { _, _ in
            page.invalidateReview()
            refreshGhosttySelection()
        }
        .onDisappear { page.invalidateReview() }
        .onChange(of: service?.reviewAgain) { _, target in
            guard let target else { return }
            service?.reviewShown()
            if target == AppThemeService.ghosttySelectionReview {
                reviewGhosttySelection()
            } else {
                reviewAgain(target)
            }
        }
        .onChange(of: service?.problem) { _, failure in
            guard let failure else { return }
            service?.problemShown()
            problem = failure
        }
        .sheet(item: $review) { review in
            AppThemingReviewSheet(review: review, backupFolder: backupFolder) { error in
                problem = error
                refreshGhosttySelection()
            }
        }
        .sheet(item: $editing) { custom in
            let row = settings.appTheming.values.custom.first { $0.id == custom.id }?.id
            AppThemingCustomEditor(custom: custom, row: row, policy: controller.appThemeEngine.policy) { saved in
                var values = settings.appTheming.values
                if let index = values.custom.firstIndex(where: { $0.id == saved.id }) {
                    values.custom[index] = saved
                } else {
                    values.custom.append(saved)
                }
                settings.appTheming.values = values
            }
        }
        .alert("App Theming", isPresented: problemBinding) {
            Button("OK") { problem = nil }
        } message: {
            Text(verbatim: problem ?? "")
        }
    }

    private var backupFolder: String {
        page.backupFolder
    }

    private var previewBinding: Binding<Bool> {
        Binding(get: { previewDark ?? preview.dark }, set: { previewDark = $0 })
    }

    private var problemBinding: Binding<Bool> {
        Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
    }

    @ViewBuilder private func colors(_ preview: AppThemePreview) -> some View {
        AppThemePalettePreview(palette: preview.palette(), dark: previewDark ?? preview.dark)
        Picker("Shown", selection: previewBinding) {
            Text("Light").tag(false)
            Text("Dark").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    @ViewBuilder private func builtIn(_ app: AppThemeBuiltIn, preview: AppThemePreview) -> some View {
        let target = preview.target(for: app)
        HStack {
            Text("Give it OmniWM’s colors")
            Spacer()
            Toggle("Give it OmniWM’s colors", isOn: enabledBinding(app)).settingsSwitch()
        }
        .settingsField(app.enabledField)
        SettingsCaption(reloadDescription(app))
        if settings.appTheming.values.isEnabled(app) {
            AppThemingPaths(paths: page.paths[target.id] ?? [])
            AppThemingStatus(result: service?.results[app.id]) { reviewConflict(target) }
            extras(app)
        }
    }

    @ViewBuilder
    private func extras(_ app: AppThemeBuiltIn) -> some View {
        switch app {
        case .ghostty:
            ghosttyStatus
        case .kitty:
            SettingsCaption(
                "kitty 0.38 or newer loads these files by itself and switches them with macOS light and dark."
            )
        case .neovim:
            neovimActivation
        }
    }

    @ViewBuilder
    private var ghosttyStatus: some View {
        switch page.ghosttyStatus {
        case .selected:
            EmptyView()
        case .notSelected:
            HStack {
                Text(verbatim: AppThemeBuiltIn.ghosttyThemeLine)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                Spacer()
                Button("Add to Ghostty Config…") { reviewGhosttySelection() }
            }
            SettingsCaption("Ghostty uses these themes once its config selects them.")
        case let .overridden(path):
            HStack(alignment: .firstTextBaseline) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Another Ghostty config sets a different theme").font(.caption)
                        Text(verbatim: path).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Spacer()
                Button("Fix Ghostty Config…") { reviewGhosttySelection() }
            }
        case let .unreadable(path):
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("OmniWM can’t read this Ghostty config, so it can’t tell which theme Ghostty uses")
                        .font(.caption)
                    Text(verbatim: path).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }

    private func reloadDescription(_ app: AppThemeBuiltIn) -> String {
        switch app {
        case .ghostty: "A light and a dark theme. Open windows follow at once, from Ghostty 1.2."
        case .kitty: "A light and a dark theme. Open windows follow at once."
        case .neovim: "A base16 module for light or dark. Open editors follow at once."
        }
    }

    private func enabledBinding(_ app: AppThemeBuiltIn) -> Binding<Bool> {
        Binding(
            get: { settings.appTheming.values.isEnabled(app) },
            set: { enabled in
                guard enabled else {
                    settings.appTheming.values.setEnabled(app, false)
                    return
                }
                turnOn(app)
            }
        )
    }

    private var neovimActivation: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: AppThemeNeovim.pluginLine)
                    Text(verbatim: AppThemeNeovim.setupLine)
                }
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        AppThemeNeovim.pluginLine + "\n" + AppThemeNeovim.setupLine,
                        forType: .string
                    )
                }
            }
            SettingsCaption(
                "Add the base16-nvim plugin to your plugin list and the setup line to your init.lua. OmniWM never edits your Neovim config; it signals running Neovim instances to reload the module."
            )
            Link("App Theming guide", destination: AppThemeNeovim.guideURL)
                .font(.caption)
        }
    }
}

extension AppThemingSettingsPage {
    private func turnOn(_ app: AppThemeBuiltIn) {
        let preview = preview
        page.review(preview, target: preview.target(for: app)) { result in
            do {
                let changes = try result.get()
                guard !changes.isEmpty else {
                    settings.appTheming.values.setEnabled(app, true)
                    return
                }
                review = AppThemingReview(
                    title: "Turn On \(app.name)",
                    message: "OmniWM will change these existing files and keep them updated when the palette changes.",
                    confirmTitle: "Back Up and Turn On",
                    changes: changes
                ) { [controller] in controller.turnOnAppTheme(app, approving: changes) }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func reviewConflict(_ target: AppThemeTarget) {
        page.review(preview, target: target) { result in
            do {
                let changes = try result.get()
                review = AppThemingReview(
                    title: "Replace Changed Files",
                    message: "These files have changes OmniWM didn’t make. Replacing them keeps a backup of each.",
                    confirmTitle: "Back Up and Replace",
                    changes: changes
                ) { [service] in service?.confirm(changes, reloading: target.id) }
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func reviewAgain(_ targetID: String) {
        let preview = preview
        if let app = AppThemeBuiltIn(rawValue: targetID) {
            reviewConflict(preview.target(for: app))
        } else if let custom = settings.appTheming.values.custom.first(where: { $0.targetID == targetID }) {
            reviewConflict(custom.target)
        }
    }

    private func reviewGhosttySelection() {
        page.review(preview) { result in
            do {
                let changes = try result.get()
                guard !changes.isEmpty else {
                    refreshGhosttySelection()
                    return
                }
                review = AppThemingReview(
                    title: "Select the OmniWM Themes in Ghostty",
                    message: "Ghostty reads each of these files in turn, and the last theme line wins. OmniWM will select its themes and comment out every other theme line.",
                    confirmTitle: "Back Up and Change",
                    changes: changes
                ) { [service] in service?.applyGhosttySelection(changes) }
            } catch {
                problem = error.localizedDescription
                refreshGhosttySelection()
            }
        }
    }

    private func refreshGhosttySelection() {
        let preview = preview
        let targets = AppThemeBuiltIn.allCases.map(preview.target(for:))
            + settings.appTheming.values.custom.map(\.target)
        page.refresh(controller.appThemeEngine, targets: targets)
    }
}

extension AppThemeBuiltIn {
    fileprivate var group: SettingsGroup {
        SettingsGroup(
            title: name, icon: self == .neovim ? "chevron.left.forwardslash.chevron.right" : "terminal",
            tint: self == .ghostty ? .blue : self == .kitty ? .orange : .mint, otherAnchors: ["\(name) Theme"],
            isTrailing: true
        )
    }

    fileprivate var enabledField: SettingsFieldID {
        switch self {
        case .ghostty: SettingsFieldID.appThemingGhosttyEnabled
        case .kitty: SettingsFieldID.appThemingKittyEnabled
        case .neovim: SettingsFieldID.appThemingNeovimEnabled
        }
    }
}
