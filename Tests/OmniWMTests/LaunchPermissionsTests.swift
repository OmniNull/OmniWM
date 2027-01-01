// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

import IOKit.hid
@testable import OmniWM
import XCTest

@MainActor
final class LaunchPermissionsTests: XCTestCase {
    @MainActor private final class Mac {
        var control = LaunchPermissionSnapshot.Control.none
        var listening = PrivacyAnswer.unknown
        var restarts = 0
        var asked: [PrivacyPage] = []
        var opened: [PrivacyPage] = []

        var model: LaunchPermissionsModel {
            LaunchPermissionsModel(environment: LaunchPermissionEnvironment(
                snapshot: { LaunchPermissionSnapshot(control: self.control, listening: self.listening) },
                askForControl: { self.asked.append(.windowControl) },
                open: { self.opened.append($0) },
                restart: { self.restarts += 1 }
            ))
        }
    }

    func testEveryAppAndTheKeysAreNeededToStart() {
        for control in [LaunchPermissionSnapshot.Control.none, .someApps, .everyApp] {
            for listening in [PrivacyAnswer.granted, .denied, .unknown, .afterRestart] {
                let snapshot = LaunchPermissionSnapshot(control: control, listening: listening)
                XCTAssertEqual(
                    snapshot.isComplete, control == .everyApp && listening == .granted, "\(control) \(listening)"
                )
            }
        }
    }

    func testMacOSIsAskedAboutTheKeysOnlyOnceEveryAppIsAllowed() {
        for control in [LaunchPermissionSnapshot.Control.none, .someApps, .everyApp] {
            var questions = 0
            func answer() -> PrivacyAnswer {
                questions += 1
                return .granted
            }
            let snapshot = LaunchPermissionSnapshot(control: control, listening: answer())
            XCTAssertEqual(questions, control == .everyApp ? 1 : 0, "\(control)")
            XCTAssertEqual(snapshot.listening, control == .everyApp ? .granted : .unknown, "\(control)")
        }
    }

    func testAllAppsAreAskedForWhereMacOSOffersSingleOnes() throws {
        guard #available(macOS 27.3, *) else { return }
        let allApps = try XCTUnwrap(AccessibilityAccess.allApps)
        let options = AccessibilityAccess.options(prompts: false) as NSDictionary
        XCTAssertEqual(options[allApps.option] as? String, allApps.target)
    }

    func testOneQuestionIsEnoughWhenMacOSLetsControlCoverTheKeys() {
        let mac = Mac(), model = mac.model
        XCTAssertEqual(model.stage, .ask)

        model.ask()
        XCTAssertEqual(mac.asked, [.windowControl])
        XCTAssertEqual(model.stage, .waiting)

        mac.control = .everyApp
        mac.listening = .granted
        model.refresh()

        XCTAssertEqual(model.stage, .ready)
        XCTAssertEqual(mac.asked, [.windowControl])
        XCTAssertTrue(mac.opened.isEmpty)
    }

    func testSingleAppsLeadBackToTheSamePage() {
        let mac = Mac(), model = mac.model
        model.ask()
        mac.control = .someApps
        model.refresh()
        XCTAssertEqual(model.stage, .someApps)

        model.openSettings()

        XCTAssertEqual(mac.opened, [.windowControl])
        XCTAssertEqual(mac.asked, [.windowControl])
    }

    func testKeysSwitchedOnWhileOmniWMRunsNeedOneRestart() {
        let mac = Mac()
        mac.control = .everyApp
        mac.listening = .denied
        let model = mac.model
        mac.listening = .afterRestart
        model.refresh()

        XCTAssertEqual(model.stage, .afterRestart)
        XCTAssertFalse(model.snapshot.isComplete)
        model.restart()
        XCTAssertEqual(mac.restarts, 1)
        XCTAssertTrue(mac.opened.isEmpty)
    }

    func testASwitchFlippedWhileOmniWMRunsIsNotMissed() {
        let accesses = [PrivacyAccess.granted, .denied, .unknown]
        for here in accesses {
            for listed in accesses.map(Optional.some) + [nil] {
                for comesFromSettings in [true, false] {
                    let answer = PrivacyAnswer(here: here, listed: listed, comesFromSettings: comesFromSettings)
                    let expected: PrivacyAnswer = switch (here, listed) {
                    case (.granted, .denied): .denied
                    case (.granted, _): .granted
                    case (.denied, .granted): .afterRestart
                    case (.denied, _): .denied
                    case (.unknown, .granted): comesFromSettings ? .afterRestart : .granted
                    case (.unknown, .denied): comesFromSettings ? .unknown : .denied
                    case (.unknown, _): .unknown
                    }
                    XCTAssertEqual(answer, expected, "\(here) \(String(describing: listed)) \(comesFromSettings)")
                }
            }
        }
    }

    func testMacOSCanBeAskedAboutItsListWithoutAnyQuestion() {
        for service in [PrivacyAccess.screenCapture, PrivacyAccess.audioCapture, PrivacyAccess.allFiles] {
            XCTAssertNotNil(PrivacyAccess.current(for: service), service)
            XCTAssertNotNil(PrivacyAccess.listed(for: service), service)
        }
    }

    func testBlockedKeysHaveTheirOwnPage() {
        for listening in [PrivacyAnswer.denied, .unknown] {
            let mac = Mac()
            mac.control = .everyApp
            mac.listening = listening
            let model = mac.model
            XCTAssertEqual(model.stage, .shortcutsBlocked)

            model.openSettings()

            XCTAssertEqual(mac.opened, [.inputMonitoring])
            XCTAssertTrue(mac.asked.isEmpty)
        }
    }

    func testMacOSIsAskedAgainOnlyWhereItCanAnswerWithoutAQuestion() {
        let answers: [(IOHIDAccessType, PrivacyAccess)] = [
            (kIOHIDAccessTypeGranted, .granted), (kIOHIDAccessTypeDenied, .denied), (kIOHIDAccessTypeUnknown, .unknown)
        ]
        for (remembered, known) in answers {
            for isCovered in [false, true] {
                for answer in [false, true] {
                    var questions = 0
                    let access = HotkeyCenter.inputMonitoringAccess(
                        remembered: remembered, isCovered: { isCovered }, ask: {
                            questions += 1
                            return answer
                        }
                    )
                    let asks = isCovered && known == .unknown
                    XCTAssertEqual(questions, asks ? 1 : 0, "\(known) \(isCovered) \(answer)")
                    XCTAssertEqual(
                        access,
                        asks ? answer ? .granted : .denied : known,
                        "\(known) \(isCovered) \(answer)"
                    )
                }
            }
        }
    }

    func testMacOSNamesEveryPageItself() {
        for page in PrivacyPage.allCases {
            XCTAssertEqual(page.name(languages: ["en"]), page.englishName)
            XCTAssertNotEqual(page.name(languages: ["ja"]), "")
        }
    }

    func testTheWordsOfTheNewerQuestionAreKnown() {
        let words: [PrivacyPage.Words] = [
            .recentlyRequested, .overrideProtections, .chooseApps, .allowOverride, .entireMac, .bypassProtections,
            .turnOnFullDiskAccess, .confirm
        ]
        for word in words {
            let text = PrivacyPage.text(word, languages: ["en"])
            if #available(macOS 27.4, *) { XCTAssertNotNil(text, word.rawValue) }
            XCTAssertNotEqual(text, word.rawValue)
        }
    }
}
