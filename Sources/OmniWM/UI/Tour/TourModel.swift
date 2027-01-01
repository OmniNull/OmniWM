// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation
import SwiftUI

@MainActor @Observable
final class TourModel {
    enum Pace {
        case playing, paused, ended
    }

    static let motion = Animation.spring(duration: 0.5, bounce: 0.1)

    let controller: WMController
    let isRequired: Bool
    let undo = SettingsUndo()
    private(set) var part = TourPart.find
    private(set) var seen: Set<TourPart> = []
    private(set) var isComplete = false
    private(set) var pace = Pace.ended
    private(set) var scene = TourScene()
    private(set) var row: Int?
    @ObservationIgnored private let monitor: @MainActor () -> Monitor?
    @ObservationIgnored private let wait: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private let finish: @MainActor () -> Void
    @ObservationIgnored private var reached = TourPart.find
    @ObservationIgnored private var film: TourFilm?
    @ObservationIgnored private var shown = 0
    @ObservationIgnored private(set) var playing: Task<Void, Never>?

    init(
        controller: WMController, isRequired: Bool = false,
        monitor: @escaping @MainActor () -> Monitor?,
        wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        finish: @escaping @MainActor () -> Void
    ) {
        self.controller = controller
        self.isRequired = isRequired
        self.monitor = monitor
        self.wait = wait
        self.finish = finish
    }

    isolated deinit {
        playing?.cancel()
    }

    var course: TourCourse {
        TourCourse(controller: controller, monitor: monitor())
    }

    var lesson: TourLesson {
        course.lesson(part)
    }

    var isStill: Bool {
        !controller.motionPolicy.animationsEnabled
    }

    var isLast: Bool {
        part == TourPart.allCases.last
    }

    func isOpen(_ part: TourPart) -> Bool {
        !isRequired || part.rawValue <= reached.rawValue
    }

    func show(_ part: TourPart) {
        guard isOpen(part) else { return }
        isComplete = false
        self.part = part
        play()
    }

    func next() {
        seen.insert(part)
        guard let next = TourPart(rawValue: part.rawValue + 1) else {
            stop()
            if isRequired { finish() } else { isComplete = true }
            return
        }
        if next.rawValue > reached.rawValue { reached = next }
        show(next)
    }

    func leave() {
        stop()
        finish()
    }

    func play() {
        playing?.cancel()
        let film = lesson.film
        self.film = film
        shown = 0
        row = nil
        scene = film.opening
        guard !isStill else {
            if part == .widgets, let last = film.shots.last { scene = last.scene }
            pace = .ended
            seen.insert(part)
            return
        }
        run(film, after: TourFilm.lead)
    }

    func adopt(_ film: TourFilm) {
        if film != self.film { play() }
    }

    func togglePause() {
        switch pace {
        case .playing:
            playing?.cancel()
            pace = .paused
        case .paused:
            if let film { run(film, after: .zero) }
        case .ended:
            play()
        }
    }

    func take(_ widgets: TourWidgets.Content) {
        if pace != .ended {
            stop()
            row = nil
            seen.insert(part)
        }
        var next = scene
        next.panel = .widgets(widgets)
        next.pointer = nil
        next.caption = nil
        withAnimation(isStill ? nil : Self.motion) { scene = next }
    }

    func stop() {
        playing?.cancel()
        playing = nil
        pace = .ended
    }

    private func run(_ film: TourFilm, after lead: Duration) {
        pace = .playing
        playing = Task { [weak self, wait] in
            do {
                try await wait(lead)
                while !Task.isCancelled {
                    guard let shot = self?.advance(in: film) else {
                        self?.end()
                        return
                    }
                    try await wait(shot.hold)
                }
            } catch {}
        }
    }

    private func advance(in film: TourFilm) -> TourFilm.Shot? {
        guard film.shots.indices.contains(shown) else { return nil }
        let shot = film.shots[shown]
        shown += 1
        withAnimation(shot.isTyped ? nil : Self.motion) { scene = shot.scene }
        row = shot.row
        return shot
    }

    private func end() {
        pace = .ended
        row = nil
        seen.insert(part)
    }
}
