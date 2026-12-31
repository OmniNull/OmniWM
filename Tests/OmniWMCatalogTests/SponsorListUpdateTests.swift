// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
import OmniWMCatalog
@testable import OmniWMCatalogTool
import XCTest

@MainActor
final class SponsorListUpdateTests: XCTestCase {
    private typealias Sponsor = SponsorList.Sponsor
    private typealias Person = SponsorsPage.Person

    private let account = "maker"
    private let ada = Person(id: 11, login: "ada")
    private let ben = Person(id: 12, login: "ben")
    private let cleo = Person(id: 13, login: "cleo")
    private let dora = Person(id: 14, login: "dora")
    private let eli = Person(id: 15, login: "eli")
    private var fixture: CatalogDiscoveryFixture!

    override func setUp() async throws {
        fixture = try CatalogDiscoveryFixture()
        for person in [ada, ben, cleo, dora, eli] {
            try show(person, name: person.login.capitalized, color: color(of: person))
        }
    }

    override func tearDown() async throws {
        fixture.remove()
    }

    func testNewcomersGoToTheEndInThePagesOrderWithTheirGitHubNames() async throws {
        let start = try folder([known(ada)])
        page(current: [ada, dora], currentTotal: 2, past: [ben], pastTotal: 2, morePast: [cleo])
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", "Dora", "Ben", "Cleo"])
        XCTAssertEqual(list.sponsors.compactMap(\.id), [ada, dora, ben, cleo].map(\.id))
        XCTAssertEqual(fixture.hostsWithToken, [CatalogGitHubClient.api.host])
    }

    func testEveryFaceIsDrawnInItsOwnCell() async throws {
        let start = try folder([known(ada)])
        page(current: [ada, ben, cleo], currentTotal: 3)
        let output = try await run(start)
        for (person, sponsor) in zip([ada, ben, cleo], output.list.sponsors) {
            try assertColor(color(of: person), in: XCTUnwrap(sponsor.face).cell, of: output.faces)
        }
        XCTAssertEqual(Set(output.list.sponsors.compactMap(\.face?.cell)).count, 3)
    }

    func testNothingNewKeepsBothFilesByteForByte() async throws {
        let start = try folder([known(ada), Sponsor(name: "Hand Kept"), Sponsor()], hidden: 1)
        page(current: [ada], currentTotal: 2)
        let first = try await run(start)
        let second = try await run(first.folder)
        XCTAssertEqual(
            try Data(contentsOf: second.folder.appending(path: SponsorList.listFile)),
            try Data(contentsOf: first.folder.appending(path: SponsorList.listFile))
        )
        XCTAssertEqual(second.faces, first.faces)
        XCTAssertEqual(second.list.sponsors.map(\.name), ["Ada", "Hand Kept", nil])
    }

    func testSomebodyWhoGoesPrivateKeepsThePlaceAndLosesNameAndFace() async throws {
        let first = try await everybody()
        page(current: [ada, cleo, dora, eli], currentTotal: 5)
        let next = try await run(first.folder)
        XCTAssertEqual(next.list.sponsors.map(\.name), ["Ada", nil, "Cleo", "Dora", "Eli"])
        XCTAssertEqual(next.list.sponsors[1], Sponsor())
        let cell = try XCTUnwrap(first.list.sponsors[1].face).cell
        try assertColor(.white, in: cell, of: next.faces)
    }

    func testSomebodyWhoBecomesPublicTakesAHiddenPlaceWithoutClaimingItsNumber() async throws {
        let first = try await everybody()
        page(current: [ada, cleo, dora, eli], currentTotal: 5)
        let hidden = try await run(first.folder)
        page(current: [ada, ben, cleo, dora, eli], currentTotal: 5)
        let shown = try await update(hidden.folder)
        XCTAssertEqual(shown.sponsors.map(\.name), ["Ada", "Ben", "Cleo", "Dora", "Eli"])
        XCTAssertEqual(shown.sponsors.map(\.placeIsUnsure), [nil, true, nil, nil, nil])
    }

    func testOneOfSeveralHiddenOnesIsPlacedWithoutClaimingToKnowThePlace() async throws {
        let start = try folder([known(ada), Sponsor(), Sponsor()], hidden: 2)
        page(current: [ada, ben], currentTotal: 3)
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", nil, "Ben"])
        XCTAssertEqual(list.sponsors.last?.placeIsUnsure, true)
        XCTAssertEqual(list.hidden, 1)
    }

    func testRevisionRisesOnlyWhenSomethingChanged() async throws {
        let first = try await everybody()
        let same = try await run(first.folder)
        XCTAssertEqual(same.list.revision, first.list.revision)
        page(current: [ada, cleo, dora, eli], currentTotal: 5)
        let next = try await run(first.folder)
        XCTAssertEqual(next.list.revision, first.list.revision + 1)
    }

    func testPageWithoutItsFirstHeadingErasesNobody() async throws {
        let people = [ada, ben, cleo]
        page(current: people, currentTotal: 3, past: [dora, eli], pastTotal: 2)
        let first = try await run(folder((people + [dora, eli]).map(known)))
        fixture.page(heading("Past", 2) + links([dora, eli]), at: CatalogDiscoveryFixture.sponsorsPath(account))
        await assertStops(first.folder)
    }

    func testPageThatPointsToItselfStops() async throws {
        let first = try await everybody()
        let next = "\(CatalogDiscoveryFixture.sponsorsPath(account))/sponsors_partial?filter=active&page=2"
        let more = "<div data-pagination-src=\(next)></div>"
        fixture.page(
            heading("Current", 5) + links([ada, ben, cleo]) + more,
            at: CatalogDiscoveryFixture.sponsorsPath(account)
        )
        fixture.page(links([dora, eli]) + more, at: next)
        await assertStops(first.folder)
    }

    func testHiddenNewcomersEachGetAPlace() async throws {
        let start = try folder([known(ada)])
        page(current: [ada], currentTotal: 3)
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.isPrivate), [false, true, true])
    }

    func testHiddenSponsorWhoStopsDoesNotGiveThePlaceToALaterNewcomer() async throws {
        let start = try folder([known(ada), Sponsor()], hidden: 1)
        page(current: [ada], currentTotal: 1)
        let stopped = try await run(start)
        XCTAssertEqual(stopped.list.sponsors.map(\.isPrivate), [false, true])
        page(current: [ada, ben], currentTotal: 2)
        let list = try await update(stopped.folder)
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", nil, "Ben"])
    }

    func testHandKeptSponsorIsRecognizedByLoginAndKeepsTheWrittenName() async throws {
        let start = try folder([known(ada), Sponsor(login: "BEN", name: "Benjamin")])
        page(current: [ada, ben], currentTotal: 2)
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", "Benjamin"])
        XCTAssertEqual(list.sponsors.last?.id, ben.id)
    }

    func testRenamedAccountKeepsPlaceAndNameButFollowsTheNewLogin() async throws {
        let start = try folder([known(ada), Sponsor(id: ben.id, login: "old", name: "old")])
        page(current: [ada, ben], currentTotal: 2)
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.login), ["ada", "ben"])
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", "ben"])
    }

    func testPageThatLosesTooManyPeopleOrHasNobodyChangesNothing() async throws {
        let first = try await everybody()
        page(current: [ada, ben], currentTotal: 2)
        await assertStops(first.folder)
        page(current: [], currentTotal: 5)
        await assertStops(first.folder)
        page(current: [ada, ben, cleo, dora], currentTotal: 5, past: [eli], pastTotal: 1, morePast: [])
        await assertStops(first.folder)
    }

    func testMissingFaceKeepsTheOldOneButStopsForANewcomer() async throws {
        let first = try await everybody()
        fixture.face(nil, of: ada.id)
        let next = try await run(first.folder)
        XCTAssertEqual(next.faces, first.faces)
        let start = try folder([known(ben)])
        page(current: [ada, ben], currentTotal: 2)
        await assertStops(start)
    }

    func testNameWithoutLettersFallsBackToTheLoginAndControlCharactersGo() async throws {
        try show(ben, name: " \u{202E}\n ", color: color(of: ben))
        try show(cleo, name: "Cleo\u{202E}\n  Star", color: color(of: cleo))
        let start = try folder([known(ada)])
        page(current: [ada, ben, cleo], currentTotal: 3)
        let list = try await update(start)
        XCTAssertEqual(list.sponsors.map(\.name), ["Ada", "ben", "Cleo Star"])
    }

    private struct Output {
        let folder: URL
        let list: SponsorList
        let faces: Data
    }

    private func everybody() async throws -> Output {
        let people = [ada, ben, cleo, dora, eli]
        page(current: people, currentTotal: people.count)
        return try await run(folder(people.map(known)))
    }

    private func update(_ previous: URL) async throws -> SponsorList {
        try await run(previous).list
    }

    private func run(_ previous: URL) async throws -> Output {
        let folder = fixture.root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let github = CatalogGitHubClient(session: fixture.session, token: "fixture")
        _ = try await SponsorListUpdate(account: account, github: github).run(previous: previous, output: folder)
        let faces = try Data(contentsOf: folder.appending(path: SponsorList.facesFile))
        let list = try SponsorList.decode(
            Data(contentsOf: folder.appending(path: SponsorList.listFile)), faces: faces
        )
        return Output(folder: folder, list: list, faces: faces)
    }

    private func assertStops(_ previous: URL, line: UInt = #line) async {
        do {
            _ = try await run(previous)
            XCTFail("The list changed", line: line)
        } catch {}
    }

    private func known(_ person: Person) -> Sponsor {
        Sponsor(id: person.id, login: person.login, name: person.login.capitalized)
    }

    private func folder(_ sponsors: [Sponsor], hidden: Int = 0) throws -> URL {
        let folder = fixture.root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let faces = try picture(.white, width: SponsorList.facesPerRow * SponsorList.facePixels)
        let list = SponsorList(faces: CatalogVerification.sha256(faces), hidden: hidden, sponsors: sponsors)
        try faces.write(to: folder.appending(path: SponsorList.facesFile))
        try list.encoded().write(to: folder.appending(path: SponsorList.listFile))
        return folder
    }

    private func page(
        current: [Person], currentTotal: Int, past: [Person] = [], pastTotal: Int = 0, morePast: [Person]? = nil
    ) {
        let next = "\(CatalogDiscoveryFixture.sponsorsPath(account))/sponsors_partial?filter=inactive&page=2"
        var html = "<img src=\"https://avatars.githubusercontent.com/u/99?s=100\">"
        html += heading("Current", currentTotal) + links(current)
        if pastTotal > 0 {
            html += heading("Past", pastTotal) + links(past)
            if morePast != nil { html += "<div data-pagination-src=\(next)></div>" }
        }
        fixture.page(html, at: CatalogDiscoveryFixture.sponsorsPath(account))
        fixture.page(links(morePast ?? []), at: next)
    }

    private func heading(_ title: String, _ total: Int) -> String {
        "<h4>\(title) sponsors <span title=\"\(total)\">\(total)</span></h4>"
    }

    private func links(_ people: [Person]) -> String {
        people.map { person in
            """
            <a class="d-inline-block" href="/\(person.login)">
              <img class="avatar" src="https://avatars.githubusercontent.com/u/\(person.id)?s=60" alt="@\(person.login)">
            </a>
            """
        }.joined()
    }

    private func show(_ person: Person, name: String, color: NSColor) throws {
        try fixture.reply(["name": name], at: "/user/\(person.id)")
        try fixture.face(picture(color, width: SponsorList.facePixels), of: person.id)
    }

    private func color(of person: Person) -> NSColor {
        let palette: [NSColor] = [.red, .green, .blue, .black, .magenta]
        return palette[Int(person.id - ada.id)]
    }

    private func picture(_ color: NSColor, width: Int) throws -> Data {
        let image = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: SponsorList.facePixels, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: SponsorList.facePixels).fill()
        return try XCTUnwrap(image.representation(using: .png, properties: [:]))
    }

    private func assertColor(
        _ expected: NSColor, in cell: Int, of faces: Data, line: UInt = #line
    ) throws {
        let image = try XCTUnwrap(NSBitmapImageRep(data: faces))
        let (row, column) = cell.quotientAndRemainder(dividingBy: SponsorList.facesPerRow)
        let middle = SponsorList.facePixels / 2
        let found = try XCTUnwrap(image.colorAt(
            x: column * SponsorList.facePixels + middle, y: row * SponsorList.facePixels + middle
        )?.usingColorSpace(.sRGB))
        let nearest = [NSColor.red, .green, .blue, .black, .magenta, .white].min {
            distance(from: $0, to: found) < distance(from: $1, to: found)
        }
        XCTAssertEqual(nearest, expected, line: line)
    }

    private func distance(from color: NSColor, to other: NSColor) -> CGFloat {
        guard let color = color.usingColorSpace(.sRGB) else { return .infinity }
        return [
            color.redComponent - other.redComponent, color.greenComponent - other.greenComponent,
            color.blueComponent - other.blueComponent
        ].map { $0 * $0 }.reduce(0, +)
    }
}
