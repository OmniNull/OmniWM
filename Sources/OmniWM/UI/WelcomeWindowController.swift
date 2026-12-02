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

struct WelcomeFeatureContent: Equatable {
    enum Shortcut: Equatable {
        case assigned(String)
        case unassigned(String)
    }

    let shortcut: Shortcut?
    let detail: String
}

enum WelcomeFeature: CaseIterable, Identifiable {
    case barMenus
    case commandPalette
    case quakeTerminal
    case widgetPermissions

    var id: Self {
        self
    }

    var title: String {
        switch self {
        case .barMenus: String(localized: "Bar Menus")
        case .commandPalette: String(localized: "Command Palette")
        case .quakeTerminal: String(localized: "Quake Terminal")
        case .widgetPermissions: String(localized: "Widget Permissions")
        }
    }

    var systemImage: String {
        switch self {
        case .barMenus: "menubar.rectangle"
        case .commandPalette: "magnifyingglass"
        case .quakeTerminal: "terminal"
        case .widgetPermissions: "network.badge.shield.half.filled"
        }
    }

    var actionTitle: String {
        switch self {
        case .barMenus: String(localized: "Read Guide")
        case .commandPalette: String(localized: "Keyboard Shortcuts…")
        case .quakeTerminal: String(localized: "Quake Terminal Settings…")
        case .widgetPermissions: String(localized: "Network & Permissions…")
        }
    }

    var destination: SettingsSection? {
        switch self {
        case .barMenus: nil
        case .commandPalette: .hotkeys
        case .quakeTerminal: .quakeTerminal
        case .widgetPermissions: .network
        }
    }

    var guideURL: URL? {
        let path = switch self {
        case .barMenus: "features/command-palette/#menu-anywhere"
        case .commandPalette: "features/command-palette/"
        case .quakeTerminal: "features/quake-terminal/"
        case .widgetPermissions: "omnishell/configuration/development/#permissions"
        }
        return URL(string: "https://omniwm.app/\(path)")
    }

    private var command: HotkeyCommand? {
        switch self {
        case .barMenus: .openMenuAnywhere
        case .commandPalette: .openCommandPalette
        case .quakeTerminal: .presentation(.quakeTerminal)
        case .widgetPermissions: nil
        }
    }

    func content(bindings: [HotkeyBinding], quakeEnabled: Bool, barEnabled: Bool = true) -> WelcomeFeatureContent {
        let trigger = command.map { command in
            bindings.first { $0.command == command && !$0.binding.isUnassigned }?.binding ?? .unassigned
        }
        let shortcut = trigger.map { trigger -> WelcomeFeatureContent.Shortcut in
            let text = HotkeySettingsDisplayModel.displayString(for: trigger)
            return trigger.isUnassigned ? .unassigned(text) : .assigned(text)
        }
        let tryIt: String? = if case let .assigned(text) = shortcut {
            String(localized: "Press \(text) to try it now.")
        } else {
            nil
        }
        let detail = switch self {
        case .barMenus where !barEnabled:
            String(localized: "Menu Anywhere opens the active app’s menus at the pointer.")
        case .barMenus where tryIt == nil:
            String(
                localized: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer."
            )
        case .barMenus:
            String(
                localized: "The Apple button on the bar opens the Apple menu, and the app name opens that app's menus. Menu Anywhere opens them at the pointer; try it in another app."
            )
        case .commandPalette:
            sentences(
                String(localized: "Search windows, apps, files, the clipboard, app menus and OmniWM commands."),
                tryIt
            )
        case .quakeTerminal:
            sentences(
                String(
                    localized: "A terminal that drops down over any app, on any Space. Choose Ghostty, Kitty or foot."
                ),
                quakeEnabled ? tryIt : String(localized: "Turn it on in Quake Terminal Settings.")
            )
        case .widgetPermissions:
            String(
                localized: "Widgets ask the first time they contact a server, and programs ask before they run. Weather and Lyrics have their own switches."
            )
        }
        return WelcomeFeatureContent(shortcut: shortcut, detail: detail)
    }

    private func sentences(_ first: String, _ second: String?) -> String {
        second.map { "\(first) \($0)" } ?? first
    }
}

@MainActor
final class WelcomeWindowController {
    static let shared = WelcomeWindowController()

    private let presenter: HostedWindowPresenter
    private let showSettings: @MainActor (SettingsStore, WMController, SettingsSection) -> Void
    private var onDismiss: (@MainActor () -> Void)?

    init(
        presenter: HostedWindowPresenter = HostedWindowPresenter(),
        showSettings: @escaping @MainActor (SettingsStore, WMController, SettingsSection) -> Void = {
            SettingsWindowController.shared.show(settings: $0, controller: $1, section: $2)
        }
    ) {
        self.presenter = presenter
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
                    settings: settings,
                    reason: reason,
                    tourBindings: { [weak controller] in
                        guard settings.hotkeysEnabled else { return [] }
                        return controller?.configScript?.resolveBindings(for: settings.hotkeyBindings).bindings
                            ?? settings.hotkeyBindings
                    },
                    onOpenMonitorSetup: { [weak controller] in
                        guard let controller else { return }
                        if settings.monitorSetupStatus == .notPresented { settings.monitorSetupStatus = .dismissed }
                        SettingsWindowController.shared.show(
                            settings: settings, controller: controller, presentMonitorSetup: true
                        )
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
    enum Step { case system, setup, tour }

    @State private var step: Step
    @State private var setup: WelcomeSetup
    @State private var didApplySetup = false
    @State private var displayCount = Monitor.current().count
    @AccessibilityFocusState private var headingFocused: Bool

    static let minimumSize = NSSize(width: 620, height: 721)
    private static let brandColor = Color(red: 182 / 255, green: 101 / 255, blue: 69 / 255)
    private static let quickStartURL = URL(string: "https://omniwm.app/guides/quick-start/")

    let reason: WelcomeReason
    let tourBindings: () -> [HotkeyBinding]
    let onOpenMonitorSetup: @MainActor () -> Void
    let onOpenSettings: @MainActor (SettingsSection) -> Void
    let onDone: @MainActor () -> Void

    init(
        settings: SettingsStore, reason: WelcomeReason, initialStep: Step = .system,
        tourBindings: @escaping () -> [HotkeyBinding],
        onOpenMonitorSetup: @escaping @MainActor () -> Void,
        onOpenSettings: @escaping @MainActor (SettingsSection) -> Void,
        onDone: @escaping @MainActor () -> Void
    ) {
        _step = State(initialValue: initialStep)
        _setup = State(initialValue: WelcomeSetup(settings: settings))
        self.reason = reason
        self.tourBindings = tourBindings
        self.onOpenMonitorSetup = onOpenMonitorSetup
        self.onOpenSettings = onOpenSettings
        self.onDone = onDone
    }

    private var title: String {
        switch step {
        case .system: String(localized: "Check Your Mac")
        case .setup: String(localized: "Choose a starting setup")
        case .tour: String(localized: "Try OmniWM")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: OmniWMBrandMark.statusItemImage(pointSize: 44))
                    .renderingMode(.template)
                    .foregroundStyle(Self.brandColor)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.bold())
                    .accessibilityHeading(.h1)
                    .accessibilityFocused($headingFocused)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case .system:
                        WelcomeSystemChecks()
                    case .setup:
                        setupForm
                    case .tour:
                        tour
                    }
                }
                .padding(24)
            }
            .id(step)
            if let message = setup.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .padding([.horizontal, .bottom])
            }

            Divider()

            HStack(spacing: 12) {
                if let quickStartURL = Self.quickStartURL {
                    HelpLink(destination: quickStartURL)
                }
                if step != .tour {
                    Button("Skip Setup") {
                        setup.clearError()
                        step = .tour
                    }
                }
                Spacer()
                switch step {
                case .system:
                    Button("Continue") { step = .setup }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                case .setup:
                    Button("Back") {
                        setup.clearError()
                        step = .system
                    }
                    Button("Apply Setup") {
                        if setup.apply() {
                            didApplySetup = true
                            step = .tour
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                case .tour:
                    if setup.canUndo {
                        Button("Undo Setup") {
                            if setup.undo() {
                                didApplySetup = false
                                step = .setup
                            }
                        }
                    }
                    Button("Choose a Style…") { onOpenSettings(.styles) }
                        .buttonStyle(.bordered)
                    Button(reason.primaryActionTitle, action: onDone)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .background(.background)
        .onChange(of: step) { headingFocused = true }
        .onReceive(NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification))
        { _ in
            displayCount = Monitor.current().count
        }
    }

    @ViewBuilder private var tour: some View {
        let bindings = tourBindings()
        let quakeEnabled = setup.settings.quakeTerminal.enabled
        if didApplySetup, let prompt = trySetupPrompt(bindings) {
            Text(prompt)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if displayCount > 1 {
            Button("Set Up Multiple Displays…", action: onOpenMonitorSetup)
        }
        ForEach(WelcomeFeature.allCases) { feature in
            WelcomeFeatureRow(
                feature: feature,
                content: feature.content(
                    bindings: feature == .quakeTerminal && !quakeEnabled ? setup.settings.hotkeyBindings : bindings,
                    quakeEnabled: quakeEnabled,
                    barEnabled: setup.settings.workspaceBar.enabled
                ),
                onOpenSettings: onOpenSettings
            )
        }
        Text("Reopen Welcome from Help & Links in the OmniWM menu or from the Command Palette.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func trySetupPrompt(_ bindings: [HotkeyBinding]) -> String? {
        if setup.preset.mouseFirst {
            return String(localized: "Try dragging a tiled window by its title bar in another app.")
        }
        guard let trigger = bindings.first(where: { $0.command == .focus(.left) && !$0.binding.isUnassigned })?.binding
        else { return nil }
        let shortcut = HotkeySettingsDisplayModel.displayString(for: trigger)
        return String(localized: "With tiled windows in front, press \(shortcut) to focus the window to the left.")
    }

    private var setupForm: some View {
        @Bindable var setup = setup
        return VStack(alignment: .leading, spacing: 16) {
            Picker("Starting setup", selection: Binding(get: { setup.preset.profile }, set: setup.select)) {
                ForEach(WelcomeProfile.allCases) { profile in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(profile.title).font(.headline)
                        Text(profile.detail).foregroundStyle(.secondary)
                    }
                    .tag(profile)
                    .padding(.vertical, 4)
                }
            }
            .labelsHidden()
            .pickerStyle(.radioGroup)

            Toggle("Replace built-in shortcuts", isOn: $setup.preset.replaceShortcuts)
            Text("This includes changes you made to shortcuts that come with OmniWM.")
                .font(.callout)
                .foregroundStyle(.secondary)

            DisclosureGroup("Customise") {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Primary controls", selection: $setup.preset.mouseFirst) {
                        Text("Mouse first").tag(true)
                        Text("Keyboard first").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Menu bar", selection: $setup.preset.showBar) {
                        Text("macOS menu bar").tag(false)
                        Text("OmniShell bar").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Enable animations", isOn: $setup.preset.animations)
                }
                .padding(.top, 8)
            }
        }
    }
}

private struct WelcomeFeatureRow: View {
    let feature: WelcomeFeature
    let content: WelcomeFeatureContent
    let onOpenSettings: @MainActor (SettingsSection) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: feature.systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(feature.title).font(.headline)
                    Spacer(minLength: 0)
                    switch content.shortcut {
                    case let .assigned(shortcut):
                        Text(shortcut)
                            .font(.callout)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.tertiary))
                    case let .unassigned(label):
                        Text(label)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    case nil:
                        EmptyView()
                    }
                }
                Text(content.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if let guideURL = feature.guideURL {
                        Link("Read Guide", destination: guideURL).accessibilityLabel("Read the \(feature.title) guide")
                    }
                    Spacer()
                    if let destination = feature.destination {
                        Button(feature.actionTitle) { onOpenSettings(destination) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
}
