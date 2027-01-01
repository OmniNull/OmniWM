// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import EventKit
import SwiftUI

struct ShellCalendarRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    @State private var choices: CalendarChoices?
    @State private var revision = 0

    private var controller: CalendarController {
        desktop.controller.calendarController
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch choices?.access {
            case nil: ProgressView().controlSize(.small)
            case .fullAccess: calendars(choices?.calendars ?? [])
            case .notDetermined where PrivacyAccess.questionsAreBlocked: note(FeatureAccess.outOfReach)
            case .notDetermined:
                note("OmniWM can show your events once macOS lets it.")
                Button("Set Up Calendar Events…") {
                    choices = nil
                    Task {
                        await controller.requestCalendarAccess()
                        revision += 1
                    }
                }
                .buttonStyle(BarButtonStyle())
            default:
                note("macOS keeps your calendars from OmniWM.")
                Button("Open System Settings…") { controller.perform(ShellCalendarCommand.settings) }
                    .buttonStyle(BarButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: revision) {
            let next = await controller.calendarChoices()
            if !Task.isCancelled { choices = next }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            revision += 1
        }
    }

    @ViewBuilder private func calendars(_ items: [CalendarChoices.Item]) -> some View {
        if items.isEmpty { note("There are no calendars on this Mac.") }
        else {
            SettingsCaption("Events from these calendars show in every style. Reminders always show.")
            ForEach(items) { item in
                let field = desktop.showsCalendar(item.id), named = context.withUndoName(item.title)
                HStack(spacing: 9) {
                    Circle().fill(item.color.map { Color(cgColor: $0) } ?? .secondary).frame(width: 10, height: 10)
                    Text(item.title).lineLimit(1)
                    Text(item.account).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 8)
                    SettingsSwitchControl(title: item.title, field: field, context: named)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
