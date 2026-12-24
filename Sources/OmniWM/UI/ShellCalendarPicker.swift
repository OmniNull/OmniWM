// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import EventKit
import SwiftUI

struct ShellCalendarPicker: View {
    let editor: ShellDesktopEditor
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Calendars", isExpanded: $expanded) {
            if expanded {
                CalendarList(editor: editor)
            }
        }
        .disabled(editor.snapshot == nil)
    }
}

private struct CalendarList: View {
    let editor: ShellDesktopEditor
    @State private var choices: CalendarChoices?
    @State private var revision = 0

    private var controller: CalendarController {
        editor.controller.calendarController
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let choices {
                switch choices.access {
                case .fullAccess:
                    calendars(choices.calendars)
                case .notDetermined:
                    SettingsCaption("Allow calendar access to choose which events appear in OmniShell.")
                    Button("Allow Calendar Access…") {
                        self.choices = nil
                        Task {
                            await controller.requestCalendarAccess()
                            revision += 1
                        }
                    }
                default:
                    SettingsCaption("OmniShell needs full calendar access to show events.")
                    Button("Open Calendar Privacy Settings…") { controller.perform(ShellCalendarCommand.settings) }
                }
            } else {
                ProgressView("Loading calendars…")
            }
        }
        .task(id: revision) {
            let next = await controller.calendarChoices()
            if !Task.isCancelled { choices = next }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            revision += 1
        }
    }

    @ViewBuilder
    private func calendars(_ items: [CalendarChoices.Item]) -> some View {
        if items.isEmpty {
            SettingsCaption("No event calendars found.")
        } else {
            SettingsCaption("Show events and month dots from these calendars in every style. Reminders are unchanged.")
            ForEach(items) { item in
                Toggle(isOn: visible(item.id)) {
                    HStack {
                        if let color = item.color {
                            Image(systemName: "circle.fill").foregroundStyle(Color(cgColor: color))
                        }
                        Text(item.title)
                        Text(item.account).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private func visible(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !editor.configuration.config.hiddenCalendars.contains(id) },
            set: { visible in
                editor.perform { try await editor.configuration.setCalendar(id, hidden: !visible) }
            }
        )
    }
}
