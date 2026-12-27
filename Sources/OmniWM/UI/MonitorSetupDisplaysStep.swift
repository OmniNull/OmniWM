// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct MonitorSetupDisplaysStep: View {
    @Binding var arrangesAutomatically: Bool
    let monitors: [Monitor]
    let replacesCustomMap: Bool
    let animationsEnabled: Bool
    let identificationOverlayController: MonitorIdentificationOverlayController

    private var labels: [Monitor.ID: MonitorDisplayLabel] {
        MonitorSettingsTabModel.displayLabels(for: monitors)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            MonitorSetupExplanation(
                title: "Is this how they stand on your desk?",
                text: "Shortcuts, the mouse and windows you move follow this picture. If something is off, drag your displays into place in Display Settings."
            )
            desk
            arranging
        }
    }

    private var desk: some View {
        MonitorSetupCard {
            HStack(alignment: .center, spacing: 18) {
                if monitors.isEmpty {
                    Label("No displays detected", systemImage: "display.trianglebadge.exclamationmark")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 130)
                } else {
                    MonitorArrangementCanvas(
                        monitors: monitors, displayLabels: labels, height: 130, showsNumbers: true
                    )
                }
                VStack(alignment: .leading, spacing: 10) {
                    Button("Show Numbers on Screens") {
                        identificationOverlayController.show(monitors: monitors, displayLabels: labels)
                    }
                    .disabled(monitors.isEmpty)
                    .accessibilityHint("Briefly shows each display’s number on its screen.")
                    Button("Open Display Settings…", action: MonitorSetupSystemSettings.openArrangement)
                }
            }

            if let hint {
                Label(hint, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if replacesCustomMap {
                Text("Your Custom Map gets switched off, so directions follow this picture. It stays saved.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var arranging: some View {
        MonitorSetupCard {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(isOn: $arrangesAutomatically) {
                        HStack(spacing: 8) {
                            Text("Arrange Displays Automatically")
                            MonitorSetupBadge(text: "Recommended")
                        }
                    }
                    .settingsField(.monitorsArrangeAutomatically)

                    Text(
                        "Side by side on your desk, corner to corner while OmniWM runs. Windows that scroll off one display then never show up on the next. macOS puts your displays back when OmniWM quits."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    if arrangesAutomatically {
                        Text("Mouse Warp comes with it: the pointer crosses the way your displays stand.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Link("How to arrange them by hand", destination: MonitorSetupSystemSettings.manualGuide)
                            .font(.callout)
                    }
                }
                MonitorSetupStaircaseIllustration(
                    displayCount: max(2, monitors.count), animationsEnabled: animationsEnabled
                )
                .frame(width: 210, height: 130)
            }
        }
    }

    private var hint: String? {
        if monitors.count < 2 { return "Connect at least two displays to continue." }
        guard MonitorSetupDraft.touchOnlyAtCorners(monitors) else { return nil }
        return "Here they touch only at their corners. If you built that staircase by hand, arrange them the way they really stand. OmniWM does the staircase for you."
    }
}
