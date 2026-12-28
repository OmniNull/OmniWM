// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import SwiftUI

struct MonitorSetupGuide: View {
    private enum Step: Int, CaseIterable {
        case displays
        case workspaceHomes

        var title: String {
            switch self {
            case .displays: "Your Displays"
            case .workspaceHomes: "Give Every Display a Workspace"
            }
        }

        var icon: String {
            switch self {
            case .displays: "display.2"
            case .workspaceHomes: "rectangle.3.group"
            }
        }
    }

    @Bindable private var settings: SettingsStore
    @Bindable private var controller: WMController
    private let onFinish: () -> Void
    private let onSkip: () -> Void

    @State private var step = Step.displays
    @State private var draft: MonitorSetupDraft
    @State private var draftMonitors: [Monitor]
    @State private var liveMonitors: [Monitor]
    @State private var identificationOverlayController: MonitorIdentificationOverlayController
    @AccessibilityFocusState private var headingFocused: Bool

    init(
        settings: SettingsStore,
        controller: WMController,
        monitors: [Monitor],
        onFinish: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        let sortedMonitors = MonitorSettingsTabModel.sortedMonitors(settings.monitors.managedDisplays(in: monitors))
        self.settings = settings
        self.controller = controller
        self.onFinish = onFinish
        self.onSkip = onSkip
        _draft = State(initialValue: MonitorSetupDraft(monitors: sortedMonitors, settings: settings))
        _draftMonitors = State(initialValue: sortedMonitors)
        _liveMonitors = State(initialValue: sortedMonitors)
        _identificationOverlayController = State(initialValue: MonitorIdentificationOverlayController())
    }

    private var canContinue: Bool {
        guard draft.isMade(for: liveMonitors), liveMonitors.count > 1 else { return false }
        return step == .displays || draft.hasWorkspaceCoverage(in: liveMonitors)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                stepContent
                    .padding(28)
            }
            Divider()
            footer
        }
        .frame(width: 760, height: 620)
        .background(.background)
        .onAppear {
            controller.serviceLifecycleManager.setMonitorSetupOpen(true)
            headingFocused = true
            refreshLiveMonitors()
        }
        .onChange(of: step) { _, _ in
            identificationOverlayController.hide()
            headingFocused = true
        }
        .onReceive(
            NotificationCenter.default
                .publisher(for: NSApplication.didChangeScreenParametersNotification)
        ) { _ in
            refreshLiveMonitors()
        }
        .onDisappear {
            controller.serviceLifecycleManager.setMonitorSetupOpen(false)
            identificationOverlayController.hide()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(step.title, systemImage: step.icon)
                    .font(.title2.bold())
                    .accessibilityHeading(.h1)
                    .accessibilityFocused($headingFocused)

                Spacer()

                Text("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProgressView(
                value: Double(step.rawValue + 1),
                total: Double(Step.allCases.count)
            )
            .accessibilityLabel("Monitor setup progress")
            .accessibilityValue("Step \(step.rawValue + 1) of \(Step.allCases.count)")
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
    }

    @ViewBuilder
    private var stepContent: some View {
        if draft.isMade(for: liveMonitors) {
            switch step {
            case .displays:
                MonitorSetupDisplaysStep(
                    arrangesAutomatically: $draft.arrangesAutomatically,
                    monitors: liveMonitors,
                    replacesCustomMap: settings.monitors.routingMode == .custom,
                    animationsEnabled: controller.motionPolicy.animationsEnabled,
                    identificationOverlayController: identificationOverlayController
                )
            case .workspaceHomes:
                MonitorSetupWorkspaceHomesStep(
                    draft: $draft,
                    draftMonitors: draftMonitors,
                    liveMonitors: liveMonitors
                )
            }
        } else {
            monitorConfigurationChangedContent
        }
    }

    private var monitorConfigurationChangedContent: some View {
        ContentUnavailableView {
            Label("Displays Changed", systemImage: "display.trianglebadge.exclamationmark")
        } description: {
            Text("A display was connected or disconnected while setup was open.")
        } actions: {
            Button("Restart with Current Displays", action: restartWithCurrentDisplays)
        }
        .frame(minHeight: 260)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Skip for Now") {
                identificationOverlayController.hide()
                controller.serviceLifecycleManager.answerDisplayArrangement()
                onSkip()
            }
            .keyboardShortcut(.cancelAction)

            Spacer()

            switch step {
            case .displays:
                Button("Continue") { step = .workspaceHomes }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
            case .workspaceHomes:
                Button("Back") { step = .displays }
                Button("Finish", action: finish)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
                    .settingsField(.monitorsArrangeAutomatically, .routingMode, .workspaces)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }

    private func refreshLiveMonitors() {
        liveMonitors = MonitorSettingsTabModel.sortedMonitors(
            settings.monitors.managedDisplays(in: Monitor.current())
        )
        if !draft.isMade(for: liveMonitors) { identificationOverlayController.hide() }
    }

    private func restartWithCurrentDisplays() {
        var restarted = MonitorSetupDraft(monitors: liveMonitors, settings: settings)
        restarted.arrangesAutomatically = draft.arrangesAutomatically
        draft = restarted
        draftMonitors = liveMonitors
        step = .displays
        identificationOverlayController.hide()
    }

    private func finish() {
        guard canContinue else { return }
        let workspaceConfigurationsChanged = settings.workspaces.configurations != draft.workspaceConfigurations
        settings.applyMonitorSetup(
            arrangesDisplays: draft.arrangesAutomatically,
            workspaceConfigurations: draft.workspaceConfigurations
        )
        if workspaceConfigurationsChanged {
            controller.updateWorkspaceConfig()
        }
        controller.resetMouseWarpTransientState()
        controller.serviceLifecycleManager.answerDisplayArrangement()
        settings.monitorSetupStatus = .completed
        identificationOverlayController.hide()
        onFinish()
    }
}
