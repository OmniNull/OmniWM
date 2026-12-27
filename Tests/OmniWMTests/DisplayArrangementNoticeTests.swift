// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import AppKit
@testable import OmniWM
import XCTest

@MainActor
final class DisplayArrangementNoticeTests: XCTestCase {
    private var directory: URL!
    private let registry = OwnedWindowRegistry(surfaceCoordinator: SurfaceCoordinator())

    override func setUp() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DisplayArrangementNoticeTests-\(UUID().uuidString)")
        self.directory = directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    }

    private func makeSettings() -> SettingsStore {
        SettingsStore(
            persistence: SettingsFilePersistence(
                directory: directory.appendingPathComponent("config"), startWatching: false, deferSaves: false
            ),
            runtimeState: RuntimeStateStore(directory: directory.appendingPathComponent("state"), deferSaves: false),
            autosaveEnabled: false
        )
    }

    private func desk(sideAt y: CGFloat) -> [DisplayPosition]? {
        [DisplayPosition]([
            FakeDisplays.main, FakeDisplays.side.moved(to: CGPoint(x: FakeDisplays.side.frame.minX, y: y))
        ])
    }

    func testFixItTurnsArrangingOn() {
        let settings = makeSettings()
        let notice = DisplayArrangementNoticeController(settings: settings, ownedWindowRegistry: registry)
        notice.offer(for: desk(sideAt: 0))
        XCTAssertEqual(notice.desk, desk(sideAt: 0))

        notice.fix()

        XCTAssertNil(notice.desk)
        XCTAssertTrue(settings.monitors.arrangesAutomatically)
    }

    func testNotNowIsRememberedForThatDeskOnly() {
        let notice = DisplayArrangementNoticeController(settings: makeSettings(), ownedWindowRegistry: registry)
        notice.offer(for: desk(sideAt: 0))
        notice.dismiss()

        let relaunched = DisplayArrangementNoticeController(settings: makeSettings(), ownedWindowRegistry: registry)
        relaunched.offer(for: desk(sideAt: 0))
        XCTAssertNil(relaunched.desk)

        relaunched.offer(for: desk(sideAt: 1))
        XCTAssertEqual(relaunched.desk, desk(sideAt: 1))
        relaunched.offer(for: nil)
        XCTAssertNil(relaunched.desk)
        XCTAssertFalse(makeSettings().hasAnsweredDisplayArrangement(for: desk(sideAt: 1) ?? []))
    }

    func testOnlyTheNewestAnswersAreKept() {
        let settings = makeSettings()
        let desks = (0 ... RuntimeStateStore.answeredDisplayArrangementLimit).compactMap { desk(sideAt: CGFloat($0)) }

        for desk in desks { settings.answerDisplayArrangement(for: desk) }

        XCTAssertEqual(desks.map(settings.hasAnsweredDisplayArrangement), [false] + desks.dropFirst().map { _ in true })
    }

    func testThePopupSaysThatMouseWarpComesWithIt() {
        for (turnsOn, isMentioned) in [(true, true), (false, false)] {
            let view = DisplayArrangementNoticeView(turnsMouseWarpOn: turnsOn, fix: {}, dismiss: {})
            XCTAssertEqual(view.message.contains("Mouse Warp"), isMentioned)
        }
    }

    func testEveryStatusSaysWhatIsGoingOn() {
        let refusals: [DisplayArranger.Refusal] = [
            .mirroredDisplay, .withheldDisplay, .unidentifiedDisplay, .unreachableDisplay, .refusedByMacOS,
            .movedElsewhere
        ]
        let statuses: [DisplayArranger.Status] = [
            .off, .notNeeded, .arranged, .displaySettingsOpen, .changedElsewhere
        ] + refusals.map { .refused($0) }

        XCTAssertEqual(Set(statuses.map(\.text)).count, statuses.count)
        XCTAssertEqual(
            statuses.filter { $0.retryTitle != nil },
            [.changedElsewhere, .refused(.refusedByMacOS), .refused(.movedElsewhere)]
        )
    }
}
