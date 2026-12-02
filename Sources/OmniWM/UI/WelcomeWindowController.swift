// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

enum WelcomeReason {
    case firstRun
    case reopened

    var primaryActionTitle: String {
        switch self {
        case .firstRun: String(localized: "Get Started")
        case .reopened: String(localized: "Done")
        }
    }
}

@MainActor
final class WelcomeWindowController {
    static let shared = WelcomeWindowController()

    private let presenter: HostedWindowPresenter
    private let showMonitorSetup: @MainActor (SettingsStore, WMController) -> Void
    private let showSettings: @MainActor (SettingsStore, WMController, SettingsSection) -> Void
    private var onDismiss: (@MainActor () -> Void)?

    init(
        presenter: HostedWindowPresenter = HostedWindowPresenter(),
        showMonitorSetup: @escaping @MainActor (SettingsStore, WMController) -> Void = {
            SettingsWindowController.shared.show(settings: $0, controller: $1, presentMonitorSetup: true)
        },
        showSettings: @escaping @MainActor (SettingsStore, WMController, SettingsSection) -> Void = {
            SettingsWindowController.shared.show(settings: $0, controller: $1, section: $2)
        }
    ) {
        self.presenter = presenter
        self.showMonitorSetup = showMonitorSetup
        self.showSettings = showSettings
    }

    var isVisible: Bool {
        presenter.window != nil
    }

    func show(
        settings: SettingsStore,
        controller: WMController,
        reason: WelcomeReason,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        if !isVisible {
            self.onDismiss = onDismiss
        }
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .resizable]
        presenter.present(
            title: String(localized: "Welcome to OmniWM"),
            styleMask: styleMask,
            contentSize: WelcomeView.minimumSize,
            minSize: NSWindow.frameRect(
                forContentRect: NSRect(origin: .zero, size: WelcomeView.minimumSize),
                styleMask: styleMask
            ).size,
            configure: { window in
                window.collectionBehavior = [.moveToActiveSpace]
                window.standardWindowButton(.closeButton)?.keyEquivalent = "\u{1b}"
            },
            onWillClose: { [weak self] in
                self?.dismiss()
            },
            content: {
                WelcomeView(
                    setup: WelcomeSetup(settings: settings), reason: reason,
                    tourBindings: { [weak controller] in
                        controller?.configScript?.resolveBindings(for: settings.hotkeyBindings).bindings ?? settings
                            .hotkeyBindings
                    },
                    onOpenMonitorSetup: { [weak self, weak controller] in
                        guard let self, let controller else { return }
                        if settings.monitorSetupStatus == .notPresented { settings.monitorSetupStatus = .dismissed }
                        showMonitorSetup(settings, controller)
                    },
                    onOpenSettings: { [weak self, weak controller] section in
                        guard let self, let controller else { return }
                        showSettings(settings, controller, section)
                    },
                    onDone: { [weak self] in
                        self?.presenter.close()
                    }
                )
            }
        )
    }

    private func dismiss() {
        let onDismiss = onDismiss
        self.onDismiss = nil
        onDismiss?()
    }
}

struct WelcomeView: View {
    static let minimumSize = NSSize(width: 620, height: 620)
    private static let quickStartURL = URL(string: "https://omniwm.app/guides/quick-start/")

    @Bindable var setup: WelcomeSetup
    let reason: WelcomeReason
    let tourBindings: () -> [HotkeyBinding]
    let onOpenMonitorSetup: @MainActor () -> Void
    let onOpenSettings: @MainActor (SettingsSection) -> Void
    let onDone: @MainActor () -> Void

    @State private var displayCount = Monitor.current().count
    @AccessibilityFocusState private var headingFocused: Bool

    private var heading: String {
        switch setup.step {
        case .system: String(localized: "Check Your Mac")
        case .profile: String(localized: "Where are you coming from?")
        case .preferences: String(localized: "Make it yours")
        case .tour: String(localized: "Try OmniWM")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 36)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Welcome to OmniWM").font(.callout).foregroundStyle(.secondary)
                    Text(heading).font(.title2.bold()).accessibilityHeading(.h1).accessibilityFocused($headingFocused)
                }
                Spacer()
                if let index = WelcomeSetup.Step.allCases.firstIndex(of: setup.step) {
                    Text("Step \(index + 1) of \(WelcomeSetup.Step.allCases.count)").foregroundStyle(.secondary)
                }
            }
            .padding(24)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch setup.step {
                    case .system: WelcomeSystemChecks()
                    case .profile: profiles
                    case .preferences: preferences
                    case .tour: tour
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .id(setup.step)
            if let message = setup.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle").font(.callout).padding(.horizontal)
                    .accessibilityLabel("Could not save settings: \(message)")
            }
            Divider()
            footer.padding(18)
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(.background)
        .onChange(of: setup.step) { headingFocused = true }
        .onReceive(NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification))
        { _ in
            displayCount = Monitor.current().count
        }
    }

    private var profiles: some View {
        Picker("Starting setup", selection: Binding(get: { setup.preset.profile }, set: setup.select)) {
            ForEach(WelcomeProfile.allCases) { profile in
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.title).font(.headline)
                    Text(profile.detail).font(.callout).foregroundStyle(.secondary).fixedSize(
                        horizontal: false,
                        vertical: true
                    )
                }
                .padding(.vertical, 7)
                .tag(profile)
            }
        }
        .labelsHidden()
        .pickerStyle(.radioGroup)
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(setup.preset.profile.title).font(.headline)
            Picker("Primary controls", selection: $setup.preset.mouseFirst) {
                Text("Mouse first").tag(true)
                Text("Keyboard first").tag(false)
            }.pickerStyle(.segmented)
            Text(setup.preset.mouseFirst
                ? String(localized: "Click to focus and keep custom bindings and available tour shortcuts.")
                : String(localized: "Enable built-in shortcuts. Custom bindings take priority."))
                .font(.callout).foregroundStyle(.secondary)
            Picker("Menu bar", selection: $setup.preset.showBar) {
                Text("macOS menu bar").tag(false)
                Text("OmniShell bar").tag(true)
            }.pickerStyle(.segmented)
            Toggle("Enable animations", isOn: $setup.preset.animations)
            Divider()
            Text("Apply these choices to your windows now. You can undo them on the next page.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var tour: some View {
        if displayCount > 1 {
            Button("Set Up Multiple Displays…", action: onOpenMonitorSetup)
        }
        let bindings = setup.settings.hotkeysEnabled ? tourBindings() : []
        ForEach(WelcomeFeature.allCases) { feature in
            WelcomeFeatureRow(
                feature: feature,
                content: feature.content(
                    bindings: bindings,
                    quakeEnabled: setup.settings.quakeTerminal
                        .enabled,
                    barEnabled: setup.settings.workspaceBar
                        .enabled
                ),
                onOpenSettings: onOpenSettings
            )
        }
        Text(
            "Open this guide again from Help & Links in the OmniWM menu, or search for Welcome in the Command Palette."
        )
        .font(.callout).foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let url = Self.quickStartURL { HelpLink(destination: url) }
            if setup.step != .tour { Button("Skip Setup", action: setup.skip) }
            Spacer()
            switch setup.step {
            case .system:
                Button("Continue") { setup.step = .profile }.keyboardShortcut(.defaultAction)
            case .profile:
                Button("Back") { setup.step = .system }
                Button("Continue") { setup.step = .preferences }.keyboardShortcut(.defaultAction)
            case .preferences:
                Button("Back") { setup.step = .profile }
                Button("Apply Setup", action: setup.apply).keyboardShortcut(.defaultAction)
            case .tour:
                if setup.canUndo { Button("Undo Setup", action: setup.undo) }
                Button("Choose a Style…") { onOpenSettings(.styles) }
                Button(reason.primaryActionTitle, action: onDone).keyboardShortcut(.defaultAction)
            }
        }
    }
}
