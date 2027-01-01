// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import SwiftUI

struct TourPage: View {
    static let size = NSSize(width: 1_060, height: 700)
    static let lessonWidth: CGFloat = 812
    private static let margin: CGFloat = 30

    let tour: TourModel
    let open: (TourTarget) -> Void
    let canTry: (TourPart) -> Bool
    let tryOut: (TourPart) -> Void

    var body: some View {
        ScaledPage(natural: Self.size) {
            HStack(spacing: 0) {
                parts
                if tour.isComplete { end } else {
                    lesson(tour.lesson).frame(width: Self.lessonWidth, height: Self.size.height)
                }
            }
        }
        .onAppear { if tour.pace == .ended, !tour.isComplete { tour.play() } }
    }

    private var parts: some View {
        let course = tour.course
        return VStack(alignment: .leading, spacing: 3) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Explore OmniWM").font(.system(size: 15, weight: .bold))
                Text(hint).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .padding(EdgeInsets(top: 0, leading: 9, bottom: 10, trailing: 0))
            ForEach(TourPart.groups, id: \.0) { title, parts in
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(EdgeInsets(top: 9, leading: 9, bottom: 3, trailing: 0))
                ForEach(parts) { entry($0, titled: course.title($0)) }
            }
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 48, leading: 12, bottom: 18, trailing: 12))
        .frame(width: Self.size.width - Self.lessonWidth, height: Self.size.height, alignment: .topLeading)
        .background(.primary.opacity(0.04))
        .overlay(alignment: .trailing) { Divider() }
    }

    private var hint: String {
        tour.isRequired ? "\(TourPart.allCases.count) short examples, one by one." : "Pick what you’d like to see."
    }

    private func entry(_ part: TourPart, titled title: String) -> some View {
        let isCurrent = part == tour.part && !tour.isComplete
        return Button { tour.show(part) } label: {
            HStack(spacing: 9) {
                Image(systemName: part.icon).frame(width: 20)
                Text(title)
                Spacer(minLength: 0)
                if tour.seen.contains(part) {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.green))
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 9)
            .frame(height: 34)
            .background(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 9))
            .contentShape(.rect(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .disabled(!tour.isOpen(part))
    }

    func lesson(_ lesson: TourLesson) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TourStage(tour: tour, film: lesson.film)
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tour.course.title(tour.part)).font(.system(size: 22, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(lesson.text).font(.system(size: 13.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 322, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(lesson.rows.indices, id: \.self) { TourRow(row: lesson.rows[$0], index: $0, tour: tour) }
                    if let control = lesson.control {
                        TourControls(control: control, tour: tour, open: open)
                            .padding(.horizontal, 8).padding(.top, lesson.rows.isEmpty ? 2 : 5)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .padding(.top, 17)
            Spacer(minLength: 8)
            footer
        }
        .padding(EdgeInsets(top: 20, leading: Self.margin, bottom: 20, trailing: Self.margin))
        .onChange(of: lesson.film) { _, film in tour.adopt(film) }
        .onChange(of: tour.isStill) { tour.play() }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if !tour.isRequired { Button("Done", action: tour.leave).buttonStyle(.link) }
            Text("\(tour.part.rawValue + 1) of \(TourPart.allCases.count)").font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            if canTry(tour.part) {
                Button("Try It Yourself") { tryOut(tour.part) }.buttonBorderShape(.capsule).controlSize(.large)
            }
            WelcomeMainButton(title: tour.isLast && !tour.isRequired ? "Finish" : "Next", action: tour.next)
        }
    }

    private var end: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 60)).foregroundStyle(.green)
            Text("That’s the tour").font(.system(size: 24, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text("Play any part again whenever you like.\nExplore OmniWM is in the menu, under More.")
                .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            WelcomeMainButton(title: "Done", action: tour.leave).padding(.top, 10)
        }
        .frame(width: Self.lessonWidth, height: Self.size.height)
    }
}

private struct TourStage: View {
    let tour: TourModel
    let film: TourFilm

    private var title: String {
        switch tour.pace {
        case .playing: "Pause"
        case .paused: "Continue"
        case .ended: tour.isStill ? "Start Over" : "Play Again"
        }
    }

    var body: some View {
        let ready = SettingsPictureLibrary.preparation == nil
        if tour.isStill, tour.part != .widgets {
            TourStills(film: film, ready: ready)
        } else {
            TourDesk(scene: tour.scene, ready: ready, change: tour.take).overlay(alignment: .bottomTrailing) {
                Button(action: tour.togglePause) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 27)
                        .background(.black.opacity(0.62), in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(10)
            }
        }
    }
}

private struct TourRow: View {
    let row: TourLesson.Row
    let index: Int
    let tour: TourModel

    private var isPressed: Bool {
        tour.row == index
    }

    var body: some View {
        HStack(spacing: 10) {
            if let icon = row.icon {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 26)
                    .foregroundStyle(isPressed ? AnyShapeStyle(Color.tourAccent) : AnyShapeStyle(.primary))
            } else if let keys = row.keys {
                TourKeys(shortcut: keys, isPressed: isPressed)
            } else {
                Text("No key yet").font(.system(size: 12)).foregroundStyle(.tertiary)
            }
            Text(row.text).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .background(
            isPressed ? AnyShapeStyle(Color.tourAccent.opacity(0.16)) : AnyShapeStyle(.clear),
            in: .rect(cornerRadius: 9)
        )
    }
}

private struct TourStills: View {
    private static let gap: CGFloat = 16

    let film: TourFilm
    let ready: Bool

    var body: some View {
        let width = (TourScene.size.width - Self.gap) / 2, scale = width / TourScene.size.width
        HStack(spacing: Self.gap) {
            ForEach([("Before", film.opening), ("After", film.peak)], id: \.0) { title, scene in
                VStack(spacing: 9) {
                    TourDesk(scene: scene, ready: ready).transaction { $0.disablesAnimations = true }.scaleEffect(scale)
                        .frame(width: width, height: TourScene.size.height * scale)
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: TourScene.size.width, height: TourScene.size.height)
    }
}
