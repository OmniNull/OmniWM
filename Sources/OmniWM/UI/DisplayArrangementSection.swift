// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

extension DisplayArranger.Status {
    var text: String {
        switch self {
        case .off: "Waiting until OmniWM manages your windows."
        case .notNeeded: "On. Nothing had to move."
        case .arranged: "On. Your displays are corner to corner until OmniWM quits."
        case .displaySettingsOpen: "Paused while Display Settings is open."
        case .changedElsewhere: "Paused, because another app changed your displays."
        case let .refused(refusal): refusal.text
        }
    }

    var icon: String {
        switch self {
        case .off: "circle"
        case .notNeeded,
             .arranged: "checkmark.circle.fill"
        case .changedElsewhere,
             .displaySettingsOpen: "pause.circle"
        case .refused: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .arranged,
             .notNeeded: .green
        case .refused: .orange
        case .changedElsewhere,
             .displaySettingsOpen,
             .off: .secondary
        }
    }

    var retryTitle: String? {
        switch self {
        case .changedElsewhere: "Resume"
        case .refused(.movedElsewhere),
             .refused(.refusedByMacOS): "Try Again"
        default: nil
        }
    }
}

extension DisplayArranger.Refusal {
    fileprivate var text: String {
        switch self {
        case .mirroredDisplay: "Not possible while your displays mirror each other."
        case .withheldDisplay: "Not possible while OmniWM leaves one of your displays alone."
        case .unidentifiedDisplay: "Not possible right now. macOS can't tell your displays apart."
        case .unreachableDisplay: "Not possible. One display can't be reached from the others, see Custom Map."
        case .refusedByMacOS: "macOS refused to move your displays."
        case .movedElsewhere: "macOS put your displays somewhere else, so OmniWM left them alone."
        }
    }
}

struct DisplayArrangementSection: View {
    @Bindable var settings: SettingsStore
    let arranger: DisplayArranger
    let monitors: [Monitor]
    let labels: [Monitor.ID: MonitorDisplayLabel]
    let selected: Monitor.ID?
    let onSelect: (Monitor.ID) -> Void
    let onRunSetup: () -> Void

    var body: some View {
        Section("Displays") {
            if monitors.isEmpty {
                Text("No monitors detected.")
                    .foregroundStyle(.secondary)
            } else {
                MonitorArrangementCanvas(
                    monitors: monitors, displayLabels: labels, selected: selected, onSelect: onSelect
                )
            }

            Toggle("Arrange Displays Automatically", isOn: Bindable(settings.monitors).arrangesAutomatically)
                .id("Arrange Displays Automatically")
                .settingsField(.monitorsArrangeAutomatically)

            if settings.monitors.arrangesAutomatically || arranger.status != .off {
                HStack {
                    Label(arranger.status.text, systemImage: arranger.status.icon)
                        .foregroundStyle(arranger.status.color)
                    Spacer()
                    if let title = arranger.status.retryTitle {
                        Button(title) { arranger.resume() }
                    }
                }
                .font(.callout)
            }

            SettingsCaption(
                "Arrange your displays in System Settings the way they stand on your desk. While OmniWM runs, it keeps them corner to corner, so no window shows up on the display beside it. Shortcuts and the mouse follow your desk. macOS puts the displays back when OmniWM quits."
            )

            HStack {
                Button("Open Display Settings…", action: MonitorSetupSystemSettings.openArrangement)
                Spacer()
                Button("Run Monitor Setup…", action: onRunSetup)
            }
        }
        .id("Displays")
    }
}
