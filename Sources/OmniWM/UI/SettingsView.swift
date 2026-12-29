// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: SettingsStore
    @Bindable var controller: WMController
    @Bindable var windowCornerPreferences: GlobalWindowCornerPreferences
    let updateCoordinator: (any AppUpdateCoordinating)?
    @Bindable var navigation: SettingsNavigationModel
    @State private var pins: SettingsPins
    @State private var apps = SettingsApps()
    @State private var monitors = Monitor.current()
    @State private var refreshError: String?
    @State private var isNarrow = false

    private nonisolated static let roomyWidth: CGFloat = 900

    init(
        settings: SettingsStore,
        controller: WMController,
        windowCornerPreferences: GlobalWindowCornerPreferences,
        updateCoordinator: (any AppUpdateCoordinating)?,
        navigation: SettingsNavigationModel
    ) {
        self.settings = settings
        self.controller = controller
        self.windowCornerPreferences = windowCornerPreferences
        self.updateCoordinator = updateCoordinator
        self.navigation = navigation
        _pins = State(initialValue: SettingsPins(
            state: settings.runtimeState, layout: settings.workspaces.usualLayout, undo: navigation.undo
        ))
    }

    var body: some View {
        ZStack {
            if navigation.showsPage {
                SettingsDetailView(
                    settings: settings, controller: controller,
                    windowCornerPreferences: windowCornerPreferences,
                    updateCoordinator: updateCoordinator, navigation: navigation
                )
            } else if navigation.isEditingPins {
                SettingsPinEditor(
                    context: context, pins: pins, apps: apps, monitors: monitors, navigation: navigation
                )
            } else {
                switch navigation.tab {
                case .pinned:
                    SettingsPinnedView(
                        context: context, pins: pins, apps: apps, monitors: monitors, navigation: navigation
                    )
                case .all:
                    SettingsAllView(context: context, apps: apps, monitors: monitors, navigation: navigation)
                }
            }
        }
        .opacity(isSearching ? 0 : 1)
        .allowsHitTesting(!isSearching)
        .overlay { if isSearching { SettingsSearchResults(context: context, navigation: navigation) } }
        .overlay(alignment: .bottomLeading) {
            if navigation.showsUndo, !navigation.isEditingPins { SettingsUndoButton(undo: navigation.undo) }
        }
        .background {
            Button("Undo", action: undoFromKeyboard).keyboardShortcut("z").opacity(0).allowsHitTesting(false)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.roomyWidth } action: { isNarrow = $0 }
        .frame(minWidth: 760, minHeight: 560)
        .navigationTitle(navigation.title)
        .toolbar { toolbar }
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .environment(\.settingsPins, pins)
        .task(id: settings.appRules.map(\.bundleId)) { apps.load(settings.appRules) }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            monitors = Monitor.current()
        }
        .environment(navigation)
        .environment(apps)
        .environment(settings)
        .modifier(SettingsFormulaSheet(settings: settings))
        .task {
            controller.workspaceBarManager.shellConfiguration.startObserving()
            controller.refreshDiagnosticsIssues()
        }
        .onDisappear { controller.workspaceBarManager.shellConfiguration.stopObserving() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshDiagnosticsIssues()
            guard !navigation.showsPage || [.styles, .menuBar, .general].contains(navigation.section) else { return }
            Task {
                do { try await controller.workspaceBarManager.shellConfiguration.refresh() }
                catch { refreshError = error.localizedDescription }
            }
        }
        .shellSettingsError($refreshError, title: "Unable to Refresh Shell Settings")
    }

    private func undoFromKeyboard() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, let typing = editor.undoManager,
           typing.canUndo
        {
            typing.undo()
        } else if navigation.showsUndo {
            withAnimation(.snappy) { navigation.undo.undo() }
        }
    }

    private var context: SettingsControlContext {
        SettingsControlContext(settings: settings, controller: controller, undo: navigation.undo)
    }

    private var isSearching: Bool {
        !navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if navigation.isEditingPins {
            ToolbarItem(placement: .principal) { Text("Edit Pins").font(.headline) }
                .sharedBackgroundVisibility(.hidden)
            if let name = navigation.undo.name {
                ToolbarItem(placement: .primaryAction) {
                    Button { withAnimation(.snappy) { navigation.undo.undo() } } label: {
                        Label("Undo \(name)", systemImage: "arrow.uturn.backward").labelStyle(.titleAndIcon)
                    }
                    .help("⌘Z")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Done") { withAnimation(.snappy) { navigation.finishEditingPins() } }
                    .buttonStyle(.glassProminent)
            }
        } else {
            if navigation.showsPage {
                ToolbarItem(placement: .navigation) {
                    Button { navigation.request(.tab(navigation.tab)) } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .keyboardShortcut("[")
                    .help("Back to \(navigation.tab.title)")
                }
            }
            ToolbarItem(placement: .principal) { SettingsTabBar(navigation: navigation, isNarrow: isNarrow) }
            ToolbarItem(placement: .primaryAction) {
                SettingsSearchBox(
                    text: Binding(get: { navigation.searchText }, set: { text in
                        navigation.search(text, in: settings)
                    }), place: navigation.destination,
                    move: navigation.moveSearchSelection, open: navigation.openSearchResult
                )
                .frame(width: isNarrow ? 160 : 230)
            }
        }
    }
}

private struct SettingsTabBar: View {
    let navigation: SettingsNavigationModel
    let isNarrow: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                let isSelected = tab == (navigation.showsPage ? .all : navigation.tab)
                Button { navigation.request(.tab(tab)) } label: {
                    HStack(spacing: 7) {
                        if !isNarrow { Image(systemName: tab.icon) }
                        Text(tab.title)
                    }
                    .fontWeight(.medium)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(.primary.opacity(isSelected ? 0.16 : 0), in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(tab == .pinned ? "1" : "2")
            }
        }
        .padding(.horizontal, 2)
        .fixedSize()
    }
}

private struct SettingsUndoButton: View {
    let undo: SettingsUndo

    var body: some View {
        let name = undo.name
        ZStack {
            if let name {
                Button { withAnimation(.snappy) { undo.undo() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.backward")
                        Text("Undo \(name)").lineLimit(1)
                        Text("⌘Z").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 15)
                    .frame(height: 36)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(16)
        .animation(.snappy, value: name == nil)
    }
}
