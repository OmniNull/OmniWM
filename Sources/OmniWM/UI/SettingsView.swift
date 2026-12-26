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
    @State private var refreshError: String?
    @State private var searchFocusRequest = 0

    private var isSearching: Bool {
        !navigation.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(navigation: navigation, diagnosticsIssueCount: controller.diagnosticsIssues.count)
                .navigationSplitViewColumnWidth(216)
        } detail: {
            VStack(spacing: 0) {
                if let notice = settings.configNotice {
                    configurationNotice(notice)
                }
                ZStack {
                    SettingsDetailView(
                        settings: settings, controller: controller,
                        windowCornerPreferences: windowCornerPreferences,
                        updateCoordinator: updateCoordinator, navigation: navigation
                    )
                    .opacity(isSearching ? 0 : 1)
                    .allowsHitTesting(!isSearching)
                    .accessibilityHidden(isSearching)

                    if isSearching {
                        SettingsSearchResultsView(navigation: navigation)
                    }
                }
            }
            .toolbar {
                if !isSearching, navigation.canReturnToSearch {
                    ToolbarItem(placement: .navigation) {
                        Button("Search Results", systemImage: "chevron.backward") {
                            navigation.returnToSearch()
                            if isSearching { searchFocusRequest += 1 }
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    SettingsSearchField(navigation: navigation, focusRequest: searchFocusRequest)
                        .frame(width: 226, height: 26)
                        .background(alignment: .topLeading) {
                            Button("Search settings") { searchFocusRequest += 1 }
                                .keyboardShortcut("f", modifiers: .command)
                                .opacity(0)
                                .frame(width: 0, height: 0)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
        .environment(navigation)
        .environment(settings)
        .modifier(SettingsFormulaSheet(settings: settings))
        .frame(minWidth: 760, minHeight: 560)
        .confirmationDialog("Discard unsaved changes?", isPresented: Binding(
            get: { navigation.pendingRoute != nil },
            set: { if !$0 { navigation.cancelNavigation() } }
        )) {
            Button("Discard Changes", role: .destructive) { navigation.discardAndNavigate() }
            Button("Cancel", role: .cancel) { navigation.cancelNavigation() }
        } message: {
            Text("You have unsaved changes to this app rule.")
        }
        .task {
            controller.workspaceBarManager.shellConfiguration.startObserving()
            controller.refreshDiagnosticsIssues()
        }
        .onDisappear { controller.workspaceBarManager.shellConfiguration.stopObserving() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.refreshDiagnosticsIssues()
            guard [.styles, .menuBar, .advanced].contains(navigation.section) else { return }
            Task {
                do { try await controller.workspaceBarManager.shellConfiguration.refresh() }
                catch { refreshError = error.localizedDescription }
            }
        }
        .shellSettingsError($refreshError, title: "Unable to Refresh Shell Settings")
    }

    private func configurationNotice(_ notice: SettingsConfigNotice) -> some View {
        let reason = switch notice {
        case let .invalidRejected(reason),
             let .persistenceWriteBlocked(reason),
             let .tomlImportFailed(reason): reason
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit Settings File") { NSWorkspace.shared.open(settings.settingsFileURL) }
        }
        .font(.callout)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(.yellow.opacity(0.12))
    }
}
