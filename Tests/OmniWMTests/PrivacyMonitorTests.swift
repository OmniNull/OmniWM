// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 OmniNull — https://github.com/OmniNull/OmniWM

@testable import OmniWM
import XCTest

@MainActor
final class PrivacyMonitorTests: XCTestCase {
    @MainActor
    private final class Sources {
        typealias Wait = (delay: TimeInterval, act: @MainActor () -> Void)

        var devices: (@MainActor (PrivacyActivity) -> Void)?
        var list: (@MainActor (PrivacyIndicatorLog.Line?) -> Void)?
        var retry: (@MainActor () -> Void)?
        var stopped = 0
        var named: [String] = []
        var now: TimeInterval = 0
        var waits: [Wait] = []
        var cancelled = 0

        func monitor() -> PrivacyMonitor {
            PrivacyMonitor(system: PrivacyMonitor.System(
                followDevices: { changed in
                    self.devices = changed
                    return { self.stopped += 1 }
                },
                appName: { bundle in
                    self.named.append(bundle)
                    return "The \(bundle)"
                },
                now: { self.now },
                wait: { delay, act in
                    self.waits.append((delay, act))
                    return { self.cancelled += 1 }
                }
            ), log: PrivacyIndicatorLog(system: PrivacyIndicatorLog.System(
                follow: { _, line in
                    self.list = line
                    return { self.list = nil }
                },
                findLastLine: { _ in },
                watch: { _, _ in {} },
                wait: { _, act in
                    self.retry = act
                    return {}
                }
            )))
        }

        func hardware(microphone: Set<String>? = nil, camera: Bool = false) throws {
            try XCTUnwrap(devices)(PrivacyActivity(microphone: microphone, camera: camera))
        }

        func macOSLists(_ entries: String...) throws {
            let text = "Active activity attributions changed to [\(entries.map { "\"\($0)\"" }.joined(separator: ", "))]"
            try XCTUnwrap(list)(PrivacyIndicatorLog.Line(text: text, process: getpid()))
        }
    }

    func testWhatMacOSDoesNotTellIsUnknownAndNotOff() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware()
        XCTAssertEqual(monitor.value, ShellPrivacy())

        try sources.macOSLists()
        XCTAssertEqual(monitor.value, ShellPrivacy(screenRecording: false, systemAudio: false, location: false))
        try sources.macOSLists("scr:studio", "aud:studio")
        XCTAssertEqual(monitor.value, ShellPrivacy(
            screenRecording: true, systemAudio: true, location: false,
            apps: [.screenRecording: ["The studio"], .systemAudio: ["The studio"]]
        ))
        XCTAssertEqual(sources.named, ["studio"])
        sources.now += PrivacyMonitor.shortestDisplay
        for _ in PrivacyIndicatorLog.retryDelays {
            XCTAssertEqual(monitor.value?.screenRecording, true)
            sources.list?(nil)
            sources.retry?()
        }
        sources.list?(nil)
        XCTAssertEqual(monitor.value, ShellPrivacy())
    }

    func testMicrophoneAndCameraAreOnWhileEitherTheHardwareOrMacOSSaysSo() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware(microphone: ["zoom"], camera: true)
        XCTAssertEqual(monitor.value, ShellPrivacy(microphone: true, camera: true, apps: [.microphone: ["The zoom"]]))
        try sources.macOSLists("mic:zoom", "mic:facetime", "cam:facetime")
        XCTAssertEqual(monitor.value?.apps, [.microphone: ["The facetime", "The zoom"], .camera: ["The facetime"]])

        sources.now += PrivacyMonitor.shortestDisplay
        try sources.hardware()
        XCTAssertEqual(monitor.value?.microphone, true)
        XCTAssertEqual(monitor.value?.camera, true)
        try sources.macOSLists()
        XCTAssertEqual(monitor.value, ShellPrivacy(screenRecording: false, systemAudio: false, location: false))
    }

    func testAVeryShortUseStaysVisibleWithoutCountingAsOn() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware()
        let off = ShellPrivacy(screenRecording: false, systemAudio: false, location: false)
        let short = PrivacyMonitor.shortestDisplay / 4
        var recent = off
        recent.recent = [.location: ["The weather"]]

        try sources.macOSLists("loc:weather")
        XCTAssertTrue(sources.waits.isEmpty)
        sources.now += short
        try sources.macOSLists()
        XCTAssertEqual(monitor.value, recent)
        XCTAssertEqual(sources.waits.last?.delay, PrivacyMonitor.shortestDisplay - short)

        sources.now += short
        try sources.macOSLists("loc:weather")
        XCTAssertEqual(monitor.value?.location, true)
        XCTAssertEqual(monitor.value?.recent, [:])
        XCTAssertEqual(sources.cancelled, 1)
        sources.now += short
        try sources.macOSLists()
        XCTAssertEqual(monitor.value, recent)
        let wait = try XCTUnwrap(sources.waits.last)
        XCTAssertEqual(wait.delay, PrivacyMonitor.shortestDisplay - short)
        sources.now += wait.delay
        wait.act()
        XCTAssertEqual(monitor.value, off)

        try sources.macOSLists("loc:maps")
        sources.now += PrivacyMonitor.shortestDisplay
        let waits = sources.waits.count
        try sources.macOSLists()
        XCTAssertEqual(monitor.value, off)
        XCTAssertEqual(sources.waits.count, waits)
    }

    func testMacOSsListCountsBeforeTheHardwareAnswers() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        XCTAssertNil(monitor.value)
        try sources.macOSLists("loc:weather", "mic:zoom")
        XCTAssertEqual(monitor.value, ShellPrivacy(
            microphone: true, screenRecording: false, systemAudio: false, location: true,
            apps: [.location: ["The weather"], .microphone: ["The zoom"]]
        ))
        try sources.macOSLists("mic:zoom")
        try sources.hardware()
        XCTAssertEqual(monitor.value, ShellPrivacy(
            microphone: true, screenRecording: false, systemAudio: false, location: false,
            apps: [.microphone: ["The zoom"]], recent: [.location: ["The weather"]]
        ))
    }

    func testRecordingTheMacsSoundIsNotTheMicrophone() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware(microphone: ["mixer"])
        XCTAssertEqual(monitor.value?.microphone, true)
        try sources.macOSLists("aud:mixer")
        XCTAssertEqual(monitor.value, ShellPrivacy(
            screenRecording: false, systemAudio: true, location: false, apps: [.systemAudio: ["The mixer"]]
        ))
        for heard in [["mixer", "zoom"], ["mixer", PrivacyActivity.unnamed]] as [Set<String>] {
            try sources.hardware(microphone: heard)
            XCTAssertEqual(monitor.value?.microphone, true)
            let named = heard.subtracting(["mixer", PrivacyActivity.unnamed]).map { "The \($0)" }
            XCTAssertEqual(monitor.value?.apps[.microphone], named.isEmpty ? nil : named)
        }
        sources.now += PrivacyMonitor.shortestDisplay
        try sources.hardware(microphone: ["mixer"])
        XCTAssertEqual(monitor.value?.microphone, false)
        try sources.macOSLists("aud:mixer", "mic:mixer")
        XCTAssertEqual(monitor.value?.apps, [.systemAudio: ["The mixer"], .microphone: ["The mixer"]])
        try sources.macOSLists("aud:mixer")
        XCTAssertEqual(monitor.value?.microphone, false)
        XCTAssertEqual(monitor.value?.recent, [.microphone: ["The mixer"]])
    }

    func testTheMicrophoneIsCorrectedForTheAppThatRecordsSoundAndForNoOther() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.macOSLists("aud:mixer")
        try sources.hardware(microphone: ["mixer", "zoom"])
        XCTAssertEqual(monitor.value?.apps[.microphone], ["The zoom"])
        try sources.hardware(microphone: ["mixer"])
        XCTAssertEqual(monitor.value?.microphone, false)
        XCTAssertEqual(monitor.value?.recent, [.microphone: ["The zoom"]])

        monitor.setListening(false)
        monitor.setListening(true)
        try sources.macOSLists("mic:zoom")
        try sources.hardware(microphone: ["mixer"])
        XCTAssertEqual(monitor.value?.apps[.microphone], ["The mixer", "The zoom"])
        try sources.macOSLists("aud:mixer")
        XCTAssertEqual(monitor.value?.microphone, false)
        XCTAssertEqual(monitor.value?.recent, [.microphone: ["The zoom"]])
    }

    func testAShortCameraUseWithoutANameStaysVisibleToo() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware(camera: true)
        XCTAssertEqual(monitor.value, ShellPrivacy(camera: true))
        try sources.hardware()
        XCTAssertEqual(monitor.value, ShellPrivacy(recent: [.camera: []]))
        sources.now += PrivacyMonitor.shortestDisplay
        try XCTUnwrap(sources.waits.last).act()
        XCTAssertEqual(monitor.value, ShellPrivacy())
    }

    func testACutListProvesWhatItNamesAndNothingElse() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        try sources.hardware(microphone: ["mixer"])
        try XCTUnwrap(sources.list)(PrivacyIndicatorLog.Line(
            text: #"Active activity attributions changed to ["aud:mixer", "mic:mi<…>"#, process: getpid()
        ))
        XCTAssertEqual(monitor.value, ShellPrivacy(
            microphone: true, systemAudio: true, apps: [.microphone: ["The mixer"], .systemAudio: ["The mixer"]]
        ))
    }

    func testStoppingForgetsEverythingAndIgnoresWhatStillArrives() throws {
        let sources = Sources()
        let monitor = sources.monitor()
        monitor.setListening(true)
        let late = try XCTUnwrap(sources.devices)
        try sources.hardware()
        try sources.macOSLists("loc:maps")
        try sources.macOSLists()
        let cancelled = sources.cancelled
        monitor.setListening(false)
        XCTAssertNil(monitor.value)
        XCTAssertNil(sources.list)
        XCTAssertEqual(sources.stopped, 1)
        XCTAssertEqual(sources.cancelled, cancelled + 1)

        monitor.setListening(true)
        late(PrivacyActivity(camera: true))
        XCTAssertNil(monitor.value)
        try sources.hardware()
        XCTAssertEqual(monitor.value, ShellPrivacy())
    }
}
