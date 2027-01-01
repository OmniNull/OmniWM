// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SettingsFileActions: View {
    let settings: SettingsStore
    @State private var fileStatus: SettingsFileStatus?

    var body: some View {
        SettingsCaption("Everything you set here is in this one file. You can edit it too, or script it in Luau.")
        HStack {
            Button("Edit…") { perform(.open) }
            Button("Show in Finder") { perform(.reveal) }
        }
        if let fileStatus {
            Label(fileStatus.message, systemImage: fileStatus.icon).font(.callout).foregroundStyle(fileStatus.color)
        }
    }

    private func perform(_ action: SettingsFileAction) {
        do { fileStatus = try SettingsFileWorkflow.perform(action, settings: settings) }
        catch { fileStatus = .error(error.localizedDescription) }
    }
}

struct SettingsWidgetSources: View {
    let configuration: ShellConfigurationCoordinator
    @State private var sourceError: String?
    @State private var isOpening = false

    var body: some View {
        let names = Set(configuration.config.directories.flatMap {
            ShellConfig.widgetFolders(in: $0).map(\.lastPathComponent)
        }).sorted()
        SettingsCaption("Opens your own copy of a widget in your editor. OmniWM uses it as soon as you save.")
        HStack {
            Menu("Edit a Widget") {
                ForEach(names, id: \.self) { name in
                    Button(ShellBarLayout.title(of: name)) { edit(name) }
                }
            }
            .fixedSize()
            .disabled(isOpening || names.isEmpty)
            Button("Show Folder") { NSWorkspace.shared.open(configuration.shellDirectory) }
            if let guide = URL(string: "https://omniwm.app/features/luau-shell/") { Link("Guide", destination: guide) }
        }
        .task {
            do { try await configuration.refresh() }
            catch { sourceError = error.localizedDescription }
        }
        if let sourceError {
            Label(sourceError, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red)
        }
    }

    private func edit(_ widget: String) {
        isOpening = true
        Task {
            defer { isOpening = false }
            do {
                _ = try await configuration.editFile { directory in
                    var problems: [String] = []
                    guard let config = ShellConfig.load(shellDirectory: directory, problems: &problems) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return try ShellProfiles.eject(widget, config: config, shellDirectory: directory) != nil
                }
                let config = configuration.config
                let target = config.widget(widget)?.deletingLastPathComponent()
                    ?? config.file("widgets/\(widget)/component.luau")?.deletingLastPathComponent()
                guard let target else { throw CocoaError(.fileNoSuchFile) }
                let root = target.appendingPathComponent("init.luau")
                let source = FileManager.default.fileExists(atPath: root.path)
                    ? root : target.appendingPathComponent("component.luau")
                guard NSWorkspace.shared.editSource(source) else { throw CocoaError(.fileNoSuchFile) }
                sourceError = nil
            } catch { sourceError = error.localizedDescription }
        }
    }
}

struct SettingsCommandLine: View {
    let menu: StatusMenuModel

    var body: some View {
        SettingsCaption("omniwmctl does from the command line what your shortcuts do.").task { menu.refreshCLIStatus() }
        switch menu.cliStatus {
        case let .homebrewManaged(url):
            SettingsFactRow(title: url.path, isCode: true, detail: "Homebrew looks after it") {}
        case let .appManaged(url, onPath):
            SettingsFactRow(
                title: url.path, isCode: true, detail: onPath ? nil : "Its folder isn’t in your PATH yet"
            ) { Button("Remove…") { menu.removeCLI() } }
        case let .notInstalled(url, _):
            SettingsFactRow(title: url.path, isCode: true, detail: "Not installed") {
                Button("Install…") { menu.installCLI() }
            }
        case let .conflict(url):
            Label("Another file is in its place: \(url.path)", systemImage: "exclamationmark.triangle")
        case nil: EmptyView()
        }
    }
}
