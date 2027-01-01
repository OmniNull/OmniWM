// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import Observation

struct FeatureAccessPlace: Codable, Equatable {
    var selected: FeatureAccess
    var tour: [FeatureAccess] = []
    var remaining: [FeatureAccess]?
}

@MainActor @Observable
final class FeatureAccessModel {
    struct Environment {
        let current: @MainActor (FeatureAccess) -> PrivacyAnswer
        let ask: @MainActor (FeatureAccess, @escaping @MainActor () -> Void) -> Void
        var restart: @MainActor () -> Void = FeatureAccess.restart
        var questionsBlocked = PrivacyAccess.questionsAreBlocked
    }

    let features: [FeatureAccess]
    private(set) var access: [FeatureAccess: PrivacyAnswer]
    private var place: FeatureAccessPlace {
        didSet { if isPlaceKept, place != oldValue { remember?(place) } }
    }

    private(set) var waiting: FeatureAccess? {
        didSet { if waiting != oldValue { waitingChanged?() } }
    }

    @ObservationIgnored private let environment: Environment
    @ObservationIgnored private var isPlaceKept: Bool
    @ObservationIgnored var remember: (@MainActor (FeatureAccessPlace) -> Void)?
    @ObservationIgnored var waitingChanged: (@MainActor () -> Void)?

    init(features: [FeatureAccess], environment: Environment, place: FeatureAccessPlace? = nil) {
        self.features = features
        self.environment = environment
        access = Self.read(features, from: environment)
        let place = place.flatMap { ([$0.selected] + $0.tour).allSatisfy(features.contains) ? $0 : nil }
        isPlaceKept = place != nil
        self.place = place ?? FeatureAccessPlace(selected: features[0])
        refresh()
    }

    var selected: FeatureAccess {
        place.selected
    }

    var tour: [FeatureAccess] {
        place.tour
    }

    var remaining: [FeatureAccess]? {
        place.remaining
    }

    var missing: [FeatureAccess] {
        features.filter { access[$0] != .granted && way(of: $0) != .nowhere }
    }

    var questionsBlocked: Bool {
        environment.questionsBlocked
    }

    func way(of feature: FeatureAccess) -> FeatureAccess.Way {
        feature.way(questionsBlocked: questionsBlocked)
    }

    var tourPosition: Int? {
        remaining.map { tour.count - $0.count + 1 }
    }

    func refresh() {
        let previous = access, now = Self.read(features, from: environment)
        if now != previous {
            access = now
            for feature in features where now[feature] != previous[feature] {
                Log.welcome.notice("\(feature.rawValue): \(previous[feature]!) to \(now[feature]!)")
            }
        }
        if let waiting, access[waiting] == .granted { self.waiting = nil }
        guard let current = remaining?.first else { return }
        let isAnswered = access[current] == .granted
            || access[current] == .denied && previous[current] == .unknown && way(of: current) == .question
        if isAnswered { advance() }
    }

    var isAtTourStop: Bool {
        remaining?.first == selected
    }

    var isWaitingAtTourStop: Bool {
        waiting != nil && waiting == remaining?.first
    }

    func select(_ feature: FeatureAccess) {
        var next = place
        next.selected = feature
        if let queue = remaining, queue.contains(feature) {
            next.remaining = [feature] + queue.filter { $0 != feature }
        }
        place = next
    }

    func resumeTour() {
        if let next = remaining?.first { place.selected = next }
    }

    func ask(_ feature: FeatureAccess) {
        keep(feature)
        waiting = way(of: feature) == .settings || access[feature] == .denied ? feature : nil
        environment.ask(feature) { [weak self] in self?.refresh() }
        refresh()
    }

    func restart(for feature: FeatureAccess) {
        keep(feature)
        environment.restart()
    }

    func openSettings() {
        waiting?.page.open()
    }

    func leaveSettings() {
        let isSkipped = isWaitingAtTourStop
        waiting = nil
        if isSkipped { advance() }
    }

    func startTour() {
        let queue = missing
        guard let first = queue.first else { return }
        place = FeatureAccessPlace(selected: first, tour: queue, remaining: queue)
    }

    func skip() {
        advance()
    }

    func endTour() {
        waiting = nil
        place.remaining = nil
    }

    private func keep(_ feature: FeatureAccess) {
        place.selected = feature
        isPlaceKept = true
        remember?(place)
    }

    private static func read(
        _ features: [FeatureAccess],
        from environment: Environment
    ) -> [FeatureAccess: PrivacyAnswer] {
        Dictionary(uniqueKeysWithValues: features.map { ($0, environment.current($0)) })
    }

    private func advance() {
        guard let queue = remaining else { return }
        let next = queue.dropFirst().filter { access[$0] != .granted }
        place = FeatureAccessPlace(
            selected: next.first ?? selected, tour: tour, remaining: next.isEmpty ? nil : Array(next)
        )
    }
}

extension FeatureAccessModel.Environment {
    static func live(_ controller: WMController?) -> Self {
        Self(
            current: { $0.current },
            ask: { [weak controller] feature, answered in
                feature.ask(controller?.workspaceBarManager.shellAppResources(), answered: answered)
            }
        )
    }
}

extension FeatureAccess {
    static func offered(withBar: Bool) -> [FeatureAccess] {
        withBar ? allCases : [.previews]
    }
}
