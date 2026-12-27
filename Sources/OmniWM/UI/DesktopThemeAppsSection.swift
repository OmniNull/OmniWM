// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct DesktopThemeAppsSection: View {
    @Bindable var settings: AppThemingSettings
    let controller: WMController
    let showReview: (AppThemingReview) -> Void
    @State private var problem: String?
    @State private var copiedChatGPTVariant: String?

    private var apps: DesktopThemeApps {
        controller.appTheming.desktopApps
    }

    var body: some View {
        Section("Desktop theme apps") {
            ForEach(DesktopThemeApp.allCases) { app in
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(app.name, isOn: Binding(
                        get: { settings.values[keyPath: app.setting].enabled },
                        set: { settings.values[keyPath: app.setting].enabled = $0 }
                    ))
                    .settingsField(appField(app))
                    description(app)
                    if settings.values[keyPath: app.setting].enabled {
                        liveSyncSetting(app)
                        Text(
                            verbatim: apps
                                .status[app] ?? String(localized: "Choose a desktop theme to apply its colors.")
                        )
                        .foregroundStyle(.secondary).font(.caption).textSelection(.enabled)
                        if apps.selection != nil { actions(app) }
                        if app == .chatGPT, apps.canCopyChatGPTTheme, let copiedChatGPTVariant {
                            Text(verbatim: copiedChatGPTVariant).font(.caption).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .alert("Desktop theme", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(verbatim: problem ?? "") }
        .onChange(of: apps.selection) { copiedChatGPTVariant = nil }
        .onChange(of: apps.canCopyChatGPTTheme) { copiedChatGPTVariant = nil }
    }

    private func appField(_ app: DesktopThemeApp) -> SettingsFieldID {
        switch app {
        case .antigravity: SettingsFieldID.appThemingAntigravityEnabled
        case .appleTerminal: SettingsFieldID.appThemingAppleTerminalEnabled
        case .chatGPT: SettingsFieldID.appThemingChatGPTEnabled
        case .chrome: SettingsFieldID.appThemingChromeEnabled
        case .cursor: SettingsFieldID.appThemingCursorEnabled
        case .iTerm2: SettingsFieldID.appThemingITerm2Enabled
        case .lattice: SettingsFieldID.appThemingLatticeEnabled
        case .obsidian: SettingsFieldID.appThemingObsidianEnabled
        case .vsCode: SettingsFieldID.appThemingVsCodeEnabled
        case .xcode: SettingsFieldID.appThemingXcodeEnabled
        case .zed: SettingsFieldID.appThemingZedEnabled
        }
    }

    @ViewBuilder private func liveSyncSetting(_ app: DesktopThemeApp) -> some View {
        if app == .xcode || app == .chrome {
            let keyPath = app == .xcode ? \SettingsExport.AppTheming.liveXcode : \.liveChrome
            Toggle("Apply theme changes to open app", isOn: Binding(
                get: { settings.values[keyPath: keyPath] },
                set: { settings.values[keyPath: keyPath] = $0 }
            ))
            .settingsField(app == .xcode ? .appThemingLiveXcode : .appThemingLiveChrome)
            if settings.values[keyPath: keyPath] {
                SettingsCaption(
                    "Live sync briefly opens the app’s theme controls. It uses Accessibility access."
                )
            }
        }
    }

    @ViewBuilder private func description(_ app: DesktopThemeApp) -> some View {
        switch app {
        case .chatGPT:
            SettingsCaption(
                "Picking a theme saves both palettes for ChatGPT’s next launch. Apply to Open ChatGPT briefly opens Appearance to recolor the current window."
            )
        case .appleTerminal:
            SettingsCaption(
                "Updates background, text and cursor colors in the OmniWM Desktop profile and tabs using it. Allow Automation when macOS asks."
            )
        case .iTerm2:
            SettingsCaption(
                "Select OmniWM Desktop from iTerm2’s Profiles menu once. iTerm2 watches the generated Dynamic Profile for changes."
            )
            Text(verbatim: DesktopTerminalProfile.iTermPath).font(.caption.monospaced()).textSelection(.enabled)
        case .vsCode,
             .cursor,
             .antigravity:
            SettingsCaption(
                "Updates the editor, syntax highlighting, and workbench when you pick a desktop theme."
            )
            if let path = app.editorSettingsPath {
                Text(verbatim: path).font(.caption.monospaced()).textSelection(.enabled)
            }
        case .obsidian:
            SettingsCaption(
                "Choose your vault, then enable OmniWM Desktop in Obsidian → Appearance → CSS snippets. Obsidian reloads its colors as the theme changes."
            )
        case .lattice:
            SettingsCaption(
                "Lattice 0.33.0 or later reloads OmniWM’s light and dark palettes automatically. Review the initial palette selection to allow updates."
            )
            ForEach([DesktopLatticeTheme.settingsPath, DesktopLatticeTheme.themesPath], id: \.self) { path in
                Text(verbatim: path).font(.caption.monospaced()).textSelection(.enabled)
            }
        case .zed:
            SettingsCaption(
                "Choose OmniWM Desktop Light or OmniWM Desktop Dark in Zed’s Theme Selector. Set both variants in Zed to follow macOS appearance."
            )
            Text(verbatim: DesktopZedTheme.path).font(.caption.monospaced()).textSelection(.enabled)
        case .xcode,
             .chrome:
            liveThemeDescription(app)
        }
    }

    @ViewBuilder private func liveThemeDescription(_ app: DesktopThemeApp) -> some View {
        switch app {
        case .xcode:
            if settings.values.liveXcode {
                SettingsCaption("Live sync imports or selects an OmniWM theme in Xcode 27.")
            } else {
                SettingsCaption(
                    "After generating a theme, reopen Xcode and choose OmniWM Desktop in its appearance or theme settings. Reopen Xcode to load subsequent updates."
                )
            }
        case .chrome:
            if settings.values.liveChrome {
                SettingsCaption("Enable Developer mode once in chrome://extensions for the profile you use.")
            } else {
                SettingsCaption(
                    "Open chrome://extensions, enable Developer mode, then choose Load unpacked and select the generated folder. After colors change, load the folder again."
                )
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder private func actions(_ app: DesktopThemeApp) -> some View {
        HStack {
            applyButton(app)
            if app == .obsidian {
                Button("Choose Vault…") { chooseObsidianVault() }
                    .settingsField(.appThemingObsidianVault)
                if let vault = settings.values.obsidianVault {
                    Text(verbatim: (vault as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).textSelection(.enabled)
                }
            }
            if app == .chrome {
                Button("Show Chrome Theme Folder") {
                    let path = (DesktopChromeTheme.directory as NSString).expandingTildeInPath
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
                .disabled(!FileManager.default.fileExists(
                    atPath: (DesktopChromeTheme.directory as NSString).expandingTildeInPath + "/manifest.json"
                ))
            }
            if app == .chatGPT { chatGPTActions }
            if apps.fileConflicts[app] != nil {
                Button("Review and Replace…") {
                    do { if let review = try apps.fileReview(app) { showReview(review) } }
                    catch { problem = error.localizedDescription }
                }
            }
            if (app == .appleTerminal && apps.terminalConflict) || (app == .chatGPT && apps.chatGPTConflict) {
                Button("Use OmniWM Colors") { apps.adoptColors(app) }
            }
        }
    }

    @ViewBuilder private func applyButton(_ app: DesktopThemeApp) -> some View {
        if app == .chatGPT {
            if apps.canApplyToOpenChatGPT {
                Button("Apply to Open ChatGPT") { apps.applyToOpenChatGPT() }
            } else if !apps.canCopyChatGPTTheme, !apps.chatGPTConflict {
                Button("Save Theme") { apps.apply(.chatGPT) }
            }
        } else if app != .obsidian || settings.values.obsidianVault != nil {
            Button("Apply") { apps.apply(app) }
        }
    }

    @ViewBuilder private var chatGPTActions: some View {
        if apps.canCopyChatGPTTheme {
            Menu("Copy Theme for ChatGPT") {
                Button("Copy Light Theme") { copyChatGPTTheme(dark: false) }
                Button("Copy Dark Theme") { copyChatGPTTheme(dark: true) }
            } primaryAction: {
                if let selection = apps.selection { copyChatGPTTheme(dark: selection.dark) }
            }
        }
        if apps.canRelaunchChatGPT {
            Button("Relaunch ChatGPT") {
                Task {
                    do { try await apps.relaunchChatGPT() }
                    catch { problem = error.localizedDescription }
                }
            }
        }
    }

    private func chooseObsidianVault() {
        let panel = NSOpenPanel()
        panel.message = String(localized: "Choose a folder you have already opened as an Obsidian vault.")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if let vault = settings.values.obsidianVault { panel.directoryURL = URL(fileURLWithPath: vault) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let directory = AppThemeOutputPolicy.resolve(url)
        guard DesktopObsidianTheme.configDirectory(in: directory) != nil else {
            problem = String(localized: "The selected folder has no .obsidian configuration folder.")
            return
        }
        settings.values.obsidianVault = directory.path
    }

    private func copyChatGPTTheme(dark: Bool) {
        do {
            let text = try apps.chatGPTImportText(dark: dark)
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else {
                copiedChatGPTVariant = nil
                problem = String(localized: "Could not copy the theme to the clipboard.")
                return
            }
            copiedChatGPTVariant = dark
                ?
                String(
                    localized: "Dark theme copied. In ChatGPT Settings → Appearance, choose Import for the dark theme and paste."
                )
                :
                String(
                    localized: "Light theme copied. In ChatGPT Settings → Appearance, choose Import for the light theme and paste."
                )
        } catch {
            copiedChatGPTVariant = nil
            problem = error.localizedDescription
        }
    }
}
