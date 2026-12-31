// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct LauncherEditorRequest: Identifiable {
    let id = UUID()
    var entry: LauncherEntry
    var runOnly = false
}

struct LauncherSettingsPage: View {
    private static let entries = SettingsGroup(
        title: "Your own entries", icon: "square.stack", tint: .mint, otherAnchors: ["Saved Entries"]
    )
    private static let recent = SettingsGroup(title: "What ran last", icon: "play.circle", tint: .pink)
    private static let folders = SettingsGroup(
        title: "Where it looks", icon: "folder", tint: .orange, otherAnchors: ["launcher-discovery"], isTrailing: true
    )

    static let groups = [
        entries, recent,
        SettingsGroup(
            title: "How commands run", icon: "terminal", tint: .blue, keys: [.launcherShell, .launcherTerminal],
            otherAnchors: ["launcher-execution"], isTrailing: true
        ),
        folders
    ]

    let settings: SettingsStore
    let controller: WMController
    @Bindable var navigation: SettingsNavigationModel
    @State private var execution = LauncherExecution.shared
    @State private var catalog = LauncherExecutableCatalog.shared

    var body: some View {
        let context = SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
        let hasRun = !execution.running.isEmpty || execution.outcome != nil
        SettingsGroupList(
            groups: Self.groups.filter { $0 != Self.recent || hasRun }, context: context, navigation: navigation,
            extra: { group in
                switch group {
                case Self.entries: entries
                case Self.recent: recent
                case Self.folders: folders(context.withUndoName("Folders"))
                default: SettingsShellProgram(context: context.withUndoName("Shell"))
                }
            },
            after: { _ in EmptyView() }
        )
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .sheet(item: $navigation.launcherEditorRequest) { request in
            LauncherEntryEditor(
                entry: request.entry, runOnly: request.runOnly, configuration: settings.launcher,
                save: { entry, arguments in
                    if let index = settings.launcher.entries.firstIndex(where: { $0.id == entry.id }) {
                        settings.editList(at: ["launcher", "entries", String(index), "arguments"], keeping: arguments) {
                            settings.launcher.entries[index] = entry
                        }
                    } else {
                        settings.launcher.entries.append(entry)
                    }
                }, run: run
            )
        }
    }

    @ViewBuilder private var entries: some View {
        if settings.launcher.entries.isEmpty {
            SettingsCaption("Apps, commands and scripts you save here show up in the Launcher.")
        }
        ForEach(settings.launcher.entries) { entry in
            HStack(spacing: 10) {
                Image(systemName: entry.symbol).font(.title3).foregroundStyle(.secondary).frame(width: 26)
                SettingsFactRow(title: entry.name, detail: entry.kind.title) {
                    Button("Run") { run(entry) }
                    Button("Edit…") { navigation.launcherEditorRequest = .init(entry: entry) }
                    Menu {
                        if let id = entry.bundleIdentifier {
                            Button("Set a Shortcut…") { configureShortcut(bundleID: id) }
                        }
                        Button("Remove…", role: .destructive) {
                            controller.commandPaletteController.removeLauncherEntry(entry.id, settings: settings)
                        }
                    } label: { Image(systemName: "ellipsis") }
                        .menuIndicator(.hidden)
                        .fixedSize()
                }
            }
            .settingsField(.launcherEntries, row: entry.id.uuidString)
        }
        Menu("Add") {
            ForEach([LauncherEntry.Kind.application, .command, .script], id: \.self) { kind in
                Button(kind.title) { add(kind) }
            }
        }
        .fixedSize()
        .settingsField(.launcherEntries, row: nil)
    }

    @ViewBuilder private var recent: some View {
        ForEach(execution.running.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
            HStack {
                ProgressView().controlSize(.small)
                Text(execution.running[id] ?? "")
            }
        }
        if let outcome = execution.outcome {
            HStack {
                Text(outcome.name).fontWeight(.semibold)
                Spacer()
                Button("Done") { execution.outcome = nil }
            }
            Text(outcome.message).foregroundStyle(outcome.failed ? .red : .secondary)
            if !outcome.output.isEmpty {
                ScrollView {
                    Text(outcome.output)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
    }

    @ViewBuilder private func folders(_ context: SettingsControlContext) -> some View {
        folderList("Apps", \.appFolders, field: .launcherAppFolders, context: context)
        SettingsCaption("Besides the usual app folders and your Nix profiles.")
        Divider()
        folderList("Command-line tools", \.cliFolders, field: .launcherCliFolders, context: context)
        SettingsCaption("After your shell’s PATH, Homebrew and your Nix profiles.")
        Divider()
        HStack {
            Button("Look Again") {
                ApplicationCatalogService.shared.refreshIfNeeded(
                    refreshMetadata: true, extraFolders: settings.launcher.appFolders
                )
                catalog.refresh(configuration: settings.launcher, force: true)
            }
            if catalog.isLoading { ProgressView().controlSize(.small) }
        }
        if let failure = catalog.failure { Text(failure).font(.callout).foregroundStyle(.red) }
    }

    func configureShortcut(bundleID: String) {
        settings.reconcileDynamicHotkeys()
        navigation.request(SettingsRoute(section: .hotkeys, itemID: ActionCatalog.openAppPrefix + bundleID))
    }

    private func run(_ entry: LauncherEntry) {
        controller.commandPaletteController.actionExecutor.perform(.launchEntry(controller, entry, ""))
    }

    private func add(_ kind: LauncherEntry.Kind) {
        var entry = LauncherEntry()
        entry.kind = kind
        navigation.launcherEditorRequest = .init(entry: entry)
    }

    @ViewBuilder private func folderList(
        _ title: String, _ path: WritableKeyPath<LauncherConfiguration, [String]>, field: SettingsFieldID,
        context: SettingsControlContext
    ) -> some View {
        let folders = settings.launcher[keyPath: path]
        let list = context.everywhere(
            read: { settings.launcher[keyPath: path] }, write: { settings.launcher[keyPath: path] = $0 },
            field: SettingsFieldMark(field)
        )
        HStack {
            Text(title)
            Spacer()
            Button("Add a Folder…") {
                guard let folder = LauncherEntryEditor.choosePath(directory: true), !folders.contains(folder) else {
                    return
                }
                context.change(list) { settings.launcher[keyPath: path].append(folder) }
            }
            .settingsField(field, index: nil)
        }
        ForEach(folders.indices, id: \.self) { index in
            HStack {
                Text(folders[index])
                    .font(.callout.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    let kept = folders.indices.filter { $0 != index }.map(Optional.some)
                    context.change(list) {
                        settings.editList(at: field.rawValue.split(separator: ".").map(String.init), keeping: kept) {
                            settings.launcher[keyPath: path].remove(at: index)
                        }
                    }
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove it from the list")
            }
            .settingsField(field, index: index)
        }
    }
}

struct SettingsShellProgram: View {
    let context: SettingsControlContext

    var body: some View {
        let field = context.launcherExecutable
        SettingsControlRow(title: "Another shell program", field: field, context: context) {
            RuleTextField(prompt: "The shell above", value: Binding(
                get: { field.value }, set: { context.commit($0, to: field) }
            ))
            .frame(width: 180)
            .id(context.settings.launcher.shell)
            Button("Choose…") {
                if let program = LauncherEntryEditor.choosePath() { context.choose(program, in: field) }
            }
        }
    }
}
