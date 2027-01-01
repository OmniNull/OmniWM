// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct WelcomeSampleDesktop: View {
    enum Way: CaseIterable {
        case fit, keep
    }

    enum Sample: CaseIterable {
        case story, photo, calendar
    }

    let way: Way
    let hasOpened: Bool
    let ready: Bool
    var date = Date.now

    static let menuBarHeight: CGFloat = 0.045
    static let gap: CGFloat = 0.016
    static let peek: CGFloat = 0.036

    static func frame(of sample: Sample, way: Way, hasOpened: Bool, in size: CGSize) -> CGRect {
        let gap = size.width * gap
        let area = CGRect(origin: .zero, size: size)
            .divided(atDistance: size.height * menuBarHeight, from: .minYEdge).remainder
            .insetBy(dx: gap, dy: gap)
        let half = (area.width - gap) / 2
        let left = CGRect(x: area.minX, y: area.minY, width: half, height: area.height)
        let right = left.offsetBy(dx: half + gap, dy: 0)
        switch (way, sample) {
        case (.fit, .story): return left
        case (.fit, .photo):
            guard hasOpened else { return right }
            return CGRect(x: right.minX, y: right.minY, width: half, height: (right.height - gap) / 2)
        case (.fit, .calendar):
            let height = (right.height - gap) / 2
            return CGRect(x: right.minX, y: right.maxY - height, width: half, height: height)
        case (.keep, _):
            guard hasOpened else {
                return sample == .story ? left : sample == .photo ? right : right.offsetBy(dx: half + gap, dy: 0)
            }
            let width = (area.width - size.width * peek - gap) / 2
            let end = CGRect(x: area.maxX - width, y: area.minY, width: width, height: area.height)
            let steps: CGFloat = sample == .calendar ? 0 : sample == .photo ? 1 : 2
            return end.offsetBy(dx: -steps * (width + gap), dy: 0)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var backdrop = context
                    backdrop.drawBackdrop(
                        ready ? .wallpaper : nil, in: CGRect(origin: .zero, size: size), radius: 0
                    )
                }
                menuBar(height: proxy.size.height * Self.menuBarHeight)
                ForEach(Sample.allCases, id: \.self) { sample in
                    let frame = Self.frame(of: sample, way: way, hasOpened: hasOpened, in: proxy.size)
                    window(sample, unit: proxy.size.width / 532)
                        .frame(width: frame.width, height: frame.height)
                        .clipShape(.rect(cornerRadius: proxy.size.width * 0.013))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                        .scaleEffect(sample == .calendar && !hasOpened && way == .fit ? 0.6 : 1)
                        .opacity(sample == .calendar && !hasOpened ? 0 : 1)
                        .offset(x: frame.minX, y: frame.minY)
                }
            }
        }
        .aspectRatio(532 / 313, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.18)) }
        .accessibilityHidden(true)
    }

    private func menuBar(height: CGFloat) -> some View {
        HStack(spacing: height * 0.7) {
            Image(systemName: "apple.logo")
            Text(hasOpened ? "Calendar" : "Photos").fontWeight(.bold)
            ForEach(["File", "Edit", "View", "Window"], id: \.self) { Text($0) }
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "magnifyingglass")
            Text(date, format: .dateTime.hour().minute())
        }
        .font(.system(size: height * 0.58))
        .foregroundStyle(.white)
        .padding(.horizontal, height * 0.7)
        .frame(height: height)
        .background(.black.opacity(0.32))
    }

    @ViewBuilder private func window(_ sample: Sample, unit: CGFloat) -> some View {
        switch sample {
        case .story:
            Canvas { context, size in
                context.drawWindow(CGRect(origin: .zero, size: size), radius: 0, artwork: .reader, ready: ready)
            }
        case .photo:
            VStack(spacing: 0) {
                WelcomeSampleTitleBar(title: "Crossings", unit: unit)
                Canvas { context, size in
                    context.drawWindow(CGRect(origin: .zero, size: size), radius: 0, artwork: .landscape, ready: ready)
                }
            }
        case .calendar:
            VStack(spacing: 0) {
                WelcomeSampleTitleBar(title: "Calendar", unit: unit)
                WelcomeSampleCalendar(date: date, unit: unit)
            }
        }
    }
}

private struct WelcomeSampleTitleBar: View {
    let title: String
    let unit: CGFloat

    var body: some View {
        ZStack {
            HStack(spacing: 4 * unit) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in
                    Circle().fill(color).frame(width: 6 * unit, height: 6 * unit)
                }
                Spacer()
            }
            Text(title).font(.system(size: 8 * unit, weight: .semibold))
        }
        .padding(.horizontal, 8 * unit)
        .frame(height: 20 * unit)
        .foregroundStyle(.white)
        .background(Color(red: 0.16, green: 0.17, blue: 0.2))
    }
}

private struct WelcomeSampleCalendar: View {
    let date: Date
    let unit: CGFloat

    private var calendar: Calendar {
        .current
    }

    private var weeks: [[Int?]] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let count = calendar.range(of: .day, in: .month, for: date)?.count
        else { return [] }
        let first = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let cells = Array(repeating: Int?.none, count: first) + (1 ... count).map(Optional.some)
        return stride(from: 0, to: cells.count, by: 7).map { start in
            (0 ..< 7).map { cells.indices.contains(start + $0) ? cells[start + $0] : nil }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let row = max(1, (proxy.size.height - 38 * unit) / 7)
            let text = min(9 * unit, row * 0.62)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4 * unit) {
                    Text(date, format: .dateTime.month(.wide))
                    Text(date, format: .dateTime.year()).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.4))
                }
                .font(.system(size: 14 * unit, weight: .bold))
                .frame(height: 28 * unit)
                days(symbols, height: row, size: text * 0.8).foregroundStyle(.white.opacity(0.55))
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    days(week.map { $0.map(String.init) ?? "" }, height: row, size: text)
                }
            }
            .padding(.horizontal, 12 * unit)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .background(Color(red: 0.11, green: 0.12, blue: 0.15))
    }

    private var symbols: [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return (0 ..< 7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
    }

    private func days(_ values: [String], height: CGFloat, size: CGFloat) -> some View {
        let today = String(calendar.component(.day, from: date))
        return HStack(spacing: 0) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                Text(value)
                    .font(.system(size: size, weight: value == today ? .bold : .medium))
                    .frame(maxWidth: .infinity)
                    .background {
                        if value == today {
                            Circle().fill(Color(red: 1, green: 0.42, blue: 0.38)).frame(
                                width: size * 1.8,
                                height: size * 1.8
                            )
                        }
                    }
            }
        }
        .frame(height: height)
    }
}
