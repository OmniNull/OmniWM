// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourSample: View {
    private static let natural = CGSize(width: 364, height: 1_000)
    private static let month: CGFloat = 204
    private static let titleBar: CGFloat = 20
    private static let senders = [
        ("Lisbon Hotel", "Your booking is confirmed"), ("Mia", "Dinner on Friday?"), ("Library", "Two books are due"),
        ("Tom", "Tickets are here!"), ("Railway", "Your seats"), ("Garden club", "Seeds for spring")
    ]
    private static let covers: [(Color, Color)] = [
        (.pink, .purple), (.mint, .teal), (.orange, .yellow), (.cyan, .blue),
        (.red, .pink), (.green, .mint), (.purple, .indigo), (.yellow, .red)
    ]

    let window: TourScene.Window
    let size: CGSize
    let ready: Bool

    private var unit: CGFloat {
        size.width / Self.natural.width
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch window {
            case .story:
                artwork(.reader)
            case .photo:
                artwork(.landscape).padding(.top, Self.titleBar * unit)
                scaled(WelcomeSampleTitleBar(title: window.title, unit: 1))
            default:
                scaled(content.frame(maxHeight: .infinity, alignment: .top))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(Color(white: 0.12))
        .clipShape(.rect(cornerRadius: 8))
    }

    private func scaled(_ content: some View) -> some View {
        content.frame(width: Self.natural.width, height: Self.natural.height, alignment: .topLeading)
            .scaleEffect(unit, anchor: .topLeading)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    @ViewBuilder private var content: some View {
        switch window {
        case .story,
             .photo:
            EmptyView()
        case .calendar:
            VStack(spacing: 0) {
                WelcomeSampleTitleBar(title: window.app, unit: 1)
                WelcomeSampleCalendar(date: .now, unit: 1).frame(height: Self.month)
            }
        case .mail:
            HStack(alignment: .top, spacing: 0) {
                inbox.frame(width: 140).frame(maxHeight: .infinity, alignment: .top).background(Color(white: 0.16))
                message
            }
        case .notes:
            note(["Book the ferry", "Call Mia", "Pack the camera", "Water the plants"], done: 2)
        case .list:
            note(["Bread", "Olive oil", "Lemons", "Coffee"], done: 1)
        case .music:
            VStack(alignment: .leading, spacing: 10) {
                lights
                Text(window.title).font(.system(size: 17, weight: .bold))
                LazyVGrid(columns: Array(repeating: GridItem(spacing: 8), count: 4), spacing: 8) {
                    ForEach(Self.covers.indices, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 7)
                            .fill(.linearGradient(
                                colors: [Self.covers[index].0, Self.covers[index].1], startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            .padding(12)
        }
    }

    private func artwork(_ artwork: SettingsDisplayPicture.Artwork) -> some View {
        Canvas { context, size in
            context.drawWindow(CGRect(origin: .zero, size: size), radius: 0, artwork: artwork, ready: ready)
        }
    }

    private var lights: some View {
        HStack(spacing: 4) {
            ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 6, height: 6) }
        }
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 3) {
            lights
            Text(window.title).font(.system(size: 13, weight: .bold)).padding(.vertical, 4)
            ForEach(Self.senders.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.senders[index].0).font(.system(size: 8.5, weight: .semibold))
                    Text(Self.senders[index].1).font(.system(size: 7.5)).opacity(0.65)
                }
                .lineLimit(1)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(index == 0 ? Color.blue : .clear, in: .rect(cornerRadius: 5))
            }
        }
        .padding(9)
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(Self.senders[0].1).font(.system(size: 13, weight: .bold)).lineLimit(1)
            lines([1, 0.9, 0.6])
            artwork(.landscape).frame(height: 92).clipShape(.rect(cornerRadius: 7))
            lines([0.95, 1, 0.45])
        }
        .padding(EdgeInsets(top: 34, leading: 16, bottom: 0, trailing: 16))
    }

    private func lines(_ shares: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(shares.indices, id: \.self) { index in
                Capsule().fill(.white.opacity(0.32)).frame(width: 190 * shares[index], height: 4)
            }
        }
    }

    private func note(_ entries: [String], done: Int) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            lights
            Text(window.title).font(.system(size: 21, weight: .bold))
            ForEach(entries.indices, id: \.self) { index in
                HStack(spacing: 9) {
                    Image(systemName: index < done ? "checkmark.circle.fill" : "circle").foregroundStyle(.yellow)
                    Text(entries[index]).opacity(index < done ? 0.5 : 1)
                }
                .font(.system(size: 13, weight: .medium))
            }
        }
        .lineLimit(1)
        .padding(14)
    }
}

struct TourAppIcon: View {
    let window: TourScene.Window
    let size: CGFloat

    private var look: (symbol: String, color: Color) {
        switch window {
        case .story: ("book.fill", .orange)
        case .photo: ("photo.fill", .teal)
        case .mail: ("envelope.fill", .blue)
        case .calendar: ("calendar", .red)
        case .notes,
             .list: ("note.text", .yellow)
        case .music: ("music.note", .pink)
        }
    }

    var body: some View {
        Image(systemName: look.symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(look.color.gradient, in: .rect(cornerRadius: size * 0.24))
    }
}
