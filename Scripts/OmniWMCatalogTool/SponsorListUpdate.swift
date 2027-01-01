// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import CoreGraphics
import Foundation
import OmniWMCatalog

struct SponsorListUpdate {
    private struct Profile: Decodable {
        let name: String?
    }

    private static let mostMissingAtOnce = 2

    let account: String
    let github: CatalogGitHubClient

    func run(previous: URL, output: URL) async throws -> String {
        let oldFaces = try Data(contentsOf: previous.appending(path: SponsorList.facesFile))
        let old = try SponsorList.decode(
            Data(contentsOf: previous.appending(path: SponsorList.listFile)), faces: oldFaces
        )
        var list = old
        try await follow(SponsorsPage.read(of: account, using: github), in: &list)
        let drawn = try await collectFaces(in: &list)
        let samePlaces = Set(list.sponsors.compactMap(\.face?.cell)) == Set(old.sponsors.compactMap(\.face?.cell))
        let sheet = drawn.isEmpty && samePlaces
            ? oldFaces : try SponsorFaces.sheet(for: list, from: oldFaces, drawing: drawn)
        list.faces = CatalogVerification.sha256(sheet)
        if list != old { list.revision += 1 }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try list.encoded().write(to: output.appending(path: SponsorList.listFile), options: .atomic)
        try sheet.write(to: output.appending(path: SponsorList.facesFile), options: .atomic)
        return "\(list.sponsors.count) sponsors, \(list.sponsors.count - old.sponsors.count) more than before; "
            + "\(drawn.count) faces changed"
    }

    func follow(_ page: SponsorsPage, in list: inout SponsorList) async throws {
        let logins = Dictionary(uniqueKeysWithValues: page.people.map { ($0.id, $0.login) })
        let kept = list.sponsors.indices.filter { list.sponsors[$0].id != nil }
        let gone = kept.filter { index in list.sponsors[index].id.map { logins[$0] == nil } == true }
        guard gone.count <= Self.mostMissingAtOnce else {
            throw CatalogToolFailure("\(gone.count) of \(kept.count) sponsors are missing from the Sponsors page")
        }
        for index in kept {
            guard let id = list.sponsors[index].id else { continue }
            rename(&list.sponsors[index], to: logins[id])
        }
        var known = Set(list.sponsors.compactMap(\.id))
        var opened = max(list.hidden + gone.count - page.hidden, 0)
        for person in page.people where known.insert(person.id).inserted {
            let login = person.login.lowercased()
            if let index = list.sponsors.firstIndex(where: { $0.id == nil && $0.login?.lowercased() == login }) {
                list.sponsors[index].id = person.id
                continue
            }
            var sponsor = try await SponsorList.Sponsor(id: person.id, login: person.login, name: name(of: person))
            if opened > 0, let place = list.sponsors.lastIndex(where: \.isPrivate) {
                sponsor.placeIsUnsure = true
                list.sponsors[place] = sponsor
                opened -= 1
            } else {
                list.sponsors.append(sponsor)
            }
        }
        let joined = max(page.hidden - list.hidden - gone.count, 0)
        list.sponsors += repeatElement(SponsorList.Sponsor(), count: joined)
        list.hidden = page.hidden
    }

    private func rename(_ sponsor: inout SponsorList.Sponsor, to login: String?) {
        guard let login else {
            sponsor = SponsorList.Sponsor()
            return
        }
        if sponsor.name == sponsor.login { sponsor.name = login }
        sponsor.login = login
    }

    private func name(of person: SponsorsPage.Person) async throws -> String {
        let profile: Profile = try await github.decode(CatalogGitHubClient.api.appending(path: "user/\(person.id)"))
        let words = String(String.UnicodeScalarView((profile.name ?? "").unicodeScalars.map { scalar in
            scalar.properties.generalCategory == .control || scalar.properties.isBidiControl ? " " : scalar
        })).split(whereSeparator: \.isWhitespace)
        let name = String(words.joined(separator: " ").prefix(60))
        return name.isEmpty ? person.login : name
    }

    private func collectFaces(in list: inout SponsorList) async throws -> [Int: CGImage] {
        var drawn: [Int: CGImage] = [:]
        var used = Set(list.sponsors.compactMap(\.face?.cell))
        for index in list.sponsors.indices {
            guard let id = list.sponsors[index].id else { continue }
            let old = list.sponsors[index].face
            let picture: Data
            do {
                picture = try await github.face(of: id, pixels: SponsorList.facePixels)
            } catch where old != nil {
                try Task.checkCancellation()
                continue
            }
            let source = CatalogVerification.sha256(picture)
            guard source != old?.source else { continue }
            let cell = old?.cell ?? (0...).first { !used.contains($0) } ?? used.count
            used.insert(cell)
            drawn[cell] = try SponsorFaces.face(from: picture)
            list.sponsors[index].face = SponsorList.Face(cell: cell, source: source)
        }
        return drawn
    }
}
