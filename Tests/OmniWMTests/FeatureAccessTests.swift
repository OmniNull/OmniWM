// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import Security
import XCTest

@MainActor
final class FeatureAccessTests: XCTestCase {
    @MainActor private final class Mac {
        var access: [FeatureAccess: PrivacyAnswer] = [:]
        var asked: [FeatureAccess] = []
        var answered: (@MainActor () -> Void)?
        var restarts = 0
        var waitingWhenAsked: FeatureAccess?
        weak var current: FeatureAccessModel?

        func model(
            _ features: [FeatureAccess] = FeatureAccess.allCases, place: FeatureAccessPlace? = nil,
            questionsBlocked: Bool = false
        ) -> FeatureAccessModel {
            let model = FeatureAccessModel(
                features: features,
                environment: .init(current: { self.access[$0] ?? .unknown }, ask: { feature, answered in
                    self.asked.append(feature)
                    self.answered = answered
                    self.waitingWhenAsked = self.current?.waiting
                }, restart: { self.restarts += 1 }, questionsBlocked: questionsBlocked),
                place: place
            )
            current = model
            return model
        }
    }

    func testLookingAtAFeatureAsksNothing() {
        let mac = Mac(), model = mac.model()
        for feature in FeatureAccess.allCases {
            model.select(feature)
            XCTAssertEqual(model.selected, feature)
        }
        XCTAssertTrue(mac.asked.isEmpty)
        XCTAssertNil(model.waiting)
    }

    func testTheTourAsksOneAfterTheOtherAndLeavesOutWhatIsOn() throws {
        let mac = Mac()
        mac.access[.wifiName] = .granted
        let model = mac.model()
        let expected = FeatureAccess.allCases.filter { $0 != .wifiName }

        model.startTour()

        XCTAssertEqual(model.tour, expected)
        for (index, feature) in expected.enumerated() {
            XCTAssertEqual(model.selected, feature)
            XCTAssertEqual(model.tourPosition, index + 1)
            model.ask(feature)
            mac.access[feature] = .granted
            model.refresh()
        }
        XCTAssertEqual(mac.asked, expected)
        XCTAssertNil(model.remaining)
        XCTAssertTrue(model.missing.isEmpty)
    }

    func testANoToAQuestionGoesOnWithTheNextFeature() {
        let mac = Mac(), model = mac.model()
        model.startTour()
        while model.selected.way(questionsBlocked: false) == .settings { model.skip() }
        let refused = model.selected

        model.ask(refused)
        mac.access[refused] = .denied
        model.refresh()

        XCTAssertNotEqual(model.selected, refused)
        XCTAssertEqual(model.remaining?.first, model.selected)
        XCTAssertFalse(model.remaining?.contains(refused) == true)
    }

    func testAnOffFromTheQuestionItselfKeepsWaitingForSystemSettings() {
        for feature in FeatureAccess.allCases.filter({ $0.way(questionsBlocked: false) == .settings }) {
            let mac = Mac(), model = mac.model()
            model.startTour()
            while model.selected != feature { model.skip() }

            model.ask(feature)
            mac.access[feature] = .denied
            model.refresh()

            XCTAssertEqual(model.waiting, feature)
            XCTAssertEqual(model.selected, feature)
            mac.access[feature] = .granted
            model.refresh()
            XCTAssertNil(model.waiting)
            XCTAssertNotEqual(model.remaining?.first, feature)
        }
    }

    func testThePageChangesBeforeMacOSOpensItsWindow() {
        for feature in FeatureAccess.allCases {
            let mac = Mac(), model = mac.model()

            model.ask(feature)

            XCTAssertEqual(
                mac.waitingWhenAsked,
                feature.way(questionsBlocked: false) == .settings ? feature : nil,
                "\(feature)"
            )
        }
    }

    func testAnAnswerToMacOSQuestionArrivesByItself() {
        for answer in [PrivacyAnswer.granted, .denied] {
            for feature in FeatureAccess.allCases.filter({ $0.way(questionsBlocked: false) == .question }) {
                let mac = Mac(), model = mac.model()
                model.startTour()
                while model.selected != feature { model.skip() }
                model.ask(feature)
                XCTAssertEqual(model.remaining?.first, feature)

                mac.access[feature] = answer
                mac.answered?()

                XCTAssertEqual(model.access[feature], answer)
                XCTAssertNotEqual(model.remaining?.first, feature)
            }
        }
    }

    func testASwitchThatNeedsARestartOffersItAndKeepsThePlace() throws {
        for feature in FeatureAccess.allCases.filter({ $0.way(questionsBlocked: false) == .settings }) {
            let mac = Mac(), model = mac.model()
            var kept: FeatureAccessPlace?
            model.remember = { kept = $0 }
            model.startTour()
            while model.selected != feature { model.skip() }
            model.ask(feature)

            mac.access[feature] = .afterRestart
            model.refresh()

            XCTAssertEqual(model.waiting, feature)
            XCTAssertTrue(model.missing.contains(feature))
            XCTAssertTrue(PrivacyGuide(for: feature, answer: .afterRestart).needsRestart)
            model.restart(for: feature)
            XCTAssertEqual(mac.restarts, 1)
            XCTAssertEqual(mac.asked, [feature])

            mac.access[feature] = .granted
            let after = mac.model(place: try XCTUnwrap(kept))
            XCTAssertNil(after.waiting)
            XCTAssertNotEqual(after.remaining?.first, feature)
        }
    }

    func testWhereMacOSMayNotAskNothingIsOfferedThatCannotWork() throws {
        let ways: [FeatureAccess: [FeatureAccess.Way]] = [
            .previews: [.settings, .settings], .appVolume: [.question, .settings], .wifiName: [.question, .question],
            .events: [.question, .nowhere], .bluetooth: [.question, .settings], .notifications: [.settings, .settings]
        ]
        for feature in FeatureAccess.allCases {
            XCTAssertEqual([false, true].map { feature.way(questionsBlocked: $0) }, ways[feature], "\(feature)")
        }

        let mac = Mac(), model = mac.model(questionsBlocked: true)
        XCTAssertEqual(model.missing, FeatureAccess.allCases.filter { $0 != .events })
        model.startTour()
        XCTAssertEqual(model.tour, model.missing)
        for feature in [FeatureAccess.appVolume, .bluetooth] {
            model.ask(feature)
            XCTAssertEqual(model.waiting, feature)
            mac.access[feature] = .denied
            model.refresh()
            XCTAssertEqual(model.waiting, feature)
            mac.access[feature] = .afterRestart
            model.refresh()
            XCTAssertEqual(model.waiting, feature)
        }

        mac.access[.events] = .granted
        model.refresh()
        XCTAssertEqual(model.access[.events], .granted)
    }

    func testTheHelperNamesThePlusSignWhereMacOSDoesNotListOmniWM() throws {
        for feature in FeatureAccess.allCases {
            for questionsBlocked in [false, true] {
                let steps = PrivacyGuide(for: feature, questionsBlocked: questionsBlocked).steps
                XCTAssertTrue(try XCTUnwrap(steps.first).contains(feature.page.name), "\(feature)")
                XCTAssertEqual(
                    steps.contains { $0.contains("plus sign") },
                    feature == .notifications || questionsBlocked && [.previews, .appVolume, .bluetooth]
                        .contains(feature),
                    "\(feature) \(questionsBlocked)"
                )
            }
        }
    }

    func testMacOSsOwnFlagDecidesWhetherItMayAsk() throws {
        var code: SecCode?
        XCTAssertEqual(SecCodeCopySelf([], &code), errSecSuccess)
        var information: CFDictionary?
        XCTAssertEqual(SecCodeCopySigningInformation(
            unsafeBitCast(try XCTUnwrap(code), to: SecStaticCode.self),
            SecCSFlags(rawValue: kSecCSDynamicInformation), &information
        ), errSecSuccess)
        let flags = try XCTUnwrap((information as? [CFString: Any])?[kSecCodeInfoStatus] as? UInt32)
        XCTAssertEqual(
            PrivacyAccess.questionsAreBlocked, SecCodeStatus(rawValue: flags).contains(.platform)
        )
    }

    func testPickingALineDuringTheTourGoesThereAndKeepsTheRest() throws {
        let mac = Mac()
        mac.access[.events] = .granted
        let model = mac.model()
        model.startTour()
        let all = try XCTUnwrap(model.remaining)

        model.select(.notifications)

        XCTAssertTrue(model.isAtTourStop)
        XCTAssertEqual(model.remaining, [.notifications] + all.filter { $0 != .notifications })
        XCTAssertEqual(model.tourPosition, 1)
        model.skip()
        XCTAssertEqual(model.selected, all[0])
        XCTAssertEqual(model.tourPosition, 2)

        model.select(.events)
        XCTAssertFalse(model.isAtTourStop)
        model.resumeTour()
        XCTAssertEqual(model.selected, all[0])
        XCTAssertTrue(mac.asked.isEmpty)
    }

    func testLeavingSystemSettingsSkipsOnlyTheStopItself() throws {
        let mac = Mac(), model = mac.model()
        model.startTour()
        let skipped = try XCTUnwrap(model.remaining?.first { $0.way(questionsBlocked: false) == .settings })
        while model.remaining?.contains(skipped) == true { model.skip() }
        let rest = try XCTUnwrap(model.remaining)

        model.select(skipped)
        model.ask(skipped)
        XCTAssertEqual(model.waiting, skipped)
        XCTAssertFalse(model.isWaitingAtTourStop)
        model.leaveSettings()
        XCTAssertNil(model.waiting)
        XCTAssertEqual(model.remaining, rest)

        let stop = try XCTUnwrap(rest.first { $0.way(questionsBlocked: false) == .settings })
        model.select(stop)
        model.ask(stop)
        XCTAssertTrue(model.isWaitingAtTourStop)
        model.leaveSettings()
        XCTAssertNil(model.waiting)
        XCTAssertEqual(model.remaining, rest.filter { $0 != stop })
    }

    func testTheKeptPlaceFollowsOnceMacOSWasAsked() throws {
        let mac = Mac(), model = mac.model()
        var kept: FeatureAccessPlace?
        model.remember = { kept = $0 }

        model.startTour()
        model.skip()
        XCTAssertNil(kept)

        model.ask(model.selected)
        XCTAssertEqual(kept?.selected, model.selected)
        model.skip()
        XCTAssertEqual(kept, FeatureAccessPlace(
            selected: model.selected, tour: model.tour, remaining: model.remaining
        ))

        let reopened = mac.model(place: try XCTUnwrap(kept))
        XCTAssertEqual(reopened.selected, model.selected)
        XCTAssertEqual(reopened.remaining, model.remaining)
        XCTAssertEqual(reopened.tourPosition, model.tourPosition)
        reopened.remember = { kept = $0 }
        reopened.endTour()
        XCTAssertNil(try XCTUnwrap(kept).remaining)

        let without = mac.model([.previews], place: FeatureAccessPlace(
            selected: .previews, tour: FeatureAccess.allCases, remaining: FeatureAccess.allCases
        ))
        XCTAssertEqual(without.selected, .previews)
        XCTAssertNil(without.remaining)
    }

    func testTheHeaviestPermissionComesLastAndOnlyTheBarNeedsMostOfThem() {
        XCTAssertEqual(FeatureAccess.allCases.last?.page, .fullDiskAccess)
        XCTAssertEqual(FeatureAccess.offered(withBar: false), [.previews])
        XCTAssertEqual(FeatureAccess.offered(withBar: true), FeatureAccess.allCases)
    }
}
