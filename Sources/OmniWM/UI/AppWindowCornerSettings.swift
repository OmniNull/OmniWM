// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Accessibility
import AppKit
import SwiftUI

struct AppWindowCornerSettings: View {
    @Bindable var preferences: GlobalWindowCornerPreferences

    private enum Selection: Hashable {
        case systemDefault
        case custom
    }

    var body: some View {
        if hasExternalConfiguration {
            externalConfigurationEditor
        } else {
            HStack {
                Text("Corners of all Mac windows")
                Spacer(minLength: 12)
                choice("As macOS does", .systemDefault)
                choice("Your own", .custom)
            }
            .disabled(preferences.isManaged)

            if selection == .custom {
                cornerEditor(commitsChanges: true)
            }
        }

        statusContent

        SettingsCaption(
            "Also for windows OmniWM leaves alone. Quit and reopen an app to see it. Apps that draw their own frame may ignore it."
        )
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            preferences.refresh()
        }
        .onDisappear {
            preferences.cancelSliderEditing()
        }
        .onChange(of: preferences.errorMessage) { _, message in
            guard let message else { return }
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private var selection: Selection {
        switch preferences.state {
        case .systemDefault:
            .systemDefault
        case .custom:
            .custom
        case .mixed,
             .malformed,
             .outOfRange:
            .custom
        }
    }

    private func choice(_ title: String, _ choice: Selection) -> some View {
        Button {
            if choice == .custom { preferences.chooseCustom() } else { preferences.chooseSystemDefault() }
        } label: {
            SettingsChip(title: title, isSelected: selection == choice)
        }
        .buttonStyle(.plain)
    }

    private var radiusText: String {
        AppWindowCornerRadiusFormatting.string(for: preferences.draftRadius)
    }

    private var hasExternalConfiguration: Bool {
        switch preferences.state {
        case .mixed,
             .malformed,
             .outOfRange:
            true
        case .systemDefault,
             .custom:
            false
        }
    }

    private var externalConfigurationEditor: some View {
        Group {
            HStack {
                Text("Corners of all Mac windows")
                Spacer(minLength: 12)
                Text("Set somewhere else").foregroundStyle(.secondary)
            }
            Text(externalConfigurationReason).font(.callout).foregroundStyle(.orange)

            cornerEditor(commitsChanges: false)

            HStack {
                Button("As macOS Does") {
                    preferences.chooseSystemDefault()
                }
                Button("Use These") {
                    preferences.chooseCustom()
                }
            }
            .disabled(preferences.isManaged)
        }
    }

    private var externalConfigurationReason: String {
        switch preferences.state {
        case .mixed:
            "The two macOS corner preferences do not match."
        case .malformed:
            "A macOS corner preference has an invalid value."
        case .outOfRange:
            "The existing macOS corner value is outside OmniWM’s supported range."
        case .systemDefault,
             .custom:
            ""
        }
    }

    private func cornerEditor(commitsChanges: Bool) -> some View {
        Group {
            HStack {
                Text("How it looks")
                Spacer(minLength: 12)
                AppWindowCornerPreview(radius: preferences.draftRadius)
            }
            HStack {
                Text("Radius")
                Spacer(minLength: 12)
                HStack {
                    Slider(
                        value: radiusBinding(commitsChanges: commitsChanges),
                        in: GlobalWindowCornerPreferences.radiusRange,
                        step: 0.5
                    ) {
                        Text("Corner Radius")
                    } onEditingChanged: { editing in
                        if editing {
                            preferences.beginSliderEditing()
                        } else if commitsChanges {
                            preferences.endSliderEditing()
                        } else {
                            preferences.cancelSliderEditing()
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("System-wide window corner radius")
                    .accessibilityValue(radiusText)
                    .accessibilityHint(
                        "Changes standard Mac app windows system-wide. Fully quit and reopen affected apps to apply."
                    )

                    SettingsValueText(text: radiusText, width: 72)
                }
            }
            .disabled(preferences.isManaged)
        }
    }

    private func radiusBinding(commitsChanges: Bool) -> Binding<Double> {
        Binding(
            get: { preferences.draftRadius },
            set: { radius in
                if commitsChanges {
                    preferences.sliderValueChanged(radius)
                } else {
                    preferences.updateDraftRadius(radius)
                }
            }
        )
    }

    @ViewBuilder
    private var statusContent: some View {
        if preferences.isManaged {
            ManagedSettingLabel()
        }

        if let errorMessage = preferences.errorMessage {
            Text(errorMessage)
                .font(.caption)
                .foregroundStyle(.red)
        } else if let successMessage = preferences.successMessage {
            Label(successMessage, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        }
    }
}

enum AppWindowCornerRadiusFormatting {
    static func string(for radius: Double) -> String {
        guard radius != 0 else { return "Square" }
        let formattedRadius = radius.formatted(.number.precision(.significantDigits(1 ... 6)))
        return "\(formattedRadius) pt"
    }
}

private struct AppWindowCornerPreview: View {
    let radius: Double

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.background)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(.separator, lineWidth: 1)
            }
            .frame(width: 180, height: 140)
            .shadow(color: .black.opacity(0.16), radius: 8, y: 4)
            .padding(10)
            .accessibilityHidden(true)
    }
}
