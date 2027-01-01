// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics

struct TourFilm: Equatable {
    struct Shot: Equatable {
        let scene: TourScene
        let row: Int?
        let hold: Duration
        let isTyped: Bool
    }

    static let lead: Duration = .milliseconds(900)
    static let rest: Duration = .milliseconds(1_300)
    static let keystroke: Duration = .milliseconds(120)

    let opening: TourScene
    private(set) var shots: [Shot] = []
    private(set) var peak: TourScene

    init(_ opening: TourScene) {
        self.opening = opening
        peak = opening
    }

    private var last: TourScene {
        shots.last?.scene ?? opening
    }

    mutating func cut(
        row: Int? = nil, hold: Duration = rest, isPeak: Bool = false, _ change: (inout TourScene) -> Void
    ) {
        var scene = last
        change(&scene)
        shots.append(Shot(scene: scene, row: row, hold: hold, isTyped: false))
        if isPeak { peak = scene }
    }

    mutating func move(to point: CGPoint) {
        cut(hold: .milliseconds(650)) { $0.pointer = point }
    }

    mutating func type(
        _ word: String,
        row: Int? = nil,
        hold: Duration = rest,
        _ show: (inout TourScene, String) -> Void
    ) {
        for count in 1 ... word.count {
            var scene = last
            show(&scene, String(word.prefix(count)))
            shots.append(Shot(
                scene: scene, row: row, hold: count == word.count ? hold : Self.keystroke, isTyped: true
            ))
        }
    }
}
