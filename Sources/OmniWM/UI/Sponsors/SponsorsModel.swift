// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import Observation
import OmniWMCatalog

@MainActor
@Observable
final class SponsorsModel {
    struct Person: Identifiable {
        let id: Int
        let sponsor: SponsorList.Sponsor
        let face: CGImage?

        var title: String {
            sponsor.name ?? "Private Sponsor"
        }

        var handle: String? {
            guard let login = sponsor.login, login.lowercased() != sponsor.name?.lowercased() else { return nil }
            return "@\(login)"
        }

        var profile: URL? {
            sponsor.login.flatMap { URL(string: "https://github.com/\($0)") }
        }

        var initials: String {
            title.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined().uppercased()
        }

        func matches(_ text: String) -> Bool {
            let login = text.hasPrefix("@") ? String(text.dropFirst()) : text
            return title.localizedStandardContains(text) || sponsor.login?.localizedStandardContains(login) == true
        }
    }

    private(set) var people: [Person] = []
    private(set) var matches: [Int] = []
    private(set) var chosen: Int?
    private(set) var rings = SponsorRings(count: 0)
    @ObservationIgnored var columns = 1
    var query = "" {
        didSet { if query != oldValue { find() } }
    }

    @ObservationIgnored let art = SponsorArt()
    @ObservationIgnored private let source: SponsorSource
    @ObservationIgnored private var list: SponsorList?

    init(source: SponsorSource = .live) {
        self.source = source
        if let wall = source.known() { show(wall) }
    }

    func refresh() async {
        do {
            if let wall = try await source.newer(than: list) { show(wall) }
        } catch {
            Log.shell.info("The sponsor list stays as it is: \(error.localizedDescription)")
        }
    }

    var letter: SponsorLetter {
        SponsorLetter(to: chosen.map { people[$0] }, of: people.count)
    }

    var isSearching: Bool {
        !text.isEmpty
    }

    func choose(_ id: Int) {
        query = ""
        chosen = id
    }

    func next() {
        guard !matches.isEmpty else { return }
        step(1)
    }

    func step(_ direction: Int) {
        if isSearching {
            guard !matches.isEmpty else { return }
            let place = chosen.flatMap(matches.firstIndex(of:)) ?? 0
            chosen = matches[(place + direction + matches.count) % matches.count]
        } else {
            move(by: direction * columns)
        }
    }

    func move(by places: Int) {
        guard let chosen else {
            chosen = people.first?.id
            return
        }
        if people.indices.contains(chosen + places) { self.chosen = chosen + places }
    }

    func clear() {
        query = ""
        chosen = nil
    }

    private var text: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private func find() {
        let text = text
        matches = text.isEmpty ? [] : people.filter { $0.matches(text) }.map(\.id)
        chosen = matches.first
    }

    private func show(_ wall: SponsorSource.Wall) {
        let id = chosen.flatMap { people[$0].sponsor.id }
        list = wall.list
        people = wall.list.sponsors.enumerated().map { Person(id: $0, sponsor: $1, face: wall.face($1)) }
        rings = SponsorRings(count: people.count)
        if isSearching { find() }
        if let id { chosen = people.first { $0.sponsor.id == id }?.id }
        if let chosen, !people.indices.contains(chosen) { self.chosen = nil }
    }
}
