// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct BarCity: Equatable, Hashable, Sendable {
    var label: String
    var zone: String
}

extension ShellDesktopEditor {
    static let weatherWidgets: Set<String> = ["weather", "calendar", "control-center"]

    private var citiesTarget: ShellSettingsWriteQueue.Target {
        .init(profile: selectedStyle, path: ["widgets", "world-clock", "zones"])
    }

    var cities: [BarCity] {
        pending(citiesTarget) ?? snapshot.map {
            ShellWidgetSettingsModel.clocks(config: $0.config).map { BarCity(label: $0.label, zone: $0.zone) }
        } ?? []
    }

    func setCities(_ cities: [BarCity]) {
        let style = selectedStyle
        writes.submit(cities, for: citiesTarget) { [self] in
            try await configuration.setWidgetOptions(
                $0.map { ShellWorldClockEntry(label: $0.label, zone: $0.zone) }, widget: "world-clock", key: "zones",
                profile: style
            )
            await reload()
        }
    }

    private static let weatherTarget = ShellSettingsWriteQueue.Target(profile: "", path: ["weather"])

    var weatherPlace: ShellWeatherChoice? {
        pending(Self.weatherTarget) ?? weather
    }

    func loadWeather() async {
        do { weather = try await ShellWeatherChoice(configuration.sharedWeather()) }
        catch { problem = error.localizedDescription }
    }

    func weatherField(_ place: ShellWeatherChoice) -> SettingsField<ShellWeatherChoice> {
        field(inEveryStyle: true, read: { [self] in weatherPlace ?? place }, write: { [self] in
            guard $0.valid else { return }
            writes.submit($0, for: Self.weatherTarget) { [self] in
                try await configuration.setWeather($0.stored)
                weather = $0
            }
        })
    }
}

struct BarCityRows: View {
    private static let shownMatches = 5
    private static let limit = 64

    let editor: BarEditor
    @State private var isAdding = false
    @State private var search = ""

    var body: some View {
        let cities = editor.desktop.cities
        VStack(alignment: .leading, spacing: 10) {
            TimelineView(.everyMinute) { timeline in
                VStack(spacing: 10) {
                    ForEach(cities.indices, id: \.self) { index in
                        BarCityRow(
                            city: cities[index], date: timeline.date, canRemove: cities.count > 1,
                            rename: { name in change("Name") { $0[index].label = name } },
                            move: index == 0 ? nil : { change("Order") { $0.swapAt(index, index - 1) } },
                            remove: { change("Remove \(cities[index].label)") { $0.remove(at: index) } }
                        )
                    }
                }
            }
            if isAdding { matches }
            else {
                Button { isAdding = true } label: {
                    Label("Add City…", systemImage: "plus").fontWeight(.medium)
                        .foregroundStyle(SettingsTint.blue.color).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(cities.count >= Self.limit)
            }
        }
    }

    private var matches: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "_")
        let zones = TimeZone.knownTimeZoneIdentifiers.filter { $0.localizedStandardContains(query) }
            .prefix(query.isEmpty ? 0 : Self.shownMatches)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SettingsSearchBox(text: $search, prompt: "Find a city") { if let first = zones.first { add(first) } }
                    .frame(height: 32)
                    .background(.primary.opacity(0.08), in: .capsule)
                Button("Cancel") { close() }.buttonStyle(BarButtonStyle())
            }
            ForEach(zones, id: \.self) { zone in
                Button { add(zone) } label: {
                    HStack {
                        Text(Self.name(of: zone))
                        Text(zone.split(separator: "/").first.map(String.init) ?? "").foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "plus").foregroundStyle(SettingsTint.blue.color)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private static func name(of zone: String) -> String {
        (zone.split(separator: "/").last.map(String.init) ?? zone).replacingOccurrences(of: "_", with: " ")
    }

    private func add(_ zone: String) {
        let name = Self.name(of: zone)
        change("Add \(name)") { $0.append(BarCity(label: name, zone: zone)) }
        close()
    }

    private func close() {
        withAnimation(.snappy) {
            isAdding = false
            search = ""
        }
    }

    private func change(_ name: String, _ edit: (inout [BarCity]) -> Void) {
        let desktop = editor.desktop
        var cities = desktop.cities
        edit(&cities)
        editor.perform(name, read: { desktop.cities }, write: desktop.setCities, to: cities)
    }
}

private struct BarCityRow: View {
    let city: BarCity
    let date: Date
    let canRemove: Bool
    let rename: (String) -> Void
    let move: (() -> Void)?
    let remove: () -> Void
    @State private var name: String?

    var body: some View {
        let zone = TimeZone(identifier: city.zone) ?? .current
        HStack(spacing: 12) {
            BarClockFace(date: date, zone: zone).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                TextField("Name", text: Binding(get: { name ?? city.label }, set: { name = $0 }))
                    .textFieldStyle(.plain).fontWeight(.medium).onSubmit(save)
                Text(difference(to: zone)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(date.formatted(Date.FormatStyle(timeZone: zone).hour().minute()))
                .font(.system(size: 19, weight: .medium)).monospacedDigit()
            if let move {
                button("chevron.up", action: move).help("Earlier on the bar")
            }
            button("minus.circle", action: remove).disabled(!canRemove).help("Remove \(city.label)")
        }
        .onDisappear(perform: save)
    }

    private func button(_ icon: String, action: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, action) } label: {
            Image(systemName: icon).frame(width: 24, height: 24).foregroundStyle(.secondary).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func save() {
        let text = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = nil
        if !text.isEmpty, text != city.label { rename(text) }
    }

    private func difference(to zone: TimeZone) -> String {
        let seconds = zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)
        var there = Calendar(identifier: .gregorian)
        there.timeZone = zone
        let here = Calendar(identifier: .gregorian)
        let days = there.component(.weekday, from: date) - here.component(.weekday, from: date)
        let day = days == 0 ? "Today" : days == 1 || days == -6 ? "Tomorrow" : "Yesterday"
        guard seconds != 0 else { return day + " · Same time" }
        let hours = (Double(seconds) / 3600)
            .formatted(.number.sign(strategy: .always()).precision(.fractionLength(0 ... 2)))
        return "\(day) · \(hours) h"
    }
}

private struct BarClockFace: View {
    let date: Date
    let zone: TimeZone

    var body: some View {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let hour = time.hour ?? 0, minute = time.minute ?? 0
        let isDay = (6 ..< 19).contains(hour)
        return Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            let ink: Color = isDay ? .black.opacity(0.75) : .white.opacity(0.9)
            context.fill(Path(ellipseIn: bounds), with: .color(
                isDay ? Color(red: 1, green: 0.83, blue: 0.66) : Color(red: 0.16, green: 0.2, blue: 0.42)
            ))
            func hand(_ turn: Double, _ length: CGFloat, _ width: CGFloat) {
                let angle = turn * 2 * .pi - .pi / 2
                let middle = CGPoint(x: bounds.midX, y: bounds.midY)
                var path = Path()
                path.move(to: middle)
                path.addLine(to: CGPoint(
                    x: middle.x + cos(angle) * bounds.width * length, y: middle.y + sin(angle) * bounds.width * length
                ))
                context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand((Double(hour % 12) + Double(minute) / 60) / 12, 0.24, 2.4)
            hand(Double(minute) / 60, 0.36, 1.6)
        }
        .accessibilityHidden(true)
    }
}

struct BarWeatherRows: View {
    let desktop: ShellDesktopEditor
    let context: SettingsControlContext
    @State private var enteringCity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let place = desktop.weatherPlace {
                let field = desktop.weatherField(place)
                SettingsControlRow(title: "Place", field: field, context: context) {
                    SettingsChipsControl(
                        field: mode(field), context: context,
                        choices: [
                            SettingsChoice(value: false, label: "City"),
                            SettingsChoice(value: true, label: "Coordinates")
                        ]
                    )
                }
                if place.coordinates, !enteringCity {
                    number("Latitude", field.map(\.latitude), -90 ... 90)
                    number("Longitude", field.map(\.longitude), -180 ... 180)
                } else {
                    SettingsControlRow(title: "City", field: field, context: context) {
                        ShellOptionText(
                            title: "City", isLong: false, limit: 128,
                            field: field.map(get: \.city, set: { place, city in
                                place.city = city
                                place.coordinates = false
                            }),
                            context: context
                        )
                    }
                }
                SettingsControlRow(title: "Temperature", field: field, context: context) {
                    SettingsChipsControl(
                        field: field.map(\.fahrenheit), context: context,
                        choices: [
                            SettingsChoice(value: false, label: "°C"), SettingsChoice(value: true, label: "°F")
                        ]
                    )
                }
                .disabled(!place.valid)
                number("Look again every", field.map(\.refreshMinutes), 5 ... (24 * 60), step: 5, unit: "min")
                    .disabled(!place.valid)
                SettingsCaption("Counts for Weather, Calendar and Control Center in every style.")
            } else { ProgressView().controlSize(.small) }
        }
        .task { await desktop.loadWeather() }
        .onChange(of: desktop.weatherPlace?.coordinates) { enteringCity = false }
    }

    private func number(
        _ title: String, _ field: SettingsField<Double>, _ range: ClosedRange<Double>, step: Double = 0.01,
        unit: String = "°"
    ) -> some View {
        SettingsControlRow(title: title, field: field, context: context) {
            SettingsSliderControl(
                title: title, field: field, context: context,
                range: SettingsNumberRange(range: range, step: step, unit: unit), digits: 7
            )
        }
    }

    private func mode(_ field: SettingsField<ShellWeatherChoice>) -> SettingsField<Bool> {
        SettingsField(
            read: { field.read().coordinates && !enteringCity }, mark: .init(),
            write: { coordinates in
                var next = field.read()
                next.coordinates = coordinates
                enteringCity = !next.valid
                if next.valid, next != field.read() { field.write(next) }
            },
            capture: field.capture
        )
    }
}

struct BarProblems: View {
    let desktop: ShellDesktopEditor

    var body: some View {
        let failures = desktop.writes.failures, broken = desktop.metadataProblem
        if desktop.problem != nil || !failures.isEmpty || broken != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let broken { row(broken) { EmptyView() } }
                if let problem = desktop.problem {
                    row(problem) {
                        if desktop.snapshot == nil {
                            Button("Try Again") {
                                desktop.problem = nil
                                Task { await desktop.follow() }
                            }
                        } else {
                            Button("OK") { desktop.problem = nil }
                        }
                    }
                }
                ForEach(Array(failures.keys), id: \.self) { target in
                    row("\(ShellDesktopWriteTitle.title(target, editor: desktop)): \(failures[target] ?? "")") {
                        Button("Try Again") { desktop.writes.retry(target) }
                        Button("Leave It") { desktop.writes.discard(target) }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsPanel(cornerRadius: 14, tint: .coral)
        }
    }

    private func row(_ text: String, @ViewBuilder buttons: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            buttons()
        }
    }
}
