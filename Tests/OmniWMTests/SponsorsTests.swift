// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import OmniWMCatalog
import Synchronization
import XCTest

@MainActor
final class SponsorsTests: XCTestCase {
    private typealias Sponsor = SponsorList.Sponsor

    private final class GitHub: URLProtocol {
        static let files = Mutex<[String: Data]>([:])

        override static func canInit(with _: URLRequest) -> Bool {
            true
        }

        override static func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            let body = Self.files.withLock { $0[request.url?.lastPathComponent ?? ""] }
            guard let url = request.url, let response = HTTPURLResponse(
                url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil
            ) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body ?? Data())
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private let people = [
        Sponsor(id: 1, login: "ada-l", name: "Ada"), Sponsor(id: 2, login: "abarchin", name: "Álvaro Barchín"),
        Sponsor(name: "Hand Kept"), Sponsor(), Sponsor(id: 5, login: "adam", name: "adam")
    ]
    private var root: URL!
    private var session: URLSession!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHub.self]
        session = URLSession(configuration: configuration)
        GitHub.files.withLock { $0 = [:] }
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        try FileManager.default.removeItem(at: root)
    }

    func testShippedListNamesEverybodyWithAFace() throws {
        let wall = try SponsorSource.Wall(folder: XCTUnwrap(SponsorSource.live.shipped))
        XCTAssertFalse(wall.list.sponsors.isEmpty)
        for sponsor in wall.list.sponsors where sponsor.login != nil {
            let face = try XCTUnwrap(wall.face(sponsor), sponsor.name ?? "")
            XCTAssertEqual([face.width, face.height], [SponsorList.facePixels, SponsorList.facePixels])
        }
    }

    func testArtworkShipsForBothAppearances() {
        let names = [SponsorPalette.dark, .light].flatMap {
            ["sponsors-postmark-\($0.suffix)", "sponsors-stamp-\($0.suffix)"]
        }
        for name in names + ["sponsors-stamp-friends", "blacksmith"] {
            XCTAssertNotNil(SponsorArt.file(name), name)
        }
    }

    func testTypingFindsNamesAndLoginsWithoutAccents() throws {
        let model = try model()
        model.query = "alvaro"
        XCTAssertEqual(model.chosen, 1)
        model.query = "ada"
        XCTAssertEqual(model.matches, [0, 4])
        XCTAssertEqual(model.chosen, 0)
        model.next()
        XCTAssertEqual(model.chosen, 4)
        model.next()
        XCTAssertEqual(model.chosen, 0)
        model.query = "@ada"
        XCTAssertEqual(model.matches, [0, 4])
        model.query = "nobody"
        XCTAssertNil(model.chosen)
        model.query = ""
        XCTAssertTrue(model.matches.isEmpty)
        XCTAssertNil(model.chosen)
    }

    func testChoosingByHandEndsTheSearch() throws {
        let model = try model()
        model.query = "ada"
        model.choose(2)
        XCTAssertEqual(model.chosen, 2)
        XCTAssertEqual(model.query, "")
        XCTAssertFalse(model.isSearching)
    }

    func testArrowKeysMoveARowAndStopAtTheEnds() throws {
        let model = try model()
        model.columns = 2
        model.step(1)
        XCTAssertEqual(model.chosen, 0)
        model.step(1)
        XCTAssertEqual(model.chosen, 2)
        model.step(1)
        model.step(1)
        XCTAssertEqual(model.chosen, 4)
        model.choose(1)
        model.step(-1)
        XCTAssertEqual(model.chosen, 1)
        model.move(by: 1)
        XCTAssertEqual(model.chosen, 2)
        model.clear()
        XCTAssertNil(model.chosen)
    }

    func testLetterSpeaksToThePerson() throws {
        let model = try model()
        XCTAssertEqual(model.letter.greeting, "Dear friends,")
        model.choose(1)
        XCTAssertEqual(model.letter.greeting, "Dear Álvaro Barchín,")
        XCTAssertEqual(model.letter.thanks.first, "You were the 2nd person to sponsor OmniWM.")
        XCTAssertEqual(model.letter.thanks[1], "Without you, the rings after yours wouldn’t be there.")
        model.choose(4)
        XCTAssertEqual(model.letter.thanks[1], "Without you, this ring wouldn’t be complete.")
        model.choose(3)
        XCTAssertEqual(model.letter.greeting, "Dear friend,")
        XCTAssertEqual(model.letter.thanks.last, "Make your sponsorship public on GitHub.")
    }

    func testLetterClaimsNoPlaceNobodyCanKnow() throws {
        var list = people
        list[1].placeIsUnsure = true
        let model = try model(list)
        model.choose(1)
        XCTAssertEqual(model.letter.thanks.first, "Thank you for sponsoring OmniWM.")
        XCTAssertFalse(model.letter.thanks.joined().contains("2nd"))
    }

    func testOrdinals() {
        XCTAssertEqual([1, 2, 3, 4, 11, 12, 13, 21, 102].map(SponsorLetter.ordinal), [
            "1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "102nd"
        ])
    }

    func testRingsHoldEverybodyWithoutTouching() {
        for count in [1, 2, 39, 41, 42, 60, 99, 250, 400, 1000] {
            let rings = SponsorRings(count: count)
            XCTAssertEqual(rings.seats.count, count)
            XCTAssertEqual(rings.radii.count == 1, count <= 41, "\(count)")
            for (index, seat) in rings.seats.enumerated() {
                let radius = distance(seat.center, SponsorRings.center)
                XCTAssertGreaterThan(radius - rings.face / 2, rings.rim, "\(count)")
                XCTAssertLessThanOrEqual(radius + rings.face / 2, SponsorRings.outerEdge, "\(count)")
                for other in rings.seats[(index + 1)...] {
                    XCTAssertGreaterThan(distance(seat.center, other.center), rings.face, "\(count)")
                }
            }
        }
    }

    func testRingsRunClockwiseFromTheTop() {
        let seats = SponsorRings(count: 60).seats
        XCTAssertEqual(seats[0].center.x, SponsorRings.center.x, accuracy: 0.001)
        XCTAssertLessThan(seats[0].center.y, SponsorRings.center.y)
        let turns = seats.map { seat in
            let angle = atan2(seat.center.x - SponsorRings.center.x, SponsorRings.center.y - seat.center.y)
            return angle < -0.001 ? angle + 2 * .pi : angle
        }
        XCTAssertEqual(turns, turns.sorted())
    }

    func testNewListKeepsTheChosenPersonAndIsSavedForTheNextTime() async throws {
        let source = try source(shipped: people)
        let model = SponsorsModel(source: source)
        model.choose(4)
        var renamed = people + [Sponsor(id: 9, login: "newest", name: "Newest")]
        renamed[4] = Sponsor(id: 5, login: "eve", name: "Eve")
        try publish(renamed)
        await model.refresh()
        XCTAssertEqual(model.people.count, renamed.count)
        XCTAssertEqual(model.chosen.map { model.people[$0].title }, "Eve")
        XCTAssertEqual(source.known()?.list.sponsors, renamed)
        model.choose(3)
        try publish(renamed + [Sponsor()], revision: 3)
        await model.refresh()
        XCTAssertEqual(model.chosen, 3)
    }

    func testOlderListNeverReplacesANewerOne() async throws {
        var hidden = people
        hidden[0] = Sponsor()
        let source = try source(shipped: hidden, revision: 5)
        let model = SponsorsModel(source: source)
        try publish(people, revision: 4)
        await model.refresh()
        XCTAssertEqual(model.people.first?.title, "Private Sponsor")
        try FileManager.default.createDirectory(at: source.saved, withIntermediateDirectories: true)
        for (name, data) in try files(people, revision: 4) { try data.write(to: source.saved.appending(path: name)) }
        XCTAssertEqual(SponsorsModel(source: source).people.first?.title, "Private Sponsor")
    }

    func testListWithAnotherPictureIsIgnored() async throws {
        let source = try source(shipped: people)
        let model = SponsorsModel(source: source)
        try publish(people + [Sponsor(name: "New")])
        GitHub.files.withLock { $0[SponsorList.facesFile] = Data("other".utf8) }
        await model.refresh()
        XCTAssertEqual(model.people.count, people.count)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.saved.path))
    }

    func testSomebodyWhoWentPrivateDoesNotComeBackFromTheShippedList() async throws {
        let source = try source(shipped: people)
        var hidden = people
        hidden[0] = Sponsor()
        try publish(hidden)
        await SponsorsModel(source: source).refresh()
        XCTAssertEqual(SponsorsModel(source: source).people.first?.title, "Private Sponsor")
    }

    func testSearchFieldCanBeClickedAlthoughItReachesIntoTheTitleBar() throws {
        let presenter = HostedWindowPresenter(ownedWindowRegistry: OwnedWindowRegistry()) { _ in }
        let controller = try SponsorsWindowController(
            motionPolicy: MotionPolicy(animationsEnabled: false), presenter: presenter, source: source(shipped: people)
        )
        controller.show()
        defer { presenter.close() }
        let window = try XCTUnwrap(presenter.window)
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        let field = try XCTUnwrap(textField(in: content))
        let frame = try XCTUnwrap(content.superview)
        for y in [field.bounds.minY + 1, field.bounds.midY, field.bounds.maxY - 1] {
            let point = field.convert(CGPoint(x: field.bounds.midX, y: y), to: frame.superview)
            let hit = try XCTUnwrap(frame.hitTest(point))
            XCTAssertTrue(hit.isDescendant(of: field), "\(type(of: hit)) at \(y)")
        }
    }

    private func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap(textField).first
    }

    private func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat {
        hypot(first.x - second.x, first.y - second.y)
    }

    private func model(_ list: [Sponsor]? = nil) throws -> SponsorsModel {
        try SponsorsModel(source: source(shipped: list ?? people))
    }

    private func source(shipped list: [Sponsor], revision: Int = 1) throws -> SponsorSource {
        let folder = root.appending(path: "shipped", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, data) in try files(list, revision: revision) { try data.write(to: folder.appending(path: name)) }
        return SponsorSource(
            published: SponsorSource.live.published, shipped: folder,
            saved: root.appending(path: "saved", directoryHint: .isDirectory), session: session
        )
    }

    private func publish(_ list: [Sponsor], revision: Int = 2) throws {
        let files = try files(list, revision: revision)
        GitHub.files.withLock { $0 = files }
    }

    private func files(_ list: [Sponsor], revision: Int) throws -> [String: Data] {
        let shipped = try XCTUnwrap(SponsorSource.live.shipped)
        let faces = try Data(contentsOf: shipped.appending(path: SponsorList.facesFile))
        let list = SponsorList(
            revision: revision, faces: CatalogVerification.sha256(faces), hidden: 0, sponsors: list
        )
        return try [SponsorList.listFile: list.encoded(), SponsorList.facesFile: faces]
    }
}
