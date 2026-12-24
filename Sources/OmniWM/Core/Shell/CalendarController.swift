// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import EventKit

@MainActor
final class CalendarController {
    private static let notifications: [Notification.Name] = [
        .EKEventStoreChanged,
        .NSCalendarDayChanged,
        .NSSystemClockDidChange,
        .NSSystemTimeZoneDidChange,
        NSLocale.currentLocaleDidChangeNotification
    ]

    private let reader: CalendarReader
    private var listening = false
    private var remindersListening = false
    private var remindersVersion = 0
    private var remindersTask: Task<Void, Never>?
    private var remindersActionError: String?
    private var hiddenCalendars: Set<String> = []
    private var monthOffset = 0
    private var version = 0
    private var observers: [NSObjectProtocol] = []
    private var links: [String: URL] = [:]
    private(set) var calendar: ShellCalendar?
    var onChange: (@MainActor (ShellCalendar?) -> Void)?
    private(set) var reminders: ShellReminders?
    private(set) var selectedDay: String?
    var onRemindersChange: (@MainActor (ShellReminders?) -> Void)?

    init(reader: CalendarReader = CalendarReader()) {
        self.reader = reader
    }

    func setListening(_ listening: Bool) {
        guard self.listening != listening else { return }
        self.listening = listening
        if !listening {
            version += 1
            monthOffset = 0
            links = [:]
            publish(nil)
        }
        updateListening()
        if listening { refresh() }
    }

    func setRemindersListening(_ listening: Bool) {
        guard remindersListening != listening else { return }
        remindersListening = listening
        if !listening {
            remindersVersion += 1
            remindersTask?.cancel()
            publishReminders(nil)
        }
        updateListening()
        if listening { refreshReminders() }
    }

    func perform(_ command: ShellRemindersCommand) {
        let selectedDay = selectedDay
        Task { [reader] in
            let result: ShellReminderResult
            switch command {
            case .authorize:
                result = await reader.requestReminderAccess()
            case let .complete(id):
                result = await reader.completeReminder(id)
            case let .add(text):
                result = await reader.addReminder(text, selectedDay: selectedDay, now: Date())
            case .settings:
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                    NSWorkspace.shared.open(url)
                }
                return
            }
            remindersActionError = result.error
            if let error = result.error { Log.shell.error("Reminders action failed: \(error)") }
            if var snapshot = reminders {
                snapshot.error = result.error
                publishReminders(snapshot)
            }
            refreshReminders()
            refresh()
        }
    }

    private func updateListening() {
        guard listening || remindersListening else {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            return
        }
        guard observers.isEmpty else { return }
        observers = Self.notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                    self?.refreshReminders()
                }
            }
        }
    }

    private func refreshReminders() {
        guard remindersListening else { return }
        remindersVersion += 1
        startRemindersRead()
    }

    private func startRemindersRead() {
        guard remindersListening, remindersTask == nil else { return }
        let version = remindersVersion
        remindersTask = Task { [reader] in
            var snapshot = await reader.readReminders()
            let cancelled = Task.isCancelled
            remindersTask = nil
            guard remindersListening else { return }
            if cancelled || version != remindersVersion {
                startRemindersRead()
                return
            }
            if snapshot.error == nil { snapshot.error = remindersActionError }
            publishReminders(snapshot)
        }
    }

    private func publishReminders(_ reminders: ShellReminders?) {
        guard reminders != self.reminders else { return }
        self.reminders = reminders
        onRemindersChange?(reminders)
    }

    func setHiddenCalendars(_ ids: Set<String>) {
        guard ids != hiddenCalendars else { return }
        hiddenCalendars = ids
        refresh()
    }

    func calendarChoices() async -> CalendarChoices {
        await reader.calendarChoices()
    }

    func requestCalendarAccess() async {
        await reader.requestAccess()
        refresh()
    }

    func perform(_ command: ShellCalendarCommand) {
        switch command {
        case .authorize:
            Task { await requestCalendarAccess() }
        case .settings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        case let .open(event):
            if let event, let url = links[event] {
                NSWorkspace.shared.open(url)
            } else if let calendar = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
                NSWorkspace.shared.openApplication(at: calendar, configuration: NSWorkspace.OpenConfiguration())
            }
        case let .month(delta):
            monthOffset = delta == 0 ? 0 : monthOffset + delta
            if delta == 0 { selectedDay = nil }
            refresh()
        case let .day(day):
            guard ShellCalendarDay(day) != nil else { return }
            selectedDay = day
            monthOffset = 0
            refresh()
        }
    }

    private func refresh() {
        guard listening else { return }
        version += 1
        let version = version
        let offset = monthOffset
        let selectedDay = selectedDay
        Task { [reader, hiddenCalendars] in
            var reading = await reader.read(
                monthOffset: offset, now: Date(), selectedDay: selectedDay, hiddenCalendars: hiddenCalendars
            )
            guard version == self.version, self.listening else { return }
            if reading.calendar.reminders?.error == nil { reading.calendar.reminders?.error = remindersActionError }
            self.links = reading.links
            self.publish(reading.calendar)
        }
    }

    private func publish(_ calendar: ShellCalendar?) {
        guard calendar != self.calendar else { return }
        self.calendar = calendar
        onChange?(calendar)
    }
}

actor CalendarReader {
    struct Reading: Sendable {
        var calendar: ShellCalendar
        let links: [String: URL]
    }

    private static let agendaDays = 7
    static let agendaLimit = 100

    private let store = EKEventStore()
    private let operations: Operations?

    init(operations: Operations? = nil) {
        self.operations = operations
    }

    private struct ReminderFetch {
        let id: UUID
        let token: Any
        let continuation: CheckedContinuation<ShellReminders, Never>
        let day: Bool
    }

    private var reminderFetches: [UUID: ReminderFetch] = [:]

    func requestReminderAccess() async -> ShellReminderResult {
        do {
            let granted = try await store.requestFullAccessToReminders()
            return granted ? .success : ShellReminderResult(
                error: "access_\(Self.name(of: EKEventStore.authorizationStatus(for: .reminder)))"
            )
        } catch {
            return ShellReminderResult(error: "authorize_failed: \(String(error.localizedDescription.prefix(512)))")
        }
    }

    func completeReminder(_ id: String) -> ShellReminderResult {
        ShellReminderResult.complete(id: id, access: EKEventStore.authorizationStatus(for: .reminder)) { id in
            guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
                throw ShellReminderError.missing
            }
            guard reminder.calendar.allowsContentModifications else { throw ShellReminderError.readOnly }
            guard !reminder.isCompleted else { return }
            reminder.isCompleted = true
            do {
                try store.save(reminder, commit: true)
            } catch {
                reminder.rollback()
                throw error
            }
        }
    }

    func addReminder(
        _ text: String, selectedDay: String?, now: Date, calendar: Calendar = .autoupdatingCurrent
    ) -> ShellReminderResult {
        let day = selectedDay.flatMap(ShellCalendarDay.init)?.date(in: calendar) ?? now
        let draft = ShellReminderDraft(text, day: day, calendar: calendar)
        let access = operations?.reminderAccess() ?? EKEventStore.authorizationStatus(for: .reminder)
        return ShellReminderResult.add(draft, access: access) { draft in
            if let operations { return try operations.saveReminder(draft) }
            guard let list = store.defaultCalendarForNewReminders() else { throw ShellReminderError.noDefaultList }
            guard list.allowsContentModifications else { throw ShellReminderError.readOnly }
            let reminder = EKReminder(eventStore: store)
            reminder.calendar = list
            reminder.title = draft.title
            reminder.dueDateComponents = draft.due
            try store.save(reminder, commit: true)
        }
    }

    func readReminders(on day: Date? = nil, calendar: Calendar = .autoupdatingCurrent) async -> ShellReminders {
        let status = operations?.reminderAccess() ?? EKEventStore.authorizationStatus(for: .reminder)
        guard status == .fullAccess else { return ShellReminders(access: Self.name(of: status)) }
        let interval = day.flatMap { calendar.dateInterval(of: .day, for: $0) }
        if let operations { return await operations.reminders(interval) }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: ShellReminders(access: "full", error: "cancelled"))
                    return
                }
                if let previous = reminderFetches.values.first(where: { $0.day == (interval != nil) }) {
                    cancelReminderFetch(previous.id)
                }
                let predicate = store.predicateForIncompleteReminders(
                    withDueDateStarting: interval?.start, ending: interval?.end, calendars: nil
                )
                let complete: @Sendable ([EKReminder]?) -> Void = { [weak self] reminders in
                    let snapshot = Self.reminderSnapshot(reminders, interval: interval)
                    Task { await self?.finishReminderFetch(id, snapshot: snapshot) }
                }
                let token = store.fetchReminders(matching: predicate, completion: complete)
                reminderFetches[id] = ReminderFetch(
                    id: id,
                    token: token,
                    continuation: continuation,
                    day: interval != nil
                )
            }
        } onCancel: {
            Task { await self.cancelReminderFetch(id) }
        }
    }

    private func finishReminderFetch(_ id: UUID, snapshot: ShellReminders) {
        guard let pending = reminderFetches.removeValue(forKey: id) else { return }
        let access = Self.name(of: EKEventStore.authorizationStatus(for: .reminder))
        pending.continuation.resume(returning: access == "full" ? snapshot : ShellReminders(access: access))
    }

    private func cancelReminderFetch(_ id: UUID) {
        guard let pending = reminderFetches.removeValue(forKey: id) else { return }
        store.cancelFetchRequest(pending.token)
        pending.continuation.resume(returning: ShellReminders(access: "full", error: "cancelled"))
    }

    private nonisolated static func reminderSnapshot(
        _ reminders: [EKReminder]?,
        interval: DateInterval?
    ) -> ShellReminders {
        guard let reminders else { return ShellReminders(access: "full", error: "read_failed") }
        let calendar = Calendar.autoupdatingCurrent
        let values = reminders.lazy.filter { !$0.isCompleted }.map { reminder in
            let components = reminder.dueDateComponents
            let due = components.flatMap { ($0.calendar ?? calendar).date(from: $0) }
            return ShellReminder(
                id: reminder.calendarItemIdentifier,
                title: reminder.title ?? "",
                list: reminder.calendar.title,
                color: Self.hex(reminder.calendar.cgColor),
                due: due?.timeIntervalSince1970,
                allDay: components.map { $0.hour == nil && $0.minute == nil && $0.second == nil } ?? false,
                priority: reminder.priority,
                canComplete: reminder.calendar.allowsContentModifications
            )
        }
        if let interval {
            let items = values.filter { value in
                value.due
                    .map { $0 >= interval.start.timeIntervalSince1970 && $0 < interval.end.timeIntervalSince1970 } ??
                    false
            }.sorted { $0.precedes($1) }
            return ShellReminders(access: "full", items: items, total: items.count)
        }
        return ShellReminders.bounded(values)
    }

    func calendarChoices() -> CalendarChoices {
        let access = EKEventStore.authorizationStatus(for: .event)
        guard access == .fullAccess else { return CalendarChoices(access: access, calendars: []) }
        let choices = store.calendars(for: .event).map {
            CalendarChoices.Item(
                id: $0.calendarIdentifier,
                title: $0.title,
                account: $0.source.title,
                color: $0.cgColor
            )
        }
        return CalendarChoices(access: access, calendars: choices.sorted(by: CalendarChoices.Item.precedes))
    }

    func requestAccess() async {
        do {
            _ = try await store.requestFullAccessToEvents()
        } catch {
            Log.shell.error("Calendar access was not granted: \(error)")
        }
    }

    func read(
        monthOffset: Int, now: Date, calendar: Calendar = .autoupdatingCurrent,
        selectedDay: String? = nil, hiddenCalendars: Set<String> = []
    ) async -> Reading {
        let status = operations?.eventAccess() ?? EKEventStore.authorizationStatus(for: .event)
        let day = selectedDay.flatMap(ShellCalendarDay.init)?.date(in: calendar)
        var result = ShellCalendar(access: Self.name(of: status), selectedDay: day == nil ? nil : selectedDay)
        let today = calendar.startOfDay(for: now)
        guard let shown = calendar.date(byAdding: .month, value: monthOffset, to: day ?? today),
              let month = calendar.dateInterval(of: .month, for: shown)
        else {
            return Reading(calendar: result, links: [:])
        }
        var marked: Set<Int> = []
        var links: [String: URL] = [:]
        if status == .fullAccess {
            let selected = day.flatMap { calendar.dateInterval(of: .day, for: $0) }
            let interval = selected ?? calendar.date(byAdding: .day, value: Self.agendaDays, to: today)
                .map { DateInterval(start: today, end: $0) }
            let threshold = selected == nil ? now.timeIntervalSince1970 : -.infinity
            let limit = selected == nil ? Self.agendaLimit : Int.max
            if let operations {
                Self.withVisibleCalendars(operations.calendarIDs(), hiding: hiddenCalendars, id: \.self) { ids in
                    marked = Self.markedDays(operations.events(month, ids), in: month, calendar: calendar)
                    if let interval {
                        result.events = operations.eventValues(in: interval, ids: ids, after: threshold, limit: limit)
                    }
                }
            } else {
                Self.withVisibleCalendars(
                    store.calendars(for: .event),
                    hiding: hiddenCalendars,
                    id: \.calendarIdentifier
                ) { calendars in
                    marked = markedDays(in: month, calendar: calendar, calendars: calendars)
                    if let interval {
                        (result.events, links) = eventValues(
                            in: interval, calendars: calendars, after: threshold, limit: limit
                        )
                    }
                }
            }
        }
        if let day { result.reminders = await readReminders(on: day, calendar: calendar) }
        result.month = Self.month(month, now: now, marked: marked, calendar: calendar)
        return Reading(calendar: result, links: links)
    }

    private func markedDays(in month: DateInterval, calendar: Calendar, calendars: [EKCalendar]?) -> Set<Int> {
        var marked: Set<Int> = []
        for event in events(in: month, calendars: calendars) {
            var day = max(calendar.startOfDay(for: event.startDate), month.start)
            let until = max(min(event.endDate, month.end), day.addingTimeInterval(1))
            while day < until {
                marked.insert(calendar.component(.day, from: day))
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return marked
    }

    private func eventValues(
        in interval: DateInterval, calendars: [EKCalendar]?, after threshold: TimeInterval, limit: Int
    ) -> (events: [ShellCalendarEvent], links: [String: URL]) {
        let time = DateFormatter()
        time.timeStyle = .short
        time.dateStyle = .none
        let dayLabel = DateFormatter()
        dayLabel.dateStyle = .medium
        dayLabel.timeStyle = .none
        dayLabel.doesRelativeDateFormatting = true
        var events: [ShellCalendarEvent] = []
        var links: [String: URL] = [:]
        for event in self.events(in: interval, calendars: calendars)
            .lazy.filter({ $0.endDate.timeIntervalSince1970 > threshold }).prefix(limit)
        {
            let id = "\(event.calendarItemIdentifier)@\(Int(event.startDate.timeIntervalSince1970))"
            links[id] = Self.link(to: event)
            events.append(ShellCalendarEvent(
                id: id,
                title: event.title ?? "",
                calendar: event.calendar.title,
                color: Self.hex(event.calendar.cgColor),
                start: event.startDate.timeIntervalSince1970,
                end: event.endDate.timeIntervalSince1970,
                allDay: event.isAllDay,
                location: event.location.flatMap { $0.isEmpty ? nil : $0 },
                time: event.isAllDay ? "" : time.string(from: event.startDate),
                day: dayLabel.string(from: event.startDate)
            ))
        }
        return (events, links)
    }

    private func events(in interval: DateInterval, calendars: [EKCalendar]?) -> [EKEvent] {
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: calendars)
        return store.events(matching: predicate)
            .filter { event in
                event.status != .canceled
                    && event.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
            }
            .sorted { $0.startDate < $1.startDate }
    }

    private nonisolated static func hex(_ color: CGColor?) -> String {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let color = color?.converted(to: space, intent: .defaultIntent, options: nil),
              let components = color.components, components.count >= 3
        else {
            return "#8E8E93"
        }
        let bytes = components.prefix(3).map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
    }

    private static func link(to event: EKEvent) -> URL? {
        let item = event.calendarItemIdentifier
        guard event.hasRecurrenceRules else { return URL(string: "ical://ekevent/\(item)?method=show&options=more") }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return URL(string: "ical://ekevent/\(format.string(from: event.startDate))/\(item)?method=show&options=more")
    }
}
